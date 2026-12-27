//
//  CloudflareChallengeService.swift
//  mankai
//
//  Created by Travis XU on 13/12/2026.
//

import Combine
import Foundation
import GRDB

@MainActor final class CloudflareChallengeService: ObservableObject {
    static let shared = CloudflareChallengeService()

    struct Origin: Hashable {
        let scheme: String
        let host: String
        let port: Int

        init?(url: URL) {
            guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
                let host = url.host?.lowercased(), !host.isEmpty
            else { return nil }
            self.scheme = scheme
            self.host = host
            port = url.port ?? (scheme == "https" ? 443 : 80)
        }

        var address: String {
            let authority = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
            let portSuffix = port == (scheme == "https" ? 443 : 80) ? "" : ":\(port)"
            return "\(scheme)://\(authority)\(portSuffix)"
        }
    }

    enum ChallengeStatus: Equatable {
        case pending
        case dismissed
        case failed
    }

    struct Challenge: Identifiable {
        let id: Origin
        fileprivate(set) var status: ChallengeStatus
        fileprivate let url: URL
        fileprivate let notificationID: UUID
    }

    struct VerificationSession: Identifiable {
        let scope: String
        let expiresAt: Date?

        var id: String { scope }
    }

    private let session: URLSession
    @Published private var clearances: [String: VerifiedClearance] = [:]
    @Published private var challengeStatuses: [Origin: Challenge] = [:]

    var challenges: [Challenge] {
        challengeStatuses.values.sorted { $0.id.address < $1.id.address }
    }

    var activeVerificationSessions: [VerificationSession] {
        let now = Date()
        return clearances.values.filter { $0.cookie.expiresDate.map { $0 > now } ?? true }
            .map { VerificationSession(scope: $0.scope, expiresAt: $0.cookie.expiresDate) }
            .sorted { $0.scope < $1.scope }
    }

    var hasSavedVerificationSessions: Bool { !clearances.isEmpty }

    func clearVerificationSession(_ id: VerificationSession.ID) throws {
        guard let cookie = clearances[id]?.cookie else { return }
        guard let database = DbService.shared.appDb else {
            throw MankaiErrorCode.authDatabaseNotAvailable.makeError()
        }

        _ = try database.write { db in
            try CloudflareClearanceCookieModel.deleteOne(
                db, key: ["domain": cookie.domain.lowercased(), "path": cookie.path])
        }
        clearances.removeValue(forKey: id)
    }

    func clearAllVerificationSessions() throws {
        guard let database = DbService.shared.appDb else {
            throw MankaiErrorCode.authDatabaseNotAvailable.makeError()
        }

        _ = try database.write { db in try CloudflareClearanceCookieModel.deleteAll(db) }
        clearances.removeAll()
    }

    private init() {
        session = URLSession(configuration: Self.sessionConfiguration())
        restoreClearances()
    }

    nonisolated static func sessionConfiguration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        return configuration
    }

    func data(from url: URL) async throws -> (Data, URLResponse) {
        try await data(for: URLRequest(url: url))
    }

    func data(
        for request: URLRequest, using transport: URLSession? = nil, followsRedirects: Bool = true
    ) async throws -> (Data, URLResponse) {
        let transport = transport ?? session
        let redirectDelegate = ClearanceRedirectDelegate(
            originalRequest: request, cookieStorage: transport.configuration.httpCookieStorage,
            followsRedirects: followsRedirects, currentClearances: { self.clearances })

        let (data, response) = try await transport.data(
            for: redirectDelegate.prepare(request), delegate: redirectDelegate)
        if let response = response as? HTTPURLResponse, Self.isChallenge(response),
            let url = response.url ?? request.url,
            var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
            let scheme = components.scheme?.lowercased(), scheme == "https" || scheme == "http",
            components.host?.isEmpty == false
        {
            components.scheme = scheme
            components.user = nil
            components.password = nil
            components.fragment = nil
            if let challengeURL = components.url { showChallengeNotification(for: challengeURL) }
        }

        return (data, response)
    }

    static func isChallenge(_ response: HTTPURLResponse) -> Bool {
        response.value(forHTTPHeaderField: "cf-mitigated")?.lowercased() == "challenge"
    }

    private func showChallengeNotification(for url: URL) {
        guard let origin = Origin(url: url), challengeStatuses[origin] == nil else { return }
        Logger.cloudflareChallengeService.debug(
            "Source verification required for \(origin.address)")
        let markDismissed: AppNotification.DismissAction = { [weak self] in
            guard let self, self.challengeStatuses[origin] != nil else { return }
            self.challengeStatuses[origin]?.status = .dismissed
        }
        let notificationID = NotificationService.shared.showWarning(
            String(format: String(localized: "sourceVerificationRequiredFormat"), origin.host),
            duration: nil,
            actions: [
                .init(label: String(localized: "verify")) { [weak self] environment, _ in
                    guard let self, self.challengeStatuses[origin]?.status != .dismissed,
                        let request = self.verificationRequest(for: origin)
                    else { return }
                    environment.presentWebLogin(request)
                }
            ], onManualDismiss: markDismissed, onAutomaticDismiss: markDismissed)
        challengeStatuses[origin] = Challenge(
            id: origin, status: .pending, url: url, notificationID: notificationID)
    }

    func verificationRequest(for origin: Origin) -> WebLoginPage.Request? {
        guard let challenge = challengeStatuses[origin] else { return nil }
        challengeStatuses[origin]?.status = .pending

        return .init(
            login: browserLogin(for: challenge.url),
            onAuthenticated: { [weak self] in
                self?.challengeStatuses.removeValue(forKey: origin)
                NotificationService.shared.dismiss(challenge.notificationID)
            },
            onFailure: { [weak self] error in
                guard let self, self.challengeStatuses[origin]?.status == .pending else { return }
                self.challengeStatuses[origin]?.status = .failed
                Logger.cloudflareChallengeService.error("Source verification failed")
                NotificationService.shared.showError(error.localizedDescription)
            },
            onCancel: { [weak self] in
                self?.challengeStatuses[origin]?.status = .dismissed
                NotificationService.shared.dismiss(challenge.notificationID)
            })
    }

    private func browserLogin(for url: URL) -> BrowserLogin {
        BrowserLogin(challenge: .cloudflareChallenge(url: url), sourceName: url.host ?? "") {
            cookies, userAgent in
            guard let cookie = cookies.first else { return false }
            let clearance = VerifiedClearance(cookie: cookie, userAgent: userAgent)
            try self.saveClearance(clearance)
            self.clearances[clearance.scope] = clearance
            Logger.cloudflareChallengeService.info("Saved source verification session")
            return true
        }
    }

    private func restoreClearances() {
        guard let database = DbService.shared.appDb else { return }

        do {
            let records = try database.write { db in
                try CloudflareClearanceCookieModel.filter(
                    Column("expiresAt") <= Date().timeIntervalSince1970
                )
                .deleteAll(db)
                return try CloudflareClearanceCookieModel.fetchAll(db)
            }
            for record in records {
                guard let cookie = record.cookie.httpCookie, !record.userAgent.isEmpty,
                    cookie.name == CookieLogin.cloudflareClearanceCookieName, !cookie.value.isEmpty
                else { continue }
                let clearance = VerifiedClearance(cookie: cookie, userAgent: record.userAgent)
                clearances[clearance.scope] = clearance
            }
        } catch {
            Logger.cloudflareChallengeService.error(
                "Failed to restore source verification sessions", error: error)
        }
    }

    private func saveClearance(_ clearance: VerifiedClearance) throws {
        guard let database = DbService.shared.appDb else {
            throw MankaiErrorCode.authDatabaseNotAvailable.makeError()
        }

        let cookie = clearance.cookie
        let model = CloudflareClearanceCookieModel(
            domain: cookie.domain.lowercased(), path: cookie.path,
            expiresAt: cookie.expiresDate?.timeIntervalSince1970, cookie: .init(cookie),
            userAgent: clearance.userAgent)
        try database.write { db in try model.upsert(db) }
    }
}

private struct VerifiedClearance: Sendable {
    let cookie: HTTPCookie
    let userAgent: String

    var scope: String { cookie.domain.lowercased() + cookie.path }
}

@MainActor private final class ClearanceRedirectDelegate: NSObject, URLSessionTaskDelegate {
    private typealias Origin = CloudflareChallengeService.Origin

    private let originalRequest: URLRequest
    private let cookieStorage: HTTPCookieStorage?
    private nonisolated let followsRedirects: Bool
    private let currentClearances: () -> [String: VerifiedClearance]
    private var injectedUserAgent: String?

    init(
        originalRequest: URLRequest, cookieStorage: HTTPCookieStorage?, followsRedirects: Bool,
        currentClearances: @escaping () -> [String: VerifiedClearance]
    ) {
        self.originalRequest = originalRequest
        self.cookieStorage = cookieStorage
        self.followsRedirects = followsRedirects
        self.currentClearances = currentClearances
    }

    func prepare(_ request: URLRequest) -> URLRequest {
        injectedUserAgent = nil
        guard let url = request.url, let origin = Origin(url: url) else { return request }

        var request = request
        if request.httpShouldHandleCookies, request.value(forHTTPHeaderField: "Cookie") == nil,
            let cookies = cookieStorage?.cookies(for: url)
        {
            let sourceCookies = cookies.filter {
                $0.name != CookieLogin.cloudflareClearanceCookieName
            }
            if !sourceCookies.isEmpty {
                let headers = HTTPCookie.requestHeaderFields(with: sourceCookies)
                request.setValue(headers["Cookie"], forHTTPHeaderField: "Cookie")
            }
        }

        let clearance = currentClearances().values.lazy
            .filter { CookieAuthSession.Cookie($0.cookie).applies(to: url) }
            .max { $0.cookie.path.count < $1.cookie.path.count }
        if let clearance,
            let cookieHeader = HTTPCookie.requestHeaderFields(with: [clearance.cookie])["Cookie"]
        {
            request.setClearanceCookie(cookieHeader)
            request.setValue(clearance.userAgent, forHTTPHeaderField: "User-Agent")
            injectedUserAgent = clearance.userAgent
            Logger.cloudflareChallengeService.debug(
                "Injected source verification cookie for \(origin.address)")
        }
        return request
    }

    private func prepareRedirect(_ request: URLRequest, previousURL: URL?) -> URLRequest {
        var request = request
        let userAgent = request.value(forHTTPHeaderField: "User-Agent")
        if let injectedUserAgent, injectedUserAgent == userAgent {
            let originalUserAgent = originalRequest.value(forHTTPHeaderField: "User-Agent")
            request.setValue(originalUserAgent, forHTTPHeaderField: "User-Agent")
        }

        // Rebuild stored cookies for the destination. Keep explicit cookies on same-origin hops.
        let origin = request.url.flatMap { Origin(url: $0) }
        let originalOrigin = originalRequest.url.flatMap { Origin(url: $0) }
        let previousOrigin = previousURL.flatMap { Origin(url: $0) }
        let cookieHeader =
            origin != nil && origin == originalOrigin && origin == previousOrigin
            ? originalRequest.value(forHTTPHeaderField: "Cookie") : nil
        request.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
        request.httpShouldHandleCookies = originalRequest.httpShouldHandleCookies
        return prepare(request)
    }

    nonisolated func urlSession(
        _: URLSession, task _: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        guard followsRedirects else {
            completionHandler(nil)
            return
        }
        let previousURL = response.url
        Task { @MainActor in completionHandler(prepareRedirect(request, previousURL: previousURL)) }
    }
}

extension URLRequest {
    fileprivate var cookieHeaderValues: [String] {
        value(forHTTPHeaderField: "Cookie")?.split(separator: ";")
            .map { $0.trimmingCharacters(in: .whitespaces) } ?? []
    }

    fileprivate mutating func setClearanceCookie(_ cookieHeader: String) {
        var cookies = cookieHeaderValues
        cookies.removeAll { $0.hasPrefix(CookieLogin.cloudflareClearanceCookieName + "=") }
        cookies.append(cookieHeader)
        setValue(cookies.joined(separator: "; "), forHTTPHeaderField: "Cookie")
    }
}
