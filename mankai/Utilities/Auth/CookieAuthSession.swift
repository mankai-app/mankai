//
//  CookieAuthSession.swift
//  mankai
//
//  Created by Travis XU on 3/12/2026.
//

import Foundation

@MainActor final class CookieAuthSession: AuthSession {
    struct Login: Identifiable {
        let id = UUID()
        let url: URL
        let cookieKey: String
        private let serverURL: URL

        init(settings: AuthSettings, serverURL: String) throws {
            guard let server = URL.normalizedHTTPURL(serverURL, ensuresTrailingSlash: true) else {
                throw MankaiErrorCode.authInvalidServerUrl.makeError()
            }

            url = try settings.loginURL(serverURL: serverURL)
            cookieKey = settings.cookieKey ?? "mankai-session"
            self.serverURL = server
        }

        func accepts(_ cookie: Cookie) -> Bool {
            cookie.name == cookieKey && cookie.applies(to: serverURL)
        }

        func captureCookie(from cookies: [HTTPCookie]) -> Cookie? {
            cookies.lazy.map(Cookie.init).filter(accepts).max { $0.path.count < $1.path.count }
        }
    }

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
                let host = url.host?.lowercased(), !secure || url.scheme == "https"
            else { return false }

            let domain = domain.lowercased()
            let matchesDomain =
                if domain.hasPrefix(".") {
                    host == String(domain.dropFirst()) || host.hasSuffix(domain)
                } else { host == domain }

            let urlPath = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .percentEncodedPath
            let requestPath = urlPath.flatMap { $0.isEmpty ? nil : $0 } ?? "/"

            return matchesDomain
                && (requestPath == path
                    || requestPath.hasPrefix(path.hasSuffix("/") ? path : path + "/"))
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
    private let login: Login
    private(set) var cookie: Cookie

    var isValid: Bool { login.accepts(cookie) }

    init(cookie: Cookie, login: Login) throws {
        let configuration = URLSessionConfiguration.ephemeral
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

        let updated = login.captureCookie(from: cookieStorage.cookies ?? [])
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
