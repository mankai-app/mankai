//
//  KomgaPluginViews.swift
//  mankai
//
//  Created by Travis XU on 10/12/2026.
//

import SwiftUI

@MainActor enum KomgaPluginViews {
    static func setup(onAdd: @escaping @MainActor (Plugin) -> Void) -> some View {
        PluginAuthenticationForm(
            credentials: PasswordOrAPIKeyCredentials(),
            setup: .init(
                title: "komgaServer", serverSection: "komgaServerSettings",
                serverHint: "komgaServerIdSyncHint"),
            submit: { baseURL, name, credentials in
                let credentials = credentials.selectedCredentials
                let plugin = try KomgaPlugin(
                    baseUrl: baseURL, name: name, username: credentials.username,
                    password: credentials.password, apiKey: credentials.apiKey,
                    authMode: credentials.authMode)
                try await plugin.validateConnection()
                try Task.checkCancellation()
                onAdd(plugin)
            }, fields: { PasswordOrAPIKeyFields(credentials: $0) })
    }

    static func authentication(
        for plugin: KomgaPlugin, save: @escaping @MainActor () throws -> Void
    ) -> some View {
        PluginAuthenticationForm(
            source: plugin, save: save, fields: { PasswordOrAPIKeyFields(credentials: $0) })
    }
}
