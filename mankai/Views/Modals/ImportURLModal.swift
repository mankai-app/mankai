//
//  ImportURLModal.swift
//  mankai
//
//  Created by Travis XU on 19/12/2026.
//

import SwiftUI
import UIKit

struct ImportURLModal: View {
    private struct Preview {
        let manga: DetailedManga
        let cover: UIImage?
    }

    let onSave: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var urlText = ""
    @State private var downloadTask: Task<Void, Never>?
    @State private var importedFile: URL?
    @State private var preview: Preview?
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                if let importedFile {
                    if let preview {
                        previewRow(preview, filename: importedFile.lastPathComponent)
                    } else {
                        Text(verbatim: importedFile.lastPathComponent)
                        if downloadTask != nil { ProgressView() }
                    }
                } else {
                    Section {
                        TextField("url", text: $urlText).keyboardType(.URL).textContentType(.URL)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .disabled(downloadTask != nil)

                        if downloadTask != nil {
                            ProgressView("downloadDownloading")
                        } else {
                            Button("download", action: startDownload)
                                .disabled(
                                    urlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    } footer: {
                        let formats = AppDirBrowsablePlugin.shared.supportedExtensions
                            .map { $0.uppercased() }.joined(separator: ", ")
                        Text(
                            String.localizedStringWithFormat(
                                String(localized: "importUrlHintFormat"), formats))
                    }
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
                ToolbarItem(placement: .confirmationAction) {
                    Button("save") {
                        importedFile = nil
                        onSave()
                        dismiss()
                    }
                    .disabled(importedFile == nil || downloadTask != nil)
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
        .onDisappear {
            downloadTask?.cancel()
            if let importedFile {
                self.importedFile = nil
                Task { await discard(importedFile) }
            }
        }
    }

    private func previewRow(_ preview: Preview, filename: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            if let cover = preview.cover {
                Image(uiImage: cover).resizable().scaledToFit().frame(width: 72, height: 96)
                    .accessibilityHidden(true)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: preview.manga.title ?? filename).font(.headline)
                if preview.manga.title != nil {
                    Text(verbatim: filename).font(.subheadline).foregroundStyle(.secondary)
                }
                if !preview.manga.authors.isEmpty {
                    Text(verbatim: preview.manga.authors.joined(separator: ", ")).font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                let chapterCount = preview.manga.chapters.reduce(0) { $0 + $1.chapters.count }
                Text(
                    String.localizedStringWithFormat(
                        String(localized: "chapterCountFormat"), chapterCount)
                )
                .font(.subheadline).foregroundStyle(.secondary)
            }
        }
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
                let plugin = AppDirBrowsablePlugin.shared
                let fileURL = try await plugin.downloadImport(from: url)
                if Task.isCancelled {
                    await discard(fileURL)
                    return
                }
                importedFile = fileURL

                guard let parser = plugin.parser(forExtension: fileURL.pathExtension.lowercased())
                else { throw MankaiErrorCode.browseFilesystemParserNotFound.makeError() }

                let file = FsParserFile(cacheKey: UUID().uuidString, url: fileURL)
                let parsed = try await parser.parse(file: file)
                try Task.checkCancellation()
                let manga = parser.prepareForPresentation(parsed, file: file)
                var cover: UIImage?
                if let path = manga.cover,
                    let data = try? await parser.parseImage(url: path, file: file)
                {
                    cover = UIImage(data: data)
                }
                try Task.checkCancellation()
                preview = Preview(manga: manga, cover: cover)
            } catch { if !Task.isCancelled { errorMessage = error.localizedDescription } }
        }
    }

    private func discard(_ file: URL) async {
        let plugin = AppDirBrowsablePlugin.shared
        let path = PathUtilities.appending(file.lastPathComponent, to: plugin.importsEntity.path)
        do { try await plugin.deleteFile(path: path) } catch {
            Logger.ui.error("Failed to discard URL import", error: error)
            NotificationService.shared.showError(error.localizedDescription)
        }
    }
}
