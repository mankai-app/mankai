//
//  WebDavBrowsablePluginSetupView.swift
//  mankai
//
//  Created by Travis XU on 10/12/2026.
//

import SwiftUI

struct WebDavBrowsablePluginSetupView: View {
    @Binding var isProcessing: Bool
    let onAdd: @MainActor (BrowsablePlugin) -> Void
    let onError: @MainActor (Error, LocalizedStringKey) -> Void

    @State private var name = ""
    @State private var serverURL = ""
    @State private var username = ""
    @State private var password = ""

    var body: some View {
        BrowsablePluginSetupForm(
            title: "webdav", name: $name, isProcessing: $isProcessing,
            canSubmit: !serverURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            submit: addShare, onError: onError
        ) {
            Section {
                TextField("serverUrl", text: $serverURL).keyboardType(.URL)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .textContentType(.URL)

                PluginPasswordFields(username: $username, password: $password)
            } header: {
                Text("webdavSettings")
            } footer: {
                Text("webdavSettingsFooter")
            }
        }
    }

    private func addShare() async throws {
        let configuration = try WebDavConnectionConfiguration(
            baseURL: serverURL, username: username, password: password)
        let session = WebDavSession(configuration: configuration)
        let share = try await WebDavBrowsablePlugin(session: session, name: name)
        try Task.checkCancellation()
        onAdd(share)
    }
}
