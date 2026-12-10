//
//  JsPluginSetupView.swift
//  mankai
//
//  Created by Travis XU on 10/12/2026.
//

import SwiftUI

struct JsPluginSetupView: View {
    let onAdd: @MainActor (Plugin) -> Void

    @State private var useJson = false
    @State private var jsonInput = ""
    @State private var urlInput = ""

    var body: some View {
        AuthenticatingPluginSetupForm(
            title: "js", canSubmit: useJson ? !jsonInput.isEmpty : !urlInput.isEmpty,
            load: loadPlugin, onAdd: onAdd
        ) {
            Section("jsPluginSettings") {
                Toggle("useJson", isOn: $useJson)
                if useJson {
                    TextField("json", text: $jsonInput).textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } else {
                    TextField("pluginLink", text: $urlInput).keyboardType(.URL)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                }
            }
        }
    }

    private func loadPlugin() async throws -> any Plugin & PluginSignIn {
        let plugin: JsPlugin?
        if useJson {
            plugin = jsonInput.data(using: .utf8)
                .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
                .flatMap { JsPlugin.fromJson($0) }
        } else {
            plugin = await JsPlugin.fromUrl(urlInput)
        }

        try Task.checkCancellation()
        guard let plugin else {
            throw MankaiErrorCode.browseInvalidPlugin.makeError(
                messageOverride: String(localized: "failedToParseSource"))
        }
        return plugin
    }
}
