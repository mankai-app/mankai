//
//  MangasListView.swift
//  mankai
//
//  Created by Travis XU on 28/6/2025.
//

import SwiftUI

struct MangasListView: View {
    enum EmptyState {
        case noMangaAvailable
        case noResults
        case noSavedManga
        case noDownloadedManga
    }

    private enum Items {
        case source([Manga], Plugin)
        case library(mangas: [String: Manga], plugins: [String: Plugin], keys: [String])

        var isEmpty: Bool {
            switch self { case .source(let mangas, _): return mangas.isEmpty
                case .library(let mangas, let plugins, let keys):
                    return !keys.contains { mangas[$0] != nil && plugins[$0] != nil }
            }
        }
    }

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private let items: Items
    let progressEntries: [String: ProgressModel]?
    let libraryItems: [String: SavedMangaModel]?
    let showsUnreadTag: Bool
    let allowUnsupportedDetailsNavigation: Bool
    let onRead: (ReaderRoute) -> Void
    private let isLoading: Bool
    private let errorMessage: String?
    private let errorTitle: LocalizedStringKey
    private let emptyState: EmptyState?

    init(
        mangas: [Manga], plugin: Plugin, isLoading: Bool = false, errorMessage: String? = nil,
        errorTitle: LocalizedStringKey = "failedToLoadList", emptyState: EmptyState? = nil,
        onRead: @escaping (ReaderRoute) -> Void
    ) {
        items = .source(mangas, plugin)
        self.onRead = onRead
        self.isLoading = isLoading
        self.errorMessage = errorMessage
        self.errorTitle = errorTitle
        self.emptyState = emptyState
        progressEntries = nil
        libraryItems = nil
        showsUnreadTag = false
        allowUnsupportedDetailsNavigation = false
    }

    init(
        mangas: [String: Manga], plugins: [String: Plugin], keys: [String],
        progressEntries: [String: ProgressModel]? = nil,
        libraryItems: [String: SavedMangaModel]? = nil, showsUnreadTag: Bool = false,
        allowUnsupportedDetailsNavigation: Bool = false, isLoading: Bool = false,
        emptyState: EmptyState? = nil, onRead: @escaping (ReaderRoute) -> Void
    ) {
        items = .library(mangas: mangas, plugins: plugins, keys: keys)
        self.progressEntries = progressEntries
        self.libraryItems = libraryItems
        self.showsUnreadTag = showsUnreadTag
        self.allowUnsupportedDetailsNavigation = allowUnsupportedDetailsNavigation
        self.onRead = onRead
        self.isLoading = isLoading
        self.emptyState = emptyState
        errorMessage = nil
        errorTitle = "failedToLoadList"
    }

    var body: some View {
        if !items.isEmpty {
            VStack {
                mangaGrid
                if isLoading || errorMessage != nil { statusView }
            }
            .padding()
        } else if isLoading || errorMessage != nil || emptyState != nil {
            statusView.frame(maxWidth: .infinity).containerRelativeFrame(.vertical)
        }
    }

    @ViewBuilder private var statusView: some View {
        if let errorMessage {
            ContentUnavailableView(
                errorTitle, systemImage: "exclamationmark.triangle", description: Text(errorMessage)
            )
        } else if isLoading {
            ProgressView().padding()
        } else if let emptyState {
            switch emptyState { case .noMangaAvailable:
                ContentUnavailableView("noMangasAvailable", systemImage: "tray")
                case .noResults:
                    ContentUnavailableView(
                        "noResultsFound", systemImage: "magnifyingglass",
                        description: Text("noResultsFoundDescription"))
                case .noSavedManga:
                    ContentUnavailableView(
                        "noSavedManga", systemImage: "bookmark.slash",
                        description: Text("noSavedMangaDescription"))
                case .noDownloadedManga:
                    ContentUnavailableView {
                        Label("noDownloadedManga", image: "custom.arrow.down.slash")
                    } description: {
                        Text("noDownloadedMangaDescription")
                    }
            }
        }
    }

    private var mangaGrid: some View {
        LazyVGrid(
            columns: [
                GridItem(
                    .adaptive(minimum: horizontalSizeClass == .regular ? 140 : 110), spacing: 12,
                    alignment: .top)
            ], spacing: 12
        ) {
            switch items { case .source(let mangas, let plugin):
                ForEach(mangas, id: \.id) { manga in
                    MangaItemView(manga: manga, plugin: plugin, onRead: onRead)
                }
                case .library(let mangas, let plugins, let keys):
                    ForEach(keys, id: \.self) { key in
                        if let manga = mangas[key], let plugin = plugins[key] {
                            MangaItemView(
                                manga: manga, plugin: plugin, progress: progressEntries?[key],
                                libraryItem: libraryItems?[key], showsUnreadTag: showsUnreadTag,
                                allowUnsupportedDetailsNavigation:
                                    allowUnsupportedDetailsNavigation, onRead: onRead)
                        }
                    }
            }
        }
    }
}
