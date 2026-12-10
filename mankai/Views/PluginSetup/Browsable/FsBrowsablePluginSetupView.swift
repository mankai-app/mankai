//
//  FsBrowsablePluginSetupView.swift
//  mankai
//
//  Created by Travis XU on 10/12/2026.
//

import SwiftUI
import UniformTypeIdentifiers

struct FsBrowsablePluginSetupView: View {
    @Binding var isProcessing: Bool
    let onAdd: @MainActor (BrowsablePlugin) -> Void
    let onError: @MainActor (Error, LocalizedStringKey) -> Void

    @State private var name = ""
    @State private var selectedFolder: URL?
    @State private var showingFileImporter = false

    var body: some View {
        BrowsablePluginSetupForm(
            title: "fs", name: $name, isProcessing: $isProcessing, canSubmit: selectedFolder != nil,
            submit: addShare, onError: onError
        ) {
            Section("filesystemSettings") {
                Button {
                    showingFileImporter = true
                } label: {
                    HStack {
                        Text("selectFolder")
                        Spacer()
                        Text(selectedFolder?.lastPathComponent ?? String(localized: "none"))
                            .foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
        }
        .fileImporter(
            isPresented: $showingFileImporter, allowedContentTypes: [.folder],
            allowsMultipleSelection: false
        ) { result in
            switch result { case .success(let urls): selectedFolder = urls.first
                case .failure(let error): onError(error, "failedToAddFiles")
            }
        }
    }

    private func addShare() throws {
        guard let selectedFolder else { return }
        onAdd(try FsBrowsablePlugin(url: selectedFolder, name: name))
    }
}
