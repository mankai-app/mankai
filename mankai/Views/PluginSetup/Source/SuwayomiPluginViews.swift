//
//  SuwayomiPluginViews.swift
//  mankai
//
//  Created by Travis XU on 10/12/2026.
//

import SwiftUI

@MainActor enum SuwayomiPluginViews {
    static func setup(onAdd: @escaping @MainActor (Plugin) -> Void) -> some View {
        PluginAuthenticationForm(
            credentials: SuwayomiPlugin.Credentials(),
            setup: .init(
                title: "suwayomiServer", serverSection: "suwayomiServerSettings",
                serverHint: "suwayomiServerIdSyncHint"),
            credentialHint: { _ in "suwayomiAuthenticationHint" },
            submit: { baseURL, name, credentials in
                let credentials = try credentials.validated()
                let plugin = try SuwayomiPlugin(
                    baseUrl: baseURL, name: name, username: credentials.username,
                    password: credentials.password, authMode: credentials.mode.rawValue)
                try await plugin.validateConnection()
                try Task.checkCancellation()
                onAdd(plugin)
            }, fields: { AuthenticationFields(credentials: $0) })
    }

    static func authentication(
        for plugin: SuwayomiPlugin, save: @escaping @MainActor () throws -> Void
    ) -> some View {
        PluginAuthenticationForm(
            source: plugin, save: save, credentialHint: { _ in "suwayomiAuthenticationHint" },
            fields: { AuthenticationFields(credentials: $0) })
    }

    private struct AuthenticationFields: View {
        @Binding var credentials: SuwayomiPlugin.Credentials

        var body: some View {
            Picker("authenticationMode", selection: $credentials.mode) {
                ForEach(SuwayomiConnectionConfiguration.AuthMode.allCases, id: \.self) {
                    Text(LocalizedStringKey($0.rawValue)).tag($0)
                }
            }

            if credentials.mode != .none {
                PluginPasswordFields(
                    username: $credentials.username, password: $credentials.password)
            }
        }
    }
}

extension SuwayomiPlugin.Credentials: PluginAuthenticationCredentials {
    mutating func autofill(from values: [String: String]) {
        if let username = PluginURLConfiguration.credentialIdentifier(in: values) {
            self.username = username
        }
        if let password = values["password"] { self.password = password }
        if let value = values["authMode"],
            let mode = SuwayomiConnectionConfiguration.AuthMode(rawValue: value)
        {
            self.mode = mode
        }
    }
}
