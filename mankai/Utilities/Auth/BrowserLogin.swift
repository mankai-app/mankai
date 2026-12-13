//
//  BrowserLogin.swift
//  mankai
//
//  Created by Travis XU on 10/12/2026.
//

import Foundation

struct BrowserLogin: Identifiable {
    enum Capture {
        case cookie(CookieLogin, @MainActor ([HTTPCookie]) async throws -> Bool)
        case challenge(CookieLogin, @MainActor ([HTTPCookie], String) async throws -> Bool)
        case oauth(OAuthLogin, @MainActor (OAuthLogin.Result) async throws -> Void)
    }

    let id = UUID()
    let sourceName: String
    let capture: Capture

    init(
        cookie: CookieLogin, sourceName: String,
        complete: @escaping @MainActor ([HTTPCookie]) async throws -> Bool
    ) {
        self.sourceName = sourceName
        capture = .cookie(cookie, complete)
    }

    init(
        challenge: CookieLogin, sourceName: String,
        complete: @escaping @MainActor ([HTTPCookie], String) async throws -> Bool
    ) {
        self.sourceName = sourceName
        capture = .challenge(challenge, complete)
    }

    init(
        oauth: OAuthLogin, sourceName: String,
        complete: @escaping @MainActor (OAuthLogin.Result) async throws -> Void
    ) {
        self.sourceName = sourceName
        capture = .oauth(oauth, complete)
    }
}
