//
//  ImportURLModal.swift
//  mankai
//
//  Created by Travis XU on 19/12/2026.
//

import SwiftUI

struct ImportURLModal: View {
    let onImported: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var urlText = ""
    @State private var downloadTask: Task<Void, Never>?
    @State private var errorMessage: String?

    var body: some View {
        let isDownloading = downloadTask != nil
        let downloadTitle: LocalizedStringKey = isDownloading ? "downloadDownloading" : "download"

        NavigationStack {
            Form {
                Section {
                    TextField("url", text: $urlText).keyboardType(.URL).textContentType(.URL)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .disabled(isDownloading)
                        .accessibilityIdentifier(AccessibilityID.ImportURL.urlField)

                    Button(downloadTitle, action: startDownload)
                        .disabled(
                            isDownloading
                                || urlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        )
                        .accessibilityIdentifier(AccessibilityID.ImportURL.downloadButton)
                } footer: {
                    let formats = AppDirBrowsablePlugin.shared.supportedExtensions
                        .map { $0.uppercased() }.joined(separator: ", ")
                    Text(
                        String.localizedStringWithFormat(
                            String(localized: "importUrlHintFormat"), formats))
                }
            }
            .navigationTitle("downloadFromLink").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("cancel", role: .cancel) {
                        downloadTask?.cancel()
                        dismiss()
                    }
                }
            }
        }
        .alert(
            "error",
            isPresented: Binding(
                get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }),
            presenting: errorMessage
        ) { _ in
            Button("ok", role: .cancel) {}
        } message: { message in
            Text(verbatim: message)
        }
        .onDisappear { downloadTask?.cancel() }
    }

    private func startDownload() {
        guard downloadTask == nil else { return }
        guard let url = URL(string: urlText.trimmingCharacters(in: .whitespacesAndNewlines)),
            let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
            let host = url.host, !host.isEmpty
        else {
            errorMessage = String(localized: "invalidUrl")
            return
        }
        errorMessage = nil

        downloadTask = Task { @MainActor in
            defer { downloadTask = nil }
            do {
                try await AppDirBrowsablePlugin.shared.downloadImport(from: url)
                try Task.checkCancellation()
                onImported()
                dismiss()
            } catch { if !Task.isCancelled { errorMessage = error.localizedDescription } }
        }
    }
}
