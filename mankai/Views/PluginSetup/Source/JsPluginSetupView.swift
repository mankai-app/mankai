//
//  JsPluginSetupView.swift
//  mankai
//
//  Created by Travis XU on 10/12/2026.
//

import SwiftUI

struct JsPluginSetupView: View {
    private enum InputMode: String, CaseIterable, Identifiable {
        case url
        case json

        var id: String { rawValue }
        var titleKey: LocalizedStringKey {
            switch self { case .url: "url" case .json: "json"
            }
        }
    }

    let onAdd: @MainActor (Plugin) -> Void

    @State private var inputMode: InputMode = .url
    @State private var jsonInput = ""
    @State private var urlInput = ""

    var body: some View {
        VStack(spacing: 0) {
            Picker("source", selection: $inputMode) {
                ForEach(InputMode.allCases) { mode in Text(mode.titleKey).tag(mode) }
            }
            .pickerStyle(.segmented).padding()

            AuthenticatingPluginSetupForm(
                title: "js", canSubmit: !trimmedInput.isEmpty, load: loadPlugin, onAdd: onAdd
            ) {
                switch inputMode { case .url:
                    Section("url") {
                        TextField("pluginLink", text: $urlInput).keyboardType(.URL)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                    case .json:
                        Section("json") {
                            TextEditor(text: $jsonInput).textInputAutocapitalization(.never)
                                .autocorrectionDisabled().frame(minHeight: 200)
                        }
                }
            }
        }
        .background(Color(.systemGroupedBackground))
    }

    private var trimmedInput: String {
        switch inputMode { case .url: urlInput.trimmingCharacters(in: .whitespacesAndNewlines)
            case .json: jsonInput.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    private func loadPlugin() async throws -> any Plugin & PluginSignIn {
        let plugin: JsPlugin?
        switch inputMode { case .url: plugin = await JsPlugin.fromUrl(trimmedInput) case .json:
            plugin = trimmedInput.data(using: .utf8)
                .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
                .flatMap { JsPlugin.fromJson($0) }
        }

        try Task.checkCancellation()
        guard let plugin else {
            throw MankaiErrorCode.browseInvalidPlugin.makeError(
                messageOverride: String(localized: "failedToParseSource"))
        }
        return plugin
    }
}
