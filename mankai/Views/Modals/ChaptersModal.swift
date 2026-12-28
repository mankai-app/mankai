//
//  ChaptersModal.swift
//  mankai
//
//  Created by Travis XU on 30/6/2025.
//

import SwiftUI

struct ChaptersModal: View {
    let plugin: Plugin
    let manga: DetailedManga
    let chapterGroupIndex: Int
    let progress: ProgressModel?
    let downloadChapters: Set<String>?
    let canReadRemotely: Bool
    let allowEditing: Bool
    let onNavigateToChapter: (Chapter, Int?, Int?) -> Void

    private let chapterGroup: ChapterGroup?

    init(
        plugin: Plugin, manga: DetailedManga, chapterGroupIndex: Int,
        progress: ProgressModel? = nil, downloadChapters: Set<String>? = nil,
        canReadRemotely: Bool = true, allowEditing: Bool = true,
        onNavigateToChapter: @escaping (Chapter, Int?, Int?) -> Void
    ) {
        self.plugin = plugin
        self.manga = manga
        self.chapterGroupIndex = chapterGroupIndex
        self.progress = progress
        self.downloadChapters = downloadChapters
        self.canReadRemotely = canReadRemotely
        self.allowEditing = allowEditing
        self.onNavigateToChapter = onNavigateToChapter

        chapterGroup =
            manga.chapters.indices.contains(chapterGroupIndex)
            ? manga.chapters[chapterGroupIndex] : nil
    }

    @Environment(\.dismiss) var dismiss
    @State private var isReversed = true
    @State private var chapterEditorRoute: ChapterEditorRoute?

    var body: some View {
        let chapters = chapterGroup?.chapters ?? []
        NavigationStack {
            ScrollViewReader { proxy in
                List {
                    Section {
                        if chapters.isEmpty {
                            Text("noChaptersAvailable").foregroundStyle(.secondary)
                        } else {
                            ForEach(isReversed ? chapters.reversed() : chapters, id: \.id) {
                                chapter in
                                let isDownloaded = downloadChapters?.contains(chapter.id) == true
                                let isAvailable =
                                    isDownloaded || (chapter.locked != true && canReadRemotely)
                                Button(action: {
                                    onNavigateToChapter(chapter, nil, chapterGroupIndex)
                                }) {
                                    HStack {
                                        Text(chapter.title ?? chapter.id).foregroundColor(.primary)

                                        if isDownloaded {
                                            Image(systemName: "network.slash")
                                                .foregroundColor(.secondary)
                                        }

                                        if let progress = progress, progress.chapterId == chapter.id
                                        {
                                            Image(systemName: "clock.arrow.circlepath")
                                                .foregroundColor(.accentColor)
                                        }

                                        Spacer()
                                        Image(
                                            systemName: isAvailable ? "chevron.right" : "lock.fill"
                                        )
                                        .foregroundColor(.secondary)
                                    }
                                }
                                .disabled(!isAvailable)
                                .accessibilityIdentifier(AccessibilityID.Chapters.row(chapter.id))
                            }
                        }
                    } header: {
                        Spacer(minLength: 0)
                    }
                }
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        HStack {
                            Button(action: { isReversed.toggle() }) {
                                Image(systemName: isReversed ? "arrow.up" : "arrow.down")
                            }

                            if allowEditing, manga.editable ?? true,
                                let editablePlugin = plugin as? any Editable, let chapterGroup,
                                let chapterGroupId = chapterGroup.id
                            {
                                Button {
                                    chapterEditorRoute = ChapterEditorRoute(
                                        plugin: editablePlugin, manga: manga,
                                        chapterGroupId: chapterGroupId,
                                        chapterGroupTitle: chapterGroup.title)
                                } label: {
                                    Image(systemName: "pencil")
                                }
                            }
                        }
                    }

                    ToolbarItem(placement: .confirmationAction) {
                        Button("close") { dismiss() }
                            .accessibilityIdentifier(AccessibilityID.Chapters.closeButton)
                    }
                }
                .navigationTitleWithSubtitle(
                    title: Text(LocalizedStringKey(chapterGroup?.title ?? "")),
                    subtitle: Text(
                        String.localizedStringWithFormat(
                            String(localized: "chapterCountFormat"), chapters.count))
                )
                .navigationDestination(item: $chapterEditorRoute) { route in
                    UpdateChaptersModal(route: route)
                }
                .onAppear {
                    if let progress = progress {
                        proxy.scrollTo(progress.chapterId, anchor: .center)
                    }
                }
            }
        }
        .presentationDetents([.medium, .large]).presentationDragIndicator(.hidden)
    }
}
