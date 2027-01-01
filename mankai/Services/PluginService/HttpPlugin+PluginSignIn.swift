//
//  HttpPlugin+PluginSignIn.swift
//  mankai
//
//  Created by Travis XU on 10/12/2026.
//

import Combine
import Foundation
import GRDB

extension HttpPlugin: PluginSignIn {
    var authentication: AuthSettings? { loginState.authentication }

    var signInNotificationState: SignInNotificationState {
        get { loginState.notification }
        set { loginState.notification = newValue }
    }

    var configuredIdentifier: String {
        loginState.configValues.first { $0.key == authentication?.identifierKey }?.stringValue ?? ""
    }

    var configuredPassword: String {
        loginState.configValues.first { $0.key == "password" }?.stringValue ?? ""
    }

    func restoreAuthentication() async {
        guard !Task.isCancelled, !hasActiveSession, let credentials = configuredCredentials,
            !credentials.identifier.isEmpty, !credentials.password.isEmpty
        else { return }

        // Request setup validates the current source metadata before sending saved credentials.
        try? await getOrCreateSetupTask().value
    }

    func loggedIn() async -> Bool { hasActiveSession }

    func login(identifier: String, password: String, save: () throws -> Void) async throws {
        guard let authentication, authentication.method == .basic else { throw CancellationError() }

        let credentials = JWTAuthSession.Credentials(
            identifier: identifier.trimmingCharacters(in: .whitespacesAndNewlines),
            password: password, settings: authentication)

        let session = try await JWTAuthSession.signIn(
            credentials, serverURL: baseUrl, handlesCloudflareChallenges: true)
        try saveAuthentication(
            session,
            configValues: [
                ConfigValue(
                    key: authentication.identifierKey, value: .string(credentials.identifier)),
                ConfigValue(key: "password", value: .string(password))
            ], save: save)
    }

    var browserLoginURL: URL? {
        guard let authentication, authentication.method.usesBrowser else { return nil }
        return try? authentication.loginURL(serverURL: baseUrl)
    }

    func makeBrowserLogin(save: @escaping @MainActor () throws -> Void) throws -> BrowserLogin {
        if let authentication, authentication.method == .oauth {
            return try oauthLogin(authentication, save: save)
        }

        let login = try makeCookieLogin()
        return BrowserLogin(cookie: login, sourceName: name ?? id) { cookies in
            guard let cookie = cookies.first else { return false }

            let session = try CookieAuthSession(cookie: .init(cookie), login: login)
            try self.saveAuthentication(session, configValues: [], save: save)
            return true
        }
    }

    func logout(save: () throws -> Void) async throws {
        try saveAuthentication(nil, configValues: [], save: save)
    }

    private var hasActiveSession: Bool {
        if authentication?.method == .web {
            return (authManager.session as? CookieAuthSession)?.isValid == true
        }
        return authManager.loggedIn
    }

    private var configuredCredentials: JWTAuthSession.Credentials? {
        guard let authentication, authentication.method == .basic else { return nil }
        return .init(
            identifier: configuredIdentifier, password: configuredPassword, settings: authentication
        )
    }

    private func makeCookieLogin() throws -> CookieLogin {
        guard let authentication, authentication.method == .web else { throw CancellationError() }

        return try CookieLogin(settings: authentication, serverURL: baseUrl)
    }

    private func oauthLogin(_ settings: AuthSettings, save: @escaping @MainActor () throws -> Void)
        throws -> BrowserLogin
    {
        let oauth = try OAuthLogin(configuration: settings.oauthConfiguration(serverURL: baseUrl))
        return BrowserLogin(oauth: oauth, sourceName: name ?? id) { result in
            guard let session = OAuthAuthSession(token: result.token) else {
                throw MankaiErrorCode.authNoAccessTokenInResponse.makeError()
            }
            try self.saveAuthentication(session, configValues: [], save: save)
        }
    }

    private func saveAuthentication(
        _ session: (any AuthSession)?, configValues: [ConfigValue], save: () throws -> Void
    ) throws {
        if let session, Task.isCancelled {
            session.cancel()
            throw CancellationError()
        }

        let manager = authManager
        let previousValues = loginState.configValues
        let previousSession = loginState.persistedSession
        loginState.configValues = configValues
        loginState.persistedSession = SavedSession(session)

        do { try save() } catch {
            loginState.configValues = previousValues
            loginState.persistedSession = previousSession
            session?.cancel()
            throw error
        }

        if let session {
            manager.setSession(session)
            clearSignInNotification()
        } else {
            cancelSetup()
            manager.clearAuthentication()
        }
    }
}

extension HttpPlugin {
    struct LoginState {
        fileprivate var authentication: AuthSettings?
        fileprivate var configValues: [ConfigValue] = []
        fileprivate var persistedSession: SavedSession?
        fileprivate var notification: SignInNotificationState = .idle

        init(authentication: AuthSettings?) { self.authentication = authentication }
    }

    var encodedURL: String? { configuredURL(baseUrl, values: loginState.configValues) }

    func configureCredentials(from configuration: PluginURLConfiguration) {
        guard let authentication, authentication.method == .basic else {
            loginState.configValues = []
            return
        }

        var configValues: [ConfigValue] = []
        if let identifier = PluginURLConfiguration.credentialIdentifier(
            in: configuration.configValues, preferring: authentication.identifierKey)
        {
            configValues.append(
                ConfigValue(
                    key: authentication.identifierKey,
                    value: .string(identifier.trimmingCharacters(in: .whitespacesAndNewlines))))
        }
        if let password = configuration.configValues["password"] {
            configValues.append(
                ConfigValue(
                    key: "password",
                    value: .string(password.trimmingCharacters(in: .whitespacesAndNewlines))))
        }
        loginState.configValues = configValues
    }

    func loadAuthentication(from configValues: [ConfigValue]) {
        let keys = basicCredentialKeys
        loginState.configValues = configValues.filter { keys.contains($0.key) }

        loginState.persistedSession = SavedSession(in: configValues, method: authentication?.method)
    }

    func storedConfigValues() throws -> [ConfigValue] {
        var storedConfigValues = loginState.configValues

        if let value = try loginState.persistedSession?.configValue() {
            storedConfigValues.append(value)
        }

        return storedConfigValues
    }

    func makeAuthManager() -> AuthManager {
        AuthManager(
            serverURL: baseUrl, session: restoreSession(), handlesCloudflareChallenges: true,
            onAuthenticationRequired: { [weak self] in self?.showSignInNotification() }
        ) { [weak self] session, _ in
            guard let self else { return }
            self.persistSession(session)
            self.objectWillChange.send()
        }
    }

    func ensureAuthenticated() async throws {
        try Task.checkCancellation()
        guard let authentication else { return }

        switch authentication.method { case .basic:
            guard let credentials = configuredCredentials else { return }
            guard !credentials.identifier.isEmpty, !credentials.password.isEmpty else {
                throw MankaiErrorCode.authSignInRequired.makeError()
            }

            if (authManager.session as? JWTAuthSession)?.credentials != credentials {
                try await JWTAuthSession.signIn(credentials, using: authManager)
                clearSignInNotification()
            }
            case .web:
                guard (authManager.session as? CookieAuthSession)?.isValid == true else {
                    throw MankaiErrorCode.authWebLoginRequired.makeError()
                }
            case .oauth:
                guard authManager.session is OAuthAuthSession else {
                    throw MankaiErrorCode.authSignInRequired.makeError()
                }
        }
    }

    func updateAuthentication(_ settings: AuthSettings?) {
        guard settings != authentication else { return }

        loginState.authentication = settings
        loginState.persistedSession = nil

        let keys = basicCredentialKeys
        loginState.configValues.removeAll { !keys.contains($0.key) }

        authManager.clearAuthentication()
    }

    func persistSession(_ session: (any AuthSession)?) {
        let snapshot = SavedSession(session)
        guard snapshot != loginState.persistedSession else { return }

        do {
            guard let dbPool = DbService.shared.appDb else {
                throw MankaiErrorCode.pluginHttpDatabaseNotAvailable.makeError()
            }

            let configValue = try snapshot?.configValue()
            let keys = basicCredentialKeys
            let didSave = try dbPool.write { db in
                // A replaced source may have its own credentials or a newer session.
                guard var model = try HttpPluginModel.fetchOne(db, key: id),
                    model.baseUrl == baseUrl, model.meta.authentication == authentication,
                    SavedSession(in: model.configValues, method: authentication?.method)
                        == loginState.persistedSession
                else { return false }

                let storedCredentials = model.configValues.filter { keys.contains($0.key) }
                guard configuredURL(baseUrl, values: storedCredentials) == encodedURL else {
                    return false
                }

                model.configValues.removeAll(where: SavedSession.isSessionValue)
                if let configValue { model.configValues.append(configValue) }
                try model.update(db, columns: ["configValues"])
                return true
            }
            if didSave { loginState.persistedSession = snapshot }
        } catch {
            Logger.httpPlugin.error(
                "Failed to persist authentication for plugin: \(id)", error: error)
        }
    }

    private var basicCredentialKeys: [String] {
        guard let authentication, authentication.method == .basic else { return [] }

        return [authentication.identifierKey, "password"]
    }

    private func restoreSession() -> (any AuthSession)? {
        switch loginState.persistedSession { case .jwt(let tokens):
            guard let credentials = configuredCredentials, !credentials.identifier.isEmpty,
                !credentials.password.isEmpty
            else { return nil }
            return JWTAuthSession(
                credentials: credentials, tokens: tokens, handlesCloudflareChallenges: true)
            case .cookie(let cookie):
                return try? CookieAuthSession(cookie: cookie, login: makeCookieLogin())
            case .oauth(let token): return OAuthAuthSession(token: token)
            case nil: return nil
        }
    }

    fileprivate enum SavedSession: Equatable {
        private static let jwtKey = "jwtTokens"
        private static let cookieKey = "webCookie"
        private static let oauthKey = "oauthToken"

        case jwt(JWTAuthSession.Tokens)
        case cookie(CookieAuthSession.Cookie)
        case oauth(String)

        @MainActor init?(_ session: (any AuthSession)?) {
            if let session = session as? JWTAuthSession {
                self = .jwt(session.tokens)
            } else if let session = session as? CookieAuthSession {
                self = .cookie(session.cookie)
            } else if let session = session as? OAuthAuthSession {
                self = .oauth(session.token)
            } else {
                return nil
            }
        }

        init?(in values: [ConfigValue], method: AuthSettings.Method?) {
            switch method { case .basic:
                guard
                    let tokens = Self.decode(
                        JWTAuthSession.Tokens.self, key: Self.jwtKey, in: values)
                else { return nil }
                self = .jwt(tokens)
                case .web:
                    guard
                        let cookie = Self.decode(
                            CookieAuthSession.Cookie.self, key: Self.cookieKey, in: values)
                    else { return nil }
                    self = .cookie(cookie)
                case .oauth:
                    guard let token = Self.decode(String.self, key: Self.oauthKey, in: values)
                    else { return nil }
                    self = .oauth(token)
                case nil: return nil
            }
        }

        private static func decode<Value: Decodable>(
            _ type: Value.Type, key: String, in values: [ConfigValue]
        ) -> Value? {
            guard let value = values.first(where: { $0.key == key })?.stringValue else {
                return nil
            }
            return try? JSONDecoder().decode(type, from: Data(value.utf8))
        }

        func configValue() throws -> ConfigValue {
            let key: String
            let data: Data
            switch self { case .jwt(let tokens):
                key = Self.jwtKey
                data = try JSONEncoder().encode(tokens)
                case .cookie(let cookie):
                    key = Self.cookieKey
                    data = try JSONEncoder().encode(cookie)
                case .oauth(let token):
                    key = Self.oauthKey
                    data = try JSONEncoder().encode(token)
            }
            return ConfigValue(key: key, value: .string(String(decoding: data, as: UTF8.self)))
        }

        static func isSessionValue(_ value: ConfigValue) -> Bool {
            value.key == jwtKey || value.key == cookieKey || value.key == oauthKey
        }
    }
}
