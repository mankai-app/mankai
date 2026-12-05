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
    }

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    let mangas: [Manga]?
    let plugin: Plugin?
    let mangasDict: [String: Manga]?
    let pluginsDict: [String: Plugin]?
    let keys: [String]?
    let progressEntries: [String: ProgressModel]?
    let libraryItems: [String: LibraryModel]?
    let showsUnreadTag: Bool
    let allowUnsupportedDetailsNavigation: Bool
    let onRead: (ReaderRoute) -> Void
    private let isLoading: Bool
    private let errorMessage: String?
    private let errorTitle: LocalizedStringKey
    private let emptyState: EmptyState?

    /// Simple initializer for single plugin case
    init(
        mangas: [Manga], plugin: Plugin, isLoading: Bool = false, errorMessage: String? = nil,
        errorTitle: LocalizedStringKey = "failedToLoadList", emptyState: EmptyState? = nil,
        onRead: @escaping (ReaderRoute) -> Void
    ) {
        self.mangas = mangas
        self.plugin = plugin
        self.onRead = onRead
        self.isLoading = isLoading
        self.errorMessage = errorMessage
        self.errorTitle = errorTitle
        self.emptyState = emptyState
        mangasDict = nil
        pluginsDict = nil
        keys = nil
        progressEntries = nil
        libraryItems = nil
        showsUnreadTag = false
        allowUnsupportedDetailsNavigation = false
    }

    /// Complex initializer for multiple plugins with progress and library states
    init(
        mangas: [String: Manga], plugins: [String: Plugin], keys: [String],
        progressEntries: [String: ProgressModel]? = nil,
        libraryItems: [String: LibraryModel]? = nil, showsUnreadTag: Bool = false,
        allowUnsupportedDetailsNavigation: Bool = false, isLoading: Bool = false,
        emptyState: EmptyState? = nil, onRead: @escaping (ReaderRoute) -> Void
    ) {
        self.mangas = nil
        plugin = nil
        mangasDict = mangas
        pluginsDict = plugins
        self.keys = keys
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

    private var hasMangas: Bool {
        if let mangas { return !mangas.isEmpty }
        guard let keys, let mangasDict, let pluginsDict else { return false }
        return keys.contains { mangasDict[$0] != nil && pluginsDict[$0] != nil }
    }

    var body: some View {
        if hasMangas {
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
            if let mangas = mangas, let plugin = plugin {
                // Simple case: array of mangas with single plugin
                ForEach(mangas, id: \.id) { manga in
                    MangaItemView(manga: manga, plugin: plugin, onRead: onRead)
                }
            } else if let mangasDict = mangasDict, let pluginsDict = pluginsDict, let keys = keys {
                // Complex case: dictionaries with keys
                ForEach(keys, id: \.self) { key in
                    if let manga = mangasDict[key], let plugin = pluginsDict[key] {
                        MangaItemView(
                            manga: manga, plugin: plugin, progress: progressEntries?[key],
                            libraryItem: libraryItems?[key], showsUnreadTag: showsUnreadTag,
                            allowUnsupportedDetailsNavigation: allowUnsupportedDetailsNavigation,
                            onRead: onRead)
                    }
                }
            }
        }
    }
}
