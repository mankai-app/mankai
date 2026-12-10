//
//  HttpPluginSetupView.swift
//  mankai
//
//  Created by Travis XU on 10/12/2026.
//

import SwiftUI

struct HttpPluginSetupView: View {
    let onAdd: @MainActor (Plugin) -> Void

    @State private var urlInput = ""

    var body: some View {
        AuthenticatingPluginSetupForm(
            title: "mankaiCompatible", canSubmit: PluginURLConfiguration(urlInput) != nil,
            load: loadPlugin, onAdd: onAdd
        ) {
            Section("mankaiCompatibleServerSettings") {
                TextField("serverUrl", text: $urlInput).keyboardType(.URL)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            }
        }
    }

    private func loadPlugin() async throws -> any Plugin & PluginSignIn {
        guard let plugin = await HttpPlugin.fromUrl(urlInput) else {
            throw MankaiErrorCode.browseInvalidPlugin.makeError(
                messageOverride: String(localized: "failedToParseSource"))
        }

        try Task.checkCancellation()
        return plugin
    }
}
