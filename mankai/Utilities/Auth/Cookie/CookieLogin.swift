//
//  CookieLogin.swift
//  mankai
//
//  Created by Travis XU on 10/12/2026.
//

import Foundation

struct CookieLogin: Sendable {
    static let cloudflareClearanceCookieName = "cf_clearance"

    private enum Scope: Sendable {
        case session(serverURL: URL, key: String)
        case script([URL])
    }

    let url: URL
    private let scope: Scope

    init(settings: AuthSettings, serverURL: String) throws {
        guard let server = URL.normalizedHTTPURL(serverURL, ensuresTrailingSlash: true) else {
            throw MankaiErrorCode.authInvalidServerUrl.makeError()
        }

        url = try settings.loginURL(serverURL: serverURL)
        scope = .session(serverURL: server, key: settings.cookieKey ?? "mankai-session")
    }

    init(url: URL, homeURL: URL?) {
        self.url = url
        scope = .script([url] + (homeURL.map { [$0] } ?? []))
    }

    private init(url: URL, scope: Scope) {
        self.url = url
        self.scope = scope
    }

    static func cloudflareChallenge(url: URL) -> Self {
        Self(url: url, scope: .session(serverURL: url, key: cloudflareClearanceCookieName))
    }

    func accepts(_ cookie: CookieAuthSession.Cookie) -> Bool {
        guard case .session(let serverURL, let key) = scope else { return false }
        return cookie.name == key && cookie.applies(to: serverURL)
    }

    func capture(_ cookies: [HTTPCookie]) -> [HTTPCookie] {
        switch scope { case .session:
            let cookie = cookies.lazy.filter { accepts(.init($0)) }
                .max { $0.path.count < $1.path.count }
            return cookie.map { [$0] } ?? []
            case .script(let urls):
                // Keep cookies from unrelated sign-in providers in the browser.
                return cookies.filter { cookie in
                    guard cookie.expiresDate.map({ $0 > Date() }) ?? true else { return false }
                    return urls.contains {
                        CookieAuthSession.Cookie.matchesDomain(
                            cookie.domain, secure: cookie.isSecure, for: $0)
                    }
                }
        }
    }
}
