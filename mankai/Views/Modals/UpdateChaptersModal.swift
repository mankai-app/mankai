//
//  UpdateChaptersModal.swift
//  mankai
//
//  Created by Travis XU on 3/7/2025.
//

import SwiftUI
import UniformTypeIdentifiers

struct ChapterEditorRoute: Identifiable, Hashable {
    let id = UUID()
    let plugin: any Editable
    let manga: DetailedManga
    let chapterGroupId: String
    let chapterGroupTitle: String

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }

    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

struct UpdateChaptersModal: View {
    let route: ChapterEditorRoute
    var isRootOfSheet = false

    @State private var chapters: [Chapter] = []
    @State private var showingAddAlert = false
    @State private var showingFileImporter = false
    @State private var isImporting = false
    @State private var newChapterName = ""
    @State private var showingErrorAlert = false
    @State private var errorMessage = ""
    @State private var showingDeleteConfirmation = false
    @State private var chapterIdsToDelete: [String] = []

    @Environment(\.dismiss) private var dismiss

    private func fetchChapters() async {
        do { chapters = try await route.plugin.getChapters(groupId: route.chapterGroupId) } catch {
            errorMessage = error.localizedDescription
            showingErrorAlert = true
        }
    }

    private func moveChapter(from source: IndexSet, to destination: Int) {
        chapters.move(fromOffsets: source, toOffset: destination)

        let currentChapters = chapters
        Task {
            do {
                let ids = currentChapters.map { $0.id }
                try await route.plugin.arrangeChapterOrder(ids: ids)

                await fetchChapters()
            } catch {
                errorMessage = error.localizedDescription
                showingErrorAlert = true
            }
        }
    }

    private func saveChapter(id: String?, title: String) {
        Task {
            do {
                _ = try await route.plugin.upsertChapter(
                    EditableChapter(id: id, title: title, chapterGroupId: route.chapterGroupId))

                await fetchChapters()
            } catch {
                errorMessage = error.localizedDescription
                showingErrorAlert = true
            }
        }
    }

    private func importChapters(_ result: Result<URL, Error>) {
        guard !isImporting else { return }
        isImporting = true

        Task {
            defer { isImporting = false }
            do {
                try await importChapters(from: result.get())
                await fetchChapters()
            } catch {
                await fetchChapters()
                errorMessage = error.localizedDescription
                showingErrorAlert = true
            }
        }
    }

    private func importChapters(from url: URL) async throws {
        let needsScopeAccess = url.startAccessingSecurityScopedResource()
        defer { if needsScopeAccess { url.stopAccessingSecurityScopedResource() } }

        let ext = url.pathExtension.lowercased()
        guard let parser = AppDirBrowsablePlugin.shared.parser(forExtension: ext) else {
            throw MankaiErrorCode.browseFilesystemParserNotFound.makeError()
        }

        let file = FsParserFile(cacheKey: UUID().uuidString, url: url)
        let manga = try await parser.parse(file: file)
        let sourceChapters = manga.chapters.flatMap(\.chapters)
        guard !sourceChapters.isEmpty else {
            throw MankaiErrorCode.browseFilesystemInvalidMangaMeta.makeError()
        }

        let filename = url.deletingPathExtension().lastPathComponent
        var importedIds: [String] = []
        do {
            for chapter in sourceChapters {
                let images = try await parser.readChapterImages(
                    manga: manga, chapter: chapter, file: file)

                let editableChapter = EditableChapter(
                    title: chapter.title.trimmed ?? filename, chapterGroupId: route.chapterGroupId)
                let id = try await route.plugin.upsertChapter(editableChapter)
                importedIds.append(id)
                try await route.plugin.addImages(chapterId: id, images: images)
            }
        } catch {
            for id in importedIds.reversed() {
                do { try await route.plugin.deleteChapter(id: id) } catch {
                    Logger.ui.error("Failed to remove chapter from unfinished import", error: error)
                }
            }
            throw error
        }
    }

    @ViewBuilder private var chapterList: some View {
        List {
            Section {
                Button("createChapter") { showingAddAlert = true }.padding(.horizontal, 20)

                Button {
                    showingFileImporter = true
                } label: {
                    HStack {
                        Text("importChaptersFromFile")
                        if isImporting { ProgressView() }
                    }
                    .padding(.horizontal, 20)
                }

                ForEach(chapters, id: \.id) { chapter in
                    NavigationLink(destination: {
                        UpdateChapterModal(
                            plugin: route.plugin, manga: route.manga, chapter: chapter,
                            onRename: { id, title in saveChapter(id: id, title: title) })
                    }) {
                        Text((chapter.title ?? chapter.id).localizedChapterLabel)
                            .foregroundColor(.primary)
                    }
                    .padding(.horizontal, 20)
                }
                .onMove(perform: moveChapter)
                .onDelete { offsets in
                    chapterIdsToDelete = offsets.map { chapters[$0].id }
                    showingDeleteConfirmation = true
                }
            } header: {
                Text("editChaptersInstructions").font(.caption).textCase(.none)
                    .multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.bottom)
            }
            .listRowInsets(EdgeInsets())
        }
        .disabled(isImporting).navigationBarTitleDisplayMode(.inline)
    }

    var body: some View {
        NavigationView {
            if isRootOfSheet {
                chapterList.navigationTitleWithSubtitle(
                    title: Text("editChapters"),
                    subtitle: Text(
                        LocalizedStringKey(route.chapterGroupTitle.localizedChapterLabel))
                )
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("close") { dismiss() } }
                }
            } else {
                chapterList
            }
        }
        .fileImporter(
            isPresented: $showingFileImporter,
            allowedContentTypes: AppDirBrowsablePlugin.shared.supportedExtensions.compactMap {
                ext in ext == "epub" ? .epub : UTType(filenameExtension: ext)
            }
        ) { result in importChapters(result) }
        .alert("createChapter", isPresented: $showingAddAlert) {
            TextField("chapterTitle", text: $newChapterName)
            Button("create") {
                let trimmedName = newChapterName.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmedName.isEmpty { saveChapter(id: nil, title: trimmedName) }
                newChapterName = ""
            }
            Button("cancel", role: .cancel) { newChapterName = "" }
        } message: {
            Text("enterChapterTitle")
        }
        .alert("failedToEditChapters", isPresented: $showingErrorAlert) {
            Button("ok") {}
        } message: {
            Text(errorMessage)
        }
        .confirmationDialog(
            "delete", isPresented: $showingDeleteConfirmation, titleVisibility: .visible
        ) {
            Button("delete", role: .destructive) {
                let idsToDelete = chapterIdsToDelete
                chapterIdsToDelete = []
                chapters.removeAll { idsToDelete.contains($0.id) }
                Task {
                    do {
                        for id in idsToDelete { try await route.plugin.deleteChapter(id: id) }
                        await fetchChapters()
                    } catch {
                        errorMessage = error.localizedDescription
                        showingErrorAlert = true
                    }
                }
            }
            Button("cancel", role: .cancel) { chapterIdsToDelete = [] }
        } message: {
            Text("deleteChaptersConfirmation")
        }
        .navigationBarTitleDisplayMode(.inline)
        .navigationTitleWithSubtitle(
            title: Text("editChapters"),
            subtitle: Text(LocalizedStringKey(route.chapterGroupTitle.localizedChapterLabel))
        )
        .task { await fetchChapters() }
    }
}
