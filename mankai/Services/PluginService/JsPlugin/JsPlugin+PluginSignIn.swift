//
//  JsPlugin+PluginSignIn.swift
//  mankai
//
//  Created by Travis XU on 10/12/2026.
//

import Combine
import Foundation

extension JsPlugin: PluginSignIn {
    var browserLoginURL: URL? {
        guard let authentication, authentication.method.usesBrowser else { return nil }
        if authentication.method == .oauth { return try? authentication.oauthConfiguration().url }
        guard let endpoint = authentication.url else { return nil }

        return URL.normalizedHTTPURL(endpoint, allowsQuery: true, allowsFragment: true)
    }

    func loggedIn() async throws -> Bool {
        Logger.jsPlugin.debug("Checking isLoggedIn for plugin: \(id)")
        guard authentication != nil else { return false }
        guard hasScript(.isLoggedIn) else { throw MankaiErrorCode.authInvalidResponse.makeError() }

        let result = try await execute(.isLoggedIn)

        try Task.checkCancellation()
        guard let isLoggedIn = result as? Bool else {
            throw MankaiErrorCode.authInvalidResponse.makeError()
        }

        return isLoggedIn
    }

    func login(identifier: String, password: String, save: () throws -> Void) async throws {
        Logger.jsPlugin.debug("Checking basic login for plugin: \(id)")
        guard authentication?.method == .basic else { throw CancellationError() }
        guard hasScript(.loginBasic) else { throw MankaiErrorCode.authInvalidResponse.makeError() }

        let identifier = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        let result = try await execute(.loginBasic, [identifier, password])

        try Task.checkCancellation()
        guard let accepted = result as? Bool else {
            throw MankaiErrorCode.authInvalidResponse.makeError()
        }
        guard accepted else { throw MankaiErrorCode.authInvalidCredentials.makeError() }

        try save()
        configuredIdentifier = identifier
        configuredPassword = ""
        clearSignInNotification()
    }

    func makeBrowserLogin(save: @escaping @MainActor () throws -> Void) throws -> BrowserLogin {
        guard let authentication else { throw MankaiErrorCode.authInvalidUrl.makeError() }
        if authentication.method == .oauth { return try oauthLogin(authentication, save: save) }
        return try cookieLogin(save: save)
    }

    func logout(save: () throws -> Void) async throws {
        Logger.jsPlugin.debug("Logging out of plugin: \(id)")
        guard authentication != nil, hasScript(.logout) else {
            throw MankaiErrorCode.authInvalidResponse.makeError()
        }

        _ = try await execute(.logout)

        try Task.checkCancellation()

        guard try await loggedIn() == false else {
            throw MankaiErrorCode.authInvalidResponse.makeError()
        }

        try save()
        configuredIdentifier = ""
        configuredPassword = ""
    }

    private func cookieLogin(save: @escaping @MainActor () throws -> Void) throws -> BrowserLogin {
        guard let url = browserLoginURL else { throw MankaiErrorCode.authInvalidUrl.makeError() }

        guard hasScript(.loginWeb) else { throw MankaiErrorCode.authInvalidResponse.makeError() }

        let homeURL = _homePage.flatMap {
            URL.normalizedHTTPURL($0, allowsQuery: true, allowsFragment: true)
        }
        let login = CookieLogin(url: url, homeURL: homeURL)

        return BrowserLogin(cookie: login, sourceName: name ?? id) { cookies in
            Logger.jsPlugin.debug("Checking web login for plugin: \(self.id)")

            let values = cookies.map { cookie -> [String: Any] in
                var value: [String: Any] = [
                    "name": cookie.name, "value": cookie.value, "domain": cookie.domain,
                    "path": cookie.path, "secure": cookie.isSecure, "httpOnly": cookie.isHTTPOnly
                ]
                if let expires = cookie.expiresDate {
                    value["expires"] = expires.timeIntervalSince1970
                }
                return value
            }

            let result = try await self.execute(.loginWeb, [values])

            try Task.checkCancellation()
            guard let accepted = result as? Bool else {
                throw MankaiErrorCode.authInvalidResponse.makeError()
            }
            guard accepted else { return false }

            try save()
            self.clearSignInNotification()
            self.objectWillChange.send()

            return true
        }
    }

    private func oauthLogin(_ settings: AuthSettings, save: @escaping @MainActor () throws -> Void)
        throws -> BrowserLogin
    {
        guard hasScript(.loginOAuth) else { throw MankaiErrorCode.authInvalidResponse.makeError() }

        let oauth = try OAuthLogin(configuration: settings.oauthConfiguration())
        return BrowserLogin(oauth: oauth, sourceName: name ?? id) { result in
            guard self.authentication == settings else { throw CancellationError() }
            let accepted = try await self.execute(
                .loginOAuth, [result.callbackURL.absoluteString, result.token])

            try Task.checkCancellation()
            guard self.authentication == settings else { throw CancellationError() }
            guard let accepted = accepted as? Bool else {
                throw MankaiErrorCode.authInvalidResponse.makeError()
            }
            guard accepted else { throw MankaiErrorCode.authInvalidCredentials.makeError() }

            try save()
            self.clearSignInNotification()
            self.objectWillChange.send()
        }
    }
}

extension JsPlugin {
    func configureCredentials(from configuration: PluginURLConfiguration) {
        guard let authentication, authentication.method == .basic else {
            configuredIdentifier = ""
            configuredPassword = ""
            return
        }

        configuredIdentifier =
            PluginURLConfiguration.credentialIdentifier(
                in: configuration.configValues, preferring: authentication.identifierKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        configuredPassword =
            configuration.configValues["password"]?.trimmingCharacters(in: .whitespacesAndNewlines)
            ?? ""
    }
}
