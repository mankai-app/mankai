//
//  UpdateChaptersModal.swift
//  mankai
//
//  Created by Travis XU on 3/7/2025.
//

import SwiftUI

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
                try await route.plugin.upsertChapter(
                    EditableChapter(id: id, title: title, chapterGroupId: route.chapterGroupId))

                await fetchChapters()
            } catch {
                errorMessage = error.localizedDescription
                showingErrorAlert = true
            }
        }
    }

    @ViewBuilder private var chapterList: some View {
        List {
            Section {
                Button("add") { showingAddAlert = true }.padding(.horizontal, 20)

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
        .navigationBarTitleDisplayMode(.inline)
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
        .alert("addChapter", isPresented: $showingAddAlert) {
            TextField("chapterTitle", text: $newChapterName)
            Button("add") {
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
