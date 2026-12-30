//
//  PluginCredentialConfiguration.swift
//  mankai
//
//  Created by Travis XU on 10/12/2026.
//

import Foundation

@MainActor protocol PluginCredentialConfigurable: AnyObject {
    associatedtype Credentials: Sendable

    var configuredCredentials: Credentials { get }

    /// Validate and stage credentials before calling save. Restore the previous state if save throws.
    func updateCredentials(_ credentials: Credentials, save: @MainActor () throws -> Void)
        async throws
}

struct PasswordOrAPIKeyCredentials: Sendable {
    enum Mode: String, Sendable {
        case password
        case apiKey = "api_key"
    }

    var authMode: Mode = .password
    var username = ""
    var password = ""
    var apiKey = ""

    /// Returns nil when a setup link contains no credential fields.
    static func fromSetupLink(_ values: [String: String]) -> Self? {
        let username = PluginURLConfiguration.credentialIdentifier(in: values)
        guard
            username != nil || values["password"] != nil || values["apiKey"] != nil
                || values["authMode"] != nil
        else { return nil }

        let apiKey = values["apiKey"] ?? ""
        let inferredMode: Mode =
            apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .password : .apiKey
        return Self(
            authMode: values["authMode"].flatMap(Mode.init(rawValue:)) ?? inferredMode,
            username: username ?? "", password: values["password"] ?? "", apiKey: apiKey)
    }

    var selectedCredentials: Self {
        switch authMode { case .password: Self(username: username, password: password) case .apiKey:
            Self(authMode: .apiKey, apiKey: apiKey)
        }
    }
}
