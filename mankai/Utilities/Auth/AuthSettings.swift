//
//  AuthSettings.swift
//  mankai
//
//  Created by Travis XU on 2/12/2026.
//

import Foundation

struct AuthSettings: Codable, Equatable, Sendable {
    enum Method: String, Codable, Sendable {
        case basic
        case web
        case oauth

        var usesBrowser: Bool { self != .basic }
    }

    static let basic = Self(method: .basic)

    let method: Method
    var url: String?
    var useEmail: Bool?
    var cookieKey: String?
    var callbackScheme: String?
    var pkce: Bool?
    var tokenUrl: String?

    var identifierKey: String { useEmail == true ? "email" : "username" }

    func loginURL(serverURL: String) throws -> URL {
        if method == .oauth { return try oauthConfiguration(serverURL: serverURL).url }

        if method == .web, cookieKey?.isEmpty == true {
            throw MankaiErrorCode.authInvalidCredentials.makeError()
        }

        guard let base = URL.normalizedHTTPURL(serverURL, ensuresTrailingSlash: true) else {
            throw MankaiErrorCode.authInvalidServerUrl.makeError()
        }

        if let endpoint = Self.endpoint(url, relativeTo: base, allowsFragment: method == .web) {
            return endpoint
        }

        if url == nil, method == .basic {
            return base.appendingPathComponent("auth").appendingPathComponent("login")
        }

        throw MankaiErrorCode.authInvalidUrl.makeError()
    }

    func oauthConfiguration(serverURL: String? = nil) throws -> OAuthLogin.Configuration {
        let base = serverURL.flatMap { URL.normalizedHTTPURL($0, ensuresTrailingSlash: true) }
        if serverURL != nil, base == nil { throw MankaiErrorCode.authInvalidServerUrl.makeError() }

        guard method == .oauth, let pkce,
            let url = Self.endpoint(url, relativeTo: base, allowsFragment: !pkce),
            let scheme = callbackScheme?.lowercased(), scheme != "http", scheme != "https",
            scheme.wholeMatch(of: /[a-z][a-z0-9+.-]*/) != nil
        else { throw MankaiErrorCode.authInvalidUrl.makeError() }

        let tokenURL = pkce ? Self.endpoint(tokenUrl, relativeTo: base) : nil
        guard !pkce || tokenURL != nil else { throw MankaiErrorCode.authInvalidUrl.makeError() }

        return OAuthLogin.Configuration(url: url, callbackScheme: scheme, tokenURL: tokenURL)
    }

    private static func endpoint(
        _ value: String?, relativeTo base: URL?, allowsFragment: Bool = false
    ) -> URL? {
        guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            let resolved = URL(string: value, relativeTo: base)?.absoluteURL
        else { return nil }

        return URL.normalizedHTTPURL(
            resolved.absoluteString, allowsQuery: true, allowsFragment: allowsFragment)
    }
}
