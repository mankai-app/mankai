//
//  JWTAuthSession.swift
//  mankai
//
//  Created by Travis XU on 3/12/2026.
//

import Foundation

@MainActor final class JWTAuthSession: AuthSession {
    struct Credentials: Equatable {
        let identifier: String
        let password: String
        var settings: AuthSettings = .basic
    }

    struct Tokens: Codable, Equatable {
        let refresh: String
        let access: String
    }

    let credentials: Credentials
    private(set) var tokens: Tokens
    private let handlesCloudflareChallenges: Bool
    private var refreshTask: Task<Void, Error>?

    var transport: URLSession { .shared }

    init(credentials: Credentials, tokens: Tokens, handlesCloudflareChallenges: Bool = false) {
        self.credentials = credentials
        self.tokens = tokens
        self.handlesCloudflareChallenges = handlesCloudflareChallenges
    }

    convenience init?(defaults: UserDefaults, id: String) {
        guard let username = defaults.string(forKey: "\(id).username"),
            let password = defaults.string(forKey: "\(id).password"),
            let refresh = defaults.string(forKey: "\(id).refreshToken"),
            let access = defaults.string(forKey: "\(id).accessToken")
        else { return nil }

        self.init(
            credentials: .init(identifier: username, password: password),
            tokens: .init(refresh: refresh, access: access))
    }

    static func save(_ session: JWTAuthSession?, to defaults: UserDefaults, id: String) {
        defaults.set(session?.credentials.identifier, forKey: "\(id).username")
        defaults.set(session?.credentials.password, forKey: "\(id).password")
        defaults.set(session?.tokens.refresh, forKey: "\(id).refreshToken")
        defaults.set(session?.tokens.access, forKey: "\(id).accessToken")
    }

    static func signIn(_ credentials: Credentials, using manager: AuthManager) async throws {
        let version = manager.sessionVersion
        let session = try await signIn(
            credentials, serverURL: manager.serverUrl,
            handlesCloudflareChallenges: manager.handlesCloudflareChallenges)
        guard version == manager.sessionVersion else {
            if (manager.session as? JWTAuthSession)?.credentials == credentials { return }
            throw CancellationError()
        }
        manager.setSession(session)
    }

    static func signIn(
        _ credentials: Credentials, serverURL: String?, handlesCloudflareChallenges: Bool = false
    ) async throws -> JWTAuthSession {
        guard let serverURL, !credentials.identifier.isEmpty, !credentials.password.isEmpty else {
            throw MankaiErrorCode.authMissingCredentialsOrServerUrl.makeError()
        }

        let tokens = try await fetchTokens(
            credentials, serverURL: serverURL,
            handlesCloudflareChallenges: handlesCloudflareChallenges)
        try Task.checkCancellation()
        return JWTAuthSession(
            credentials: credentials, tokens: tokens,
            handlesCloudflareChallenges: handlesCloudflareChallenges)
    }

    func prepare(_ request: inout URLRequest) -> String {
        request.setValue("Bearer \(tokens.access)", forHTTPHeaderField: "Authorization")
        return tokens.access
    }

    func handleResponse(
        _ response: HTTPURLResponse, requestState accessToken: String, serverURL: String,
        canRetry: Bool, onChange: @escaping @MainActor (AuthSessionChange) -> Void
    ) async throws -> Bool {
        guard canRetry, response.statusCode == 401 || response.statusCode == 403 else {
            return false
        }
        if accessToken == tokens.access {
            try await refresh(serverURL: serverURL, onChange: onChange)
        }
        return true
    }

    private func refresh(
        serverURL: String, onChange: @escaping @MainActor (AuthSessionChange) -> Void
    ) async throws {
        if let refreshTask { return try await refreshTask.value }

        Logger.authManager.warning("AuthManager request 401/403, retrying with token refresh")
        let task = Task {
            defer { self.refreshTask = nil }
            do {
                let renewed = try await Self.renew(
                    self.tokens.refresh, credentials: self.credentials, serverURL: serverURL,
                    handlesCloudflareChallenges: self.handlesCloudflareChallenges)
                try Task.checkCancellation()
                self.tokens = renewed
                onChange(.updated)
            } catch let error where MankaiErrorCode.authInvalidCredentials.matches(error) {
                onChange(.expired)
                throw error
            }
        }
        refreshTask = task
        try await task.value
    }

    func cancel() { refreshTask?.cancel() }

    private static func fetchTokens(
        _ credentials: Credentials, serverURL: String, handlesCloudflareChallenges: Bool
    ) async throws -> Tokens {
        let url = try credentials.settings.loginURL(serverURL: serverURL)
        let body = [
            credentials.settings.identifierKey: credentials.identifier,
            "password": credentials.password
        ]
        let (data, response) = try await post(
            to: url, body: body, handlesCloudflareChallenges: handlesCloudflareChallenges)

        if response.statusCode == 401 || response.statusCode == 403 {
            throw MankaiErrorCode.authInvalidCredentials.makeError(
                additionalUserInfo: MankaiErrorUserInfoKey.httpResponseInfo(response))
        }

        guard response.statusCode == 200 else {
            throw MankaiErrorCode.authRequestFailed.makeError(
                additionalUserInfo: MankaiErrorUserInfoKey.httpResponseInfo(response))
        }

        let result = try decodeResponse(data)
        guard let refreshToken = result.refreshToken, !refreshToken.isEmpty else {
            throw MankaiErrorCode.authNoRefreshTokenInResponse.makeError()
        }

        return try await refreshTokens(
            using: refreshToken, serverURL: serverURL,
            handlesCloudflareChallenges: handlesCloudflareChallenges)
    }

    private static func renew(
        _ refreshToken: String, credentials: Credentials, serverURL: String,
        handlesCloudflareChallenges: Bool
    ) async throws -> Tokens {
        do {
            return try await refreshTokens(
                using: refreshToken, serverURL: serverURL,
                handlesCloudflareChallenges: handlesCloudflareChallenges)
        } catch let error where MankaiErrorCode.authRefreshFailed.matches(error) {
            let status = (error as NSError).userInfo[MankaiErrorUserInfoKey.httpStatusCode] as? Int

            guard status == 401 || status == 403 else { throw error }

            return try await fetchTokens(
                credentials, serverURL: serverURL,
                handlesCloudflareChallenges: handlesCloudflareChallenges)
        }
    }

    private static func refreshTokens(
        using refreshToken: String, serverURL: String, handlesCloudflareChallenges: Bool
    ) async throws -> Tokens {
        guard let base = URL.normalizedHTTPURL(serverURL, ensuresTrailingSlash: true) else {
            throw MankaiErrorCode.authInvalidServerUrl.makeError()
        }

        let url = base.appendingPathComponent("auth").appendingPathComponent("refresh")
        let (data, response) = try await post(
            to: url, body: ["refreshToken": refreshToken],
            handlesCloudflareChallenges: handlesCloudflareChallenges)

        guard response.statusCode == 200 else {
            throw MankaiErrorCode.authRefreshFailed.makeError(
                additionalUserInfo: MankaiErrorUserInfoKey.httpResponseInfo(response))
        }

        let result = try decodeResponse(data)
        guard let accessToken = result.accessToken, !accessToken.isEmpty else {
            throw MankaiErrorCode.authNoAccessTokenInResponse.makeError()
        }

        let renewedRefreshToken = result.refreshToken.flatMap { $0.isEmpty ? nil : $0 }
        return Tokens(refresh: renewedRefreshToken ?? refreshToken, access: accessToken)
    }

    private struct TokenResponse: Decodable {
        let refreshToken: String?
        let accessToken: String?
    }

    private static func decodeResponse(_ data: Data) throws -> TokenResponse {
        guard let result = try? JSONDecoder().decode(TokenResponse.self, from: data) else {
            throw MankaiErrorCode.authInvalidJsonResponse.makeError()
        }

        return result
    }

    private static func post(to url: URL, body: [String: String], handlesCloudflareChallenges: Bool)
        async throws -> (Data, HTTPURLResponse)
    {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)

        let (data, response) =
            if handlesCloudflareChallenges {
                try await CloudflareChallengeService.shared.data(for: request)
            } else { try await URLSession.shared.data(for: request) }

        guard let response = response as? HTTPURLResponse else {
            throw MankaiErrorCode.authInvalidResponse.makeError()
        }
        if handlesCloudflareChallenges, CloudflareChallengeService.isChallenge(response) {
            throw MankaiErrorCode.authRequestFailed.makeError(
                additionalUserInfo: MankaiErrorUserInfoKey.httpResponseInfo(response))
        }

        return (data, response)
    }
}
