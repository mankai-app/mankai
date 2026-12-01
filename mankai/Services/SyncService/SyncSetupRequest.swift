//
//  SyncSetupRequest.swift
//  mankai
//
//  Created by Travis XU on 1/12/2026.
//

import Foundation

enum SyncSetupRequest {
    struct HTTPCredentials {
        let username: String
        let password: String
    }

    case http(URL, credentials: HTTPCredentials?)
    case supabase(URL, key: String)

    init?(url: URL) {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
            components.scheme?.lowercased() == "mankai",
            components.host?.lowercased() == "setup-sync",
            components.path.isEmpty || components.path == "/", components.user == nil,
            components.password == nil, components.port == nil, components.fragment == nil,
            let queryItems = components.queryItems, queryItems.count == 1,
            let item = queryItems.first, let encodedURL = item.value,
            let address = Base62.decode(encodedURL)
        else { return nil }

        let request: Self?
        switch item.name.lowercased() { case "http": request = Self.httpSetup(address)
            case "supabase": request = Self.supabaseSetup(address)
            default: return nil
        }
        guard let request else { return nil }
        if let port = request.serverURL.port, !URL.isValidPort(port) { return nil }
        self = request
    }

    private static func httpSetup(_ address: String) -> Self? {
        guard let url = URL.normalizedHTTPURL(address, allowsCredentials: true, allowsQuery: true),
            var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return nil }

        var username = components.user
        var password = components.password
        for item in components.queryItems ?? [] {
            switch item.name { case "username" where username == nil: username = item.value ?? ""
                case "password" where password == nil: password = item.value ?? ""
                default: return nil
            }
        }

        components.user = nil
        components.password = nil
        components.queryItems = nil
        guard let serverURL = components.url else { return nil }

        if username == nil, password == nil { return .http(serverURL, credentials: nil) }
        guard let username, !username.isEmpty, let password, !password.isEmpty else { return nil }
        return .http(
            serverURL, credentials: HTTPCredentials(username: username, password: password))
    }

    private static func supabaseSetup(_ address: String) -> Self? {
        guard let url = URL.normalizedHTTPURL(address, allowsQuery: true),
            var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
            let queryItems = components.queryItems, queryItems.count == 1,
            let item = queryItems.first, item.name == "key",
            let key = item.value?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty
        else { return nil }

        components.queryItems = nil
        guard let serverURL = components.url else { return nil }
        return .supabase(serverURL, key: key)
    }

    var serverURL: URL {
        switch self { case .http(let url, _), .supabase(let url, _): url
        }
    }

    @MainActor var engine: SyncEngine {
        switch self { case .http: HttpEngine.shared case .supabase: SupabaseEngine.shared
        }
    }
}
