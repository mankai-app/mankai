//
//  OpdsBrowsablePluginSetupView.swift
//  mankai
//
//  Created by Travis XU on 10/12/2026.
//

import SwiftUI

struct OpdsBrowsablePluginSetupView: View {
    @Binding var isProcessing: Bool
    let onAdd: @MainActor (BrowsablePlugin) -> Void
    let onError: @MainActor (Error, LocalizedStringKey) -> Void

    @State private var name = ""
    @State private var catalogURL = ""
    @State private var username = ""
    @State private var password = ""

    var body: some View {
        BrowsablePluginSetupForm(
            title: "opds", name: $name, isProcessing: $isProcessing,
            canSubmit: !catalogURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            nameHint: "opdsShareIdSyncHint", submit: addShare, onError: onError
        ) {
            Section {
                TextField("catalogUrl", text: $catalogURL).keyboardType(.URL)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .textContentType(.URL)

                PluginPasswordFields(username: $username, password: $password)
            } header: {
                Text("opdsSettings")
            } footer: {
                Text("opdsSettingsFooter")
            }
        }
    }

    private func addShare() async throws {
        let configuration = try OpdsConnectionConfiguration(
            catalogURL: catalogURL, username: username, password: password)
        let session = OpdsSession(configuration: configuration)
        let share = try await OpdsBrowsablePlugin(session: session, name: name)
        try Task.checkCancellation()
        onAdd(share)
    }
}
