//
//  MangaItemView.swift
//  mankai
//
//  Created by Travis XU on 28/6/2025.
//

import SwiftUI

struct MangaItemView: View {
    private let sourceManga: Manga
    let plugin: Plugin
    var progress: ProgressModel? = nil
    var libraryItem: SavedMangaModel? = nil
    var showsUnreadTag: Bool = false
    var allowUnsupportedDetailsNavigation: Bool = false
    var onRead: (ReaderRoute) -> Void

    @ObservedObject private var mangaLanguageService = MangaLanguageService.shared

    init(
        manga: Manga, plugin: Plugin, progress: ProgressModel? = nil,
        libraryItem: SavedMangaModel? = nil, showsUnreadTag: Bool = false,
        allowUnsupportedDetailsNavigation: Bool = false, onRead: @escaping (ReaderRoute) -> Void
    ) {
        sourceManga = manga
        self.plugin = plugin
        self.progress = progress
        self.libraryItem = libraryItem
        self.showsUnreadTag = showsUnreadTag
        self.allowUnsupportedDetailsNavigation = allowUnsupportedDetailsNavigation
        self.onRead = onRead
    }

    private var preferredLanguage: String? {
        mangaLanguageService.preferredLanguage(mangaId: sourceManga.id, pluginId: plugin.id)
    }

    private var manga: Manga { mangaLanguageService.localized(sourceManga, plugin: plugin) }

    private var latestChapter: Chapter? {
        guard let libraryItem else { return manga.latestChapter }
        if let chapter = manga.latestChapter, chapter.id == libraryItem.latestChapter?.id {
            return chapter
        }
        return (libraryItem.latestChapter ?? manga.latestChapter)?.localized(for: preferredLanguage)
    }

    private var authorsText: String? {
        let authors = (manga.authors ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return authors.isEmpty ? nil : authors.joined(separator: ", ")
    }

    private var isUnread: Bool { showsUnreadTag && progress == nil }

    private var coverTag: (text: String, color: Color)? {
        if libraryItem?.updates == true { return (String(localized: "new"), .green) }
        if isUnread { return (String(localized: "unread"), .orange) }
        if manga.status == .completed { return (String(localized: "mangaCompleted"), .red) }
        return nil
    }

    var body: some View {
        if plugin.supports(.mangaDetails) || allowUnsupportedDetailsNavigation {
            NavigationLink(destination: MangaDetailsScreen(plugin: plugin, manga: sourceManga)) {
                itemContent
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier(
                AccessibilityID.Manga.item(pluginId: plugin.id, mangaId: sourceManga.id))
        } else {
            itemContent
        }
    }

    private var itemContent: some View {
        VStack(spacing: 8) {
            MangaCoverView(
                coverUrl: manga.cover, plugin: plugin, tag: coverTag?.text,
                tagColor: coverTag?.color
            )
            .overlay(alignment: .bottom) {
                if let progress {
                    progressOverlay(
                        chapterTitle: progress.chapterTitle?.localizedChapterLabel
                            ?? String(
                                format: String(localized: "chapterFormat"), progress.chapterId),
                        percentage: progress.percentage)
                } else if isUnread {
                    progressOverlay(chapterTitle: String(localized: "unread"), percentage: 0)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: MangaCoverView.defaultCornerRadius))
            .aspectRatio(3 / 4, contentMode: .fit)
            .modifier(MangaItemContextMenu(manga: sourceManga, plugin: plugin, onRead: onRead))

            VStack(alignment: .leading) {
                // Title
                if let title = manga.title { Text(title).font(.caption).lineLimit(1) }

                if progress != nil || isUnread {
                    if let latestChapter {
                        latestChapterView(latestChapter)
                    } else if let authorsText {
                        authorsView(authorsText)
                    }
                } else {
                    if let authorsText {
                        authorsView(authorsText)
                    } else if let latestChapter {
                        latestChapterView(latestChapter)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity)
    }

    private func authorsView(_ text: String) -> some View {
        Text(text).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
    }

    private func latestChapterView(_ latestChapter: Chapter) -> some View {
        HStack(spacing: 4) {
            Text("latest").fontWeight(.semibold).fixedSize(horizontal: true, vertical: false)

            if let title = latestChapter.title {
                Text(title)
            } else {
                Text(String(format: String(localized: "chapterFormat"), latestChapter.id))
            }
        }
        .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
    }

    private func progressOverlay(chapterTitle: String, percentage: Double) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text(chapterTitle)

                Spacer(minLength: 4)

                Text(percentage, format: .percent.precision(.fractionLength(0))).monospacedDigit()
                    .fixedSize(horizontal: true, vertical: false)
            }
            .font(.caption2).fontWeight(.medium).foregroundStyle(.white).lineLimit(1)

            ProgressView(value: percentage).progressViewStyle(.linear)
        }
        .padding(.horizontal, 8).padding(.bottom, 8).padding(.top, 15)
        .background(
            LinearGradient(
                colors: [.clear, .black.opacity(0.8)], startPoint: .top, endPoint: .bottom)
        )
        .environment(\.colorScheme, .dark)
    }
}
