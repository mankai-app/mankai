//
//  FolderPluginSetupView.swift
//  mankai
//
//  Created by Travis XU on 10/12/2026.
//

import SwiftUI
import UniformTypeIdentifiers

struct FolderPluginSetupView: View {
    let onAdd: @MainActor (Plugin) -> Void

    @State private var selectedFolder: URL?
    @State private var isReadOnly = false
    @State private var showFileImporter = false
    @State private var importError: String?

    var body: some View {
        PluginSetupForm(title: "fs", canSubmit: selectedFolder != nil, submit: addPlugin) {
            Section {
                Button(action: { showFileImporter = true }) {
                    HStack {
                        Text("selectFolder")
                        Spacer()
                        if let selectedFolder {
                            Text(selectedFolder.lastPathComponent).foregroundColor(.secondary)
                        } else {
                            Text("none").foregroundColor(.secondary)
                        }
                    }
                }

                Toggle("readOnly", isOn: $isReadOnly)
            } header: {
                Text("fsSourceSettings")
            } footer: {
                Text("sourceIdSyncHint")
            }
        }
        .fileImporter(
            isPresented: $showFileImporter, allowedContentTypes: [.folder],
            allowsMultipleSelection: false
        ) { result in
            switch result { case .success(let urls): selectedFolder = urls.first
                case .failure(let error): importError = error.localizedDescription
            }
        }
        .alert(
            "failedToAddSource",
            isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })
        ) {
            Button("ok", role: .cancel) {}
        } message: {
            if let importError { Text(importError) }
        }
    }

    private func addPlugin() throws {
        guard let selectedFolder else { return }
        let plugin: ReadFsPlugin =
            isReadOnly
            ? try ReadFsPlugin(url: selectedFolder) : try ReadWriteFsPlugin(url: selectedFolder)
        onAdd(plugin)
    }
}
