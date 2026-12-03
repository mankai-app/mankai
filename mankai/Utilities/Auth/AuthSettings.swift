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
    }

    static let basic = Self(method: .basic)

    let method: Method
    var url: String?
    var useEmail: Bool?
    var cookieKey: String?

    var identifierKey: String { useEmail == true ? "email" : "username" }

    func loginURL(serverURL: String) throws -> URL {
        if method == .web, cookieKey?.isEmpty == true {
            throw MankaiErrorCode.authInvalidCredentials.makeError()
        }

        guard let base = URL.normalizedHTTPURL(serverURL, ensuresTrailingSlash: true) else {
            throw MankaiErrorCode.authInvalidServerUrl.makeError()
        }

        if let url, !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            let resolved = URL(string: url, relativeTo: base)?.absoluteURL,
            let endpoint = URL.normalizedHTTPURL(
                resolved.absoluteString, allowsQuery: true, allowsFragment: method == .web)
        {
            return endpoint
        }

        if url == nil, method == .basic {
            return base.appendingPathComponent("auth").appendingPathComponent("login")
        }

        throw MankaiErrorCode.authInvalidUrl.makeError()
    }
}
