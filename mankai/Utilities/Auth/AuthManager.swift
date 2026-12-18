//
//  AuthManager.swift
//  mankai
//
//  Created by Travis XU on 30/1/2026.
//

import Foundation

@MainActor final class AuthManager {
    typealias SaveSession = @MainActor (_ session: (any AuthSession)?, _ serverURL: String?) -> Void

    private let saveSession: SaveSession
    private let onAuthenticationRequired: (@MainActor () -> Void)?
    let handlesCloudflareChallenges: Bool
    private var _serverUrl: String?
    private(set) var session: (any AuthSession)?
    private(set) var sessionVersion = 0

    var postLogin: (() -> Void)?
    var loggedIn: Bool { session != nil }

    var serverUrl: String? {
        get { _serverUrl }
        set {
            let url = newValue.map { $0.hasSuffix("/") ? String($0.dropLast()) : $0 }
            guard url != _serverUrl else { return }

            _serverUrl = url
            clearAuthentication()
        }
    }

    init(
        serverURL: String? = nil, session: (any AuthSession)? = nil,
        handlesCloudflareChallenges: Bool = false,
        onAuthenticationRequired: (@MainActor () -> Void)? = nil, saveSession: @escaping SaveSession
    ) {
        _serverUrl = serverURL
        self.session = session
        self.handlesCloudflareChallenges = handlesCloudflareChallenges
        self.onAuthenticationRequired = onAuthenticationRequired
        self.saveSession = saveSession
    }

    func setSession(_ session: any AuthSession) {
        guard self.session !== session else { return }
        replaceSession(with: session)
        postLogin?()
    }

    func clearAuthentication() { replaceSession(with: nil) }

    private func replaceSession(with session: (any AuthSession)?) {
        sessionVersion += 1
        self.session?.cancel()
        self.session = session
        saveSession(session, _serverUrl)
    }

    // MARK: - High-level HTTP Methods

    func get(path: String, query: [String: String]? = nil) async throws -> (Data, HTTPURLResponse) {
        return try await request(method: "GET", path: path, query: query, body: nil)
    }

    func post(path: String, query: [String: String]? = nil, body: Data? = nil) async throws -> (
        Data, HTTPURLResponse
    ) { return try await request(method: "POST", path: path, query: query, body: body) }

    nonisolated static func isContentTooLarge(_ error: Error) -> Bool {
        (error as NSError).userInfo[MankaiErrorUserInfoKey.httpStatusCode] as? Int == 413
    }

    func requestSplittingOn413<Item>(
        method: String = "POST", path: String, items: [Item], encode: ([Item]) throws -> Data,
        onResponse: (Data) throws -> Void
    ) async throws {
        try Task.checkCancellation()
        let version = sessionVersion
        let data: Data
        do {
            let body = try encode(items)
            (data, _) = try await request(method: method, path: path, body: body)
        } catch  where items.count > 1 && Self.isContentTooLarge(error) {
            guard version == sessionVersion else { throw CancellationError() }
            let midpoint = items.count / 2
            try await requestSplittingOn413(
                method: method, path: path, items: Array(items[..<midpoint]), encode: encode,
                onResponse: onResponse)
            guard version == sessionVersion else { throw CancellationError() }
            try await requestSplittingOn413(
                method: method, path: path, items: Array(items[midpoint...]), encode: encode,
                onResponse: onResponse)
            return
        }
        try onResponse(data)
    }

    func patch(path: String, query: [String: String]? = nil, body: Data? = nil) async throws -> (
        Data, HTTPURLResponse
    ) { return try await request(method: "PATCH", path: path, query: query, body: body) }

    func put(path: String, query: [String: String]? = nil, body: Data? = nil) async throws -> (
        Data, HTTPURLResponse
    ) { return try await request(method: "PUT", path: path, query: query, body: body) }

    func delete(path: String, query: [String: String]? = nil) async throws -> (
        Data, HTTPURLResponse
    ) { return try await request(method: "DELETE", path: path, query: query, body: nil) }

    func request(
        method: String, path: String, query: [String: String]? = nil, body: Data? = nil,
        contentType: String = "application/json", retry: Bool = true
    ) async throws -> (Data, HTTPURLResponse) {
        Logger.authManager.debug("AuthManager request: \(method) \(path)")
        guard let serverUrl = _serverUrl else {
            Logger.authManager.error("AuthManager missing server URL")
            throw MankaiErrorCode.authMissingServerUrl.makeError()
        }

        var urlString = serverUrl + path

        if let query = query, !query.isEmpty {
            let queryString =
                query.map {
                    "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")"
                }
                .joined(separator: "&")
            urlString += "?" + queryString
        }

        guard let url = URL(string: urlString) else {
            Logger.authManager.error("AuthManager invalid URL: \(urlString)")
            throw MankaiErrorCode.authInvalidUrl.makeError()
        }

        Logger.authManager.debug("AuthManager request URL: \(url)")

        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = method
        urlRequest.setValue(contentType, forHTTPHeaderField: "Content-Type")

        urlRequest.httpShouldHandleCookies = false
        urlRequest.httpBody = body

        let version = sessionVersion
        let (data, response) =
            if let session {
                try await send(
                    urlRequest, using: session, serverURL: serverUrl, version: version, retry: retry
                )
            } else { try await send(urlRequest, through: .shared, version: version) }

        guard (200...299).contains(response.statusCode) else {
            let errorMsg =
                String(data: data, encoding: .utf8) ?? "HTTP error \(response.statusCode)"
            Logger.authManager.error("AuthManager request failed: \(errorMsg)")
            throw MankaiErrorCode.authRequestFailed.makeError(
                messageOverride: errorMsg,
                additionalUserInfo: MankaiErrorUserInfoKey.httpResponseInfo(response))
        }
        return (data, response)
    }

    private func send<Session: AuthSession>(
        _ request: URLRequest, using session: Session, serverURL: String, version: Int, retry: Bool
    ) async throws -> (Data, HTTPURLResponse) {
        var preparedRequest = request
        let state = session.prepare(&preparedRequest)
        let (data, response) = try await send(
            preparedRequest, through: session.transport, version: version)

        let shouldRetry: Bool
        do {
            shouldRetry = try await session.handleResponse(
                response, requestState: state, serverURL: serverURL, canRetry: retry
            ) { [weak self] change in
                guard let self, self.sessionVersion == version else { return }
                switch change { case .updated: self.saveSession(self.session, self._serverUrl)
                    case .expired: self.clearAuthentication()
                }
            }
        } catch  where MankaiErrorCode.requiresSourceSignIn(error) {
            onAuthenticationRequired?()
            throw error
        }

        guard shouldRetry, retry else { return (data, response) }
        guard version == sessionVersion else { throw CancellationError() }
        return try await send(
            request, using: session, serverURL: serverURL, version: version, retry: false)
    }

    private func send(_ request: URLRequest, through transport: URLSession, version: Int)
        async throws -> (Data, HTTPURLResponse)
    {
        let (data, response) =
            if handlesCloudflareChallenges {
                try await CloudflareChallengeService.shared.data(for: request, using: transport)
            } else { try await transport.data(for: request) }
        guard version == sessionVersion else { throw CancellationError() }
        guard let httpResponse = response as? HTTPURLResponse else {
            Logger.authManager.error("AuthManager invalid response type")
            throw MankaiErrorCode.authInvalidResponse.makeError()
        }
        if handlesCloudflareChallenges, CloudflareChallengeService.isChallenge(httpResponse) {
            throw MankaiErrorCode.authRequestFailed.makeError(
                additionalUserInfo: MankaiErrorUserInfoKey.httpResponseInfo(httpResponse))
        }
        return (data, httpResponse)
    }
}
