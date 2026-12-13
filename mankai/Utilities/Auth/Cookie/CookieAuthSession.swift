//
//  CookieAuthSession.swift
//  mankai
//
//  Created by Travis XU on 3/12/2026.
//

import Foundation

@MainActor final class CookieAuthSession: AuthSession {
    struct Cookie: Codable, Equatable, Sendable {
        let name: String
        private let value: String
        private let domain: String
        let path: String
        private let secure: Bool
        private let expires: Date?

        init(_ cookie: HTTPCookie) {
            name = cookie.name
            value = cookie.value
            domain = cookie.domain
            path = cookie.path
            secure = cookie.isSecure
            expires = cookie.expiresDate
        }

        func applies(to url: URL) -> Bool {
            guard !value.isEmpty, expires.map({ $0 > Date() }) ?? true,
                Self.matchesDomain(domain, secure: secure, for: url)
            else { return false }

            let urlPath = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .percentEncodedPath
            let requestPath = urlPath.flatMap { $0.isEmpty ? nil : $0 } ?? "/"

            return requestPath == path
                || requestPath.hasPrefix(path.hasSuffix("/") ? path : path + "/")
        }

        static func matchesDomain(_ domain: String, secure: Bool, for url: URL) -> Bool {
            guard let host = url.host?.lowercased(), !secure || url.scheme == "https" else {
                return false
            }

            let domain = domain.lowercased()
            if domain.hasPrefix(".") {
                return host == String(domain.dropFirst()) || host.hasSuffix(domain)
            }
            return host == domain
        }

        var httpCookie: HTTPCookie? {
            var properties: [HTTPCookiePropertyKey: Any] = [
                .name: name, .value: value, .domain: domain, .path: path
            ]

            if secure { properties[.secure] = "TRUE" }

            if let expires { properties[.expires] = expires }

            return HTTPCookie(properties: properties)
        }
    }

    let transport: URLSession

    private let cookieStorage: HTTPCookieStorage
    private let login: CookieLogin
    private(set) var cookie: Cookie

    var isValid: Bool { login.accepts(cookie) }

    init(cookie: Cookie, login: CookieLogin) throws {
        let configuration = CloudflareChallengeService.sessionConfiguration()
        guard login.accepts(cookie), let httpCookie = cookie.httpCookie,
            let cookieStorage = configuration.httpCookieStorage
        else { throw MankaiErrorCode.authWebLoginRequired.makeError() }

        cookieStorage.setCookie(httpCookie)
        transport = URLSession(configuration: configuration)
        self.cookieStorage = cookieStorage
        self.login = login
        self.cookie = cookie
    }

    func prepare(_ request: inout URLRequest) -> Cookie {
        request.httpShouldHandleCookies = true
        return cookie
    }

    func handleResponse(
        _ response: HTTPURLResponse, requestState sentCookie: Cookie, serverURL _: String,
        canRetry: Bool, onChange: @escaping @MainActor (AuthSessionChange) -> Void
    ) async throws -> Bool {
        if response.statusCode == 401 {
            // A request with an older cookie must leave the replacement cookie in place.
            if sentCookie == cookie { onChange(.expired) } else if canRetry { return true }
            throw MankaiErrorCode.authWebLoginRequired.makeError(
                additionalUserInfo: MankaiErrorUserInfoKey.httpResponseInfo(response))
        }

        let updated = login.capture(cookieStorage.cookies ?? []).first.map(Cookie.init)
        guard let updated else {
            onChange(.expired)
            return false
        }
        if updated != cookie {
            cookie = updated
            onChange(.updated)
        }
        return false
    }

    func cancel() { transport.invalidateAndCancel() }
}
