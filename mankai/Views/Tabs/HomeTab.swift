//
//  HomeTab.swift
//  mankai
//
//  Created by Travis XU on 20/6/2025.
//

import SwiftUI

private enum HomeMangaStatus: CaseIterable, Hashable {
    case onGoing
    case completed
    case updated
    case unread

    var label: Text {
        switch self { case .onGoing: Text("onGoing") case .completed: Text("mangaCompleted")
            case .updated: Text("updated")
            case .unread: Text("unread")
        }
    }
}

private enum HomeDataSource {
    case collections
    case downloads
}

private struct HomeLibraryState {
    var mangas: [String: Manga] = [:]
    var plugins: [String: Plugin] = [:]
    var progressEntries: [String: ProgressModel] = [:]
    var libraryItems: [String: SavedMangaModel] = [:]
    var orders: [String] = []
    var filteredOrders: [String] = []
}

struct MangaDetailsRoute: Hashable {
    let id = UUID()
    let plugin: Plugin
    let manga: Manga

    static func == (lhs: MangaDetailsRoute, rhs: MangaDetailsRoute) -> Bool { lhs.id == rhs.id }

    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

struct HomeTab: View {
    private let pluginService = PluginService.shared
    private let browseService = BrowseService.shared
    @Environment(\.openFilesDestination) private var openFilesDestination
    @ObservedObject private var mangaLanguageService = MangaLanguageService.shared
    @ObservedObject private var syncService = SyncService.shared
    @ObservedObject private var updateService = UpdateService.shared

    @Binding private var mangaDetailsRoute: MangaDetailsRoute?
    @State private var library = HomeLibraryState()

    // Filter & Search
    @State private var searchText: String = ""
    @State private var shownSourceIDs: Set<String> = []
    @State private var shownShareIDs: Set<String> = []
    @State private var selectedStatuses = Set(HomeMangaStatus.allCases)
    @State private var dataSource: HomeDataSource = .collections
    @State private var showingDownloads = false
    @State private var filesDestinationAfterDownloadsDismiss: FilesTab.Destination?

    /// Downloads state
    @State private var isLoadingDownloads = false

    /// Update state
    @State private var isRefreshing = false

    /// First initialization and connectivity check
    @State private var showNoInternetAlert = false
    @State private var readerRoute: ReaderRoute?

    init(mangaDetailsRoute: Binding<MangaDetailsRoute?>) { _mangaDetailsRoute = mangaDetailsRoute }

    private var hasActiveFilters: Bool {
        if dataSource == .downloads { return false }

        return hasStatusFilter || shownSourceIDs != sourceIDs || shownShareIDs != shareIDs
    }

    private var hasStatusFilter: Bool { selectedStatuses != Set(HomeMangaStatus.allCases) }

    private var isDownloadsMode: Bool { dataSource == .downloads }

    private var libraryEmptyState: MangasListView.EmptyState {
        guard library.orders.isEmpty else { return .noResults }
        return isDownloadsMode ? .noDownloadedManga : .noSavedManga
    }

    private var homeNavigationSubtitle: Text {
        if syncService.isSyncing { return Text("syncing") }

        if let progress = updateService.progress {
            guard progress.total > 0 else { return Text("updating") }
            let format = String(localized: "updatingProgressFormat")
            return Text(verbatim: String(format: format, progress.completed, progress.total))
        }

        let format = String(localized: "titleCountFormat")
        return Text(verbatim: String(format: format, library.filteredOrders.count))
    }

    private var allPlugins: [String: Plugin] {
        var pluginsById = Dictionary(
            uniqueKeysWithValues: pluginService.plugins.map { ($0.id, $0) })

        for share in browseService.plugins where pluginsById[share.id] == nil {
            pluginsById[share.id] = share
        }

        return pluginsById
    }

    private var sourceIDs: Set<String> { Set(pluginService.plugins.map(\.id)) }

    private var shareIDs: Set<String> { Set(browseService.plugins.map(\.id)) }

    var body: some View {
        NavigationStack {
            ScrollView {
                MangasListView(
                    mangas: library.mangas, plugins: library.plugins, keys: library.filteredOrders,
                    progressEntries: library.progressEntries, libraryItems: library.libraryItems,
                    showsUnreadTag: true, allowUnsupportedDetailsNavigation: isDownloadsMode,
                    isLoading: isDownloadsMode && library.orders.isEmpty && isLoadingDownloads,
                    emptyState: libraryEmptyState, onRead: { readerRoute = $0 })
            }
            .scrollBounceBehavior(.always, axes: .vertical)
            .refreshable {
                if isDownloadsMode { await reloadDownloads() } else { await performUpdate() }
            }
            .navigationTitle("home").navigationSubtitleIfAvailable(homeNavigationSubtitle)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Picker("source", selection: $dataSource) {
                        Text("collections").tag(HomeDataSource.collections)
                        Text("downloads").tag(HomeDataSource.downloads)
                    }
                    .pickerStyle(.menu)
                }

                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button(action: { showingDownloads = true }) {
                        ToolbarIcon(systemName: "arrow.down", legacySystemName: "arrow.down.circle")
                    }

                    FilterButton(hasActiveFilters: hasActiveFilters, menu: filterMenuContent)
                        .disabled(isDownloadsMode)
                }
            }
            .searchable(
                text: $searchText,
                prompt: isDownloadsMode
                    ? LocalizedStringKey("searchDownloadedManga")
                    : LocalizedStringKey("searchSavedManga")
            )
            .onChange(of: searchText) { filterManga() }
            .onChange(of: dataSource) {
                Task { if isDownloadsMode { await reloadDownloads() } else { updateLibrary() } }
            }
            .onAppear {
                shownSourceIDs = sourceIDs
                shownShareIDs = shareIDs

                if isDownloadsMode { Task { await reloadDownloads() } } else { updateLibrary() }
            }
            .onReceive(pluginService.objectWillChange) {
                shownSourceIDs = sourceIDs
                if !isDownloadsMode { updateLibrary() }
            }
            .onReceive(browseService.objectWillChange) {
                shownShareIDs = shareIDs
                if !isDownloadsMode { updateLibrary() }
            }
            .onReceive(CollectionService.shared.changes) { change in
                if !isDownloadsMode { applyLibraryChange(change) }
            }
            .onReceive(MangaSnapshotService.shared.changes) { change in
                if !isDownloadsMode { applySnapshotChange(change) }
            }
            .onReceive(ProgressService.shared.changes) { change in applyProgressChange(change) }
            .onChange(of: mangaLanguageService.languages) { filterManga() }
            .onReceive(
                NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
            ) { _ in checkInternetAndPrompt() }
            .sheet(
                isPresented: $showingDownloads,
                onDismiss: {
                    if let destination = filesDestinationAfterDownloadsDismiss {
                        filesDestinationAfterDownloadsDismiss = nil
                        openFilesDestination(destination)
                    }
                }
            ) {
                DownloadModal { plugin, manga in
                    showingDownloads = false
                    mangaDetailsRoute = MangaDetailsRoute(plugin: plugin, manga: manga)
                }
                .environment(\.openFilesDestination) { destination in
                    filesDestinationAfterDownloadsDismiss = destination
                    showingDownloads = false
                }
            }
            .navigationDestination(item: $readerRoute) { route in
                ReaderScreen(
                    plugin: route.plugin, manga: route.manga, downloadManga: route.downloadManga,
                    usesDownloadedMetadata: route.usesDownloadedMetadata,
                    chapterGroupIndex: route.chapterGroupIndex, chapter: route.chapter,
                    initialPage: route.initialPage)
            }
            .navigationDestination(item: $mangaDetailsRoute) { route in
                MangaDetailsScreen(plugin: route.plugin, manga: route.manga).id(route.id)
            }
            .alert("noInternetConnection", isPresented: $showNoInternetAlert) {
                Button("switch") { dataSource = .downloads }

                Button("cancel", role: .cancel) {}
            } message: {
                Text("noInternetConnectionMessage")
            }
        }
    }

    @ViewBuilder private var filterMenuContent: some View {
        Section("status") {
            ForEach(HomeMangaStatus.allCases, id: \.self) { status in
                filterToggle(status.label, value: status, selection: $selectedStatuses)
            }
        }

        pluginFilterSection("sources", plugins: pluginService.plugins, selection: $shownSourceIDs)
        pluginFilterSection("shares", plugins: browseService.plugins, selection: $shownShareIDs)

        Section { Button("reset", role: .destructive, action: resetFilters) }
    }

    @ViewBuilder private func pluginFilterSection(
        _ title: LocalizedStringKey, plugins: [Plugin], selection: Binding<Set<String>>
    ) -> some View {
        if !plugins.isEmpty {
            let sortedPlugins = plugins.sorted { first, second in
                let firstName = first.name ?? first.id
                let secondName = second.name ?? second.id
                return firstName.localizedCaseInsensitiveCompare(secondName) == .orderedAscending
            }

            Section(title) {
                ForEach(sortedPlugins, id: \.id) { plugin in
                    filterToggle(
                        Text(verbatim: plugin.name ?? plugin.id), value: plugin.id,
                        selection: selection)
                }
            }
        }
    }

    private func filterToggle<Value: Hashable>(
        _ label: Text, value: Value, selection: Binding<Set<Value>>
    ) -> some View {
        Toggle(
            isOn: Binding(
                get: { selection.wrappedValue.contains(value) },
                set: { isSelected in
                    if isSelected {
                        selection.wrappedValue.insert(value)
                    } else {
                        selection.wrappedValue.remove(value)
                    }
                    filterManga()
                })
        ) { label }
        .menuActionDismissBehavior(.disabled)
    }

    private func updateLibrary() {
        var next = HomeLibraryState()

        let libraryItems: [SavedMangaModel] = CollectionService.shared.getAll()
        let snapshots = MangaSnapshotService.shared.cachedSnapshots(
            ids: libraryItems.map { .init(pluginId: $0.pluginId, mangaId: $0.mangaId) })
        for libraryItem in libraryItems {
            let key = "\(libraryItem.pluginId)+\(libraryItem.mangaId)"

            if let plugin = allPlugins[libraryItem.pluginId] { next.plugins[key] = plugin }

            next.mangas[key] =
                snapshots[.init(pluginId: libraryItem.pluginId, mangaId: libraryItem.mangaId)]

            next.libraryItems[key] = libraryItem
        }

        let ids = next.libraryItems.values.map { (mangaId: $0.mangaId, pluginId: $0.pluginId) }
        for progress in ProgressService.shared.get(ids: ids) {
            let key = "\(progress.pluginId)+\(progress.mangaId)"
            if next.libraryItems[key] != nil { next.progressEntries[key] = progress }
        }

        sortLibrary(&next)
        library = next
    }

    private func applyLibraryChange(_ change: CollectionService.Change) {
        switch change { case .upserted(let changedLibraryItems):
            updateLibraryItems(changedLibraryItems)
            case .deleted(let mangaId, let pluginId):
                removeLibraryItem(mangaId: mangaId, pluginId: pluginId)
        }
    }

    private func updateLibraryItems(_ changedLibraryItems: [SavedMangaModel]) {
        guard !changedLibraryItems.isEmpty else { return }
        var next = library

        let snapshots = MangaSnapshotService.shared.cachedSnapshots(
            ids: changedLibraryItems.map { .init(pluginId: $0.pluginId, mangaId: $0.mangaId) })
        let changedKeys = changedLibraryItems.map { libraryItem in
            let key = "\(libraryItem.pluginId)+\(libraryItem.mangaId)"

            next.libraryItems[key] = libraryItem
            next.plugins[key] = allPlugins[libraryItem.pluginId]
            if next.mangas[key] == nil {
                next.mangas[key] =
                    snapshots[.init(pluginId: libraryItem.pluginId, mangaId: libraryItem.mangaId)]
            }

            return key
        }

        let changedIds = changedLibraryItems.map { (mangaId: $0.mangaId, pluginId: $0.pluginId) }
        let changedProgressEntries = Dictionary(
            uniqueKeysWithValues: ProgressService.shared.get(ids: changedIds)
                .map { ("\($0.pluginId)+\($0.mangaId)", $0) })

        for key in changedKeys { next.progressEntries[key] = changedProgressEntries[key] }

        sortLibrary(&next)
        library = next
    }

    private func removeLibraryItem(mangaId: String, pluginId: String) {
        let key = "\(pluginId)+\(mangaId)"
        var next = library

        next.mangas[key] = nil
        next.plugins[key] = nil
        next.libraryItems[key] = nil
        next.progressEntries[key] = nil
        next.orders.removeAll { $0 == key }
        filterManga(&next)
        library = next
    }

    private func applySnapshotChange(_ change: MangaSnapshotService.Change) {
        var next = library

        switch change { case .upserted(let snapshots):
            for snapshot in snapshots {
                let key = "\(snapshot.pluginId)+\(snapshot.manga.id)"

                if next.libraryItems[key] == nil {
                    next.libraryItems[key] = CollectionService.shared.get(
                        mangaId: snapshot.manga.id, pluginId: snapshot.pluginId)
                }

                guard next.libraryItems[key] != nil else { continue }
                next.mangas[key] = snapshot.manga
                next.plugins[key] = allPlugins[snapshot.pluginId]
            }
            sortLibrary(&next)
            case .deleted(let mangaId, let pluginId):
                let key = "\(pluginId)+\(mangaId)"
                next.mangas[key] = nil
                next.orders.removeAll { $0 == key }
                filterManga(&next)
        }
        library = next
    }

    private func applyProgressChange(_ change: ProgressService.Change) {
        var next = library

        switch change { case .upserted(let changedProgressEntries):
            for progress in changedProgressEntries {
                let key = "\(progress.pluginId)+\(progress.mangaId)"
                guard next.orders.contains(key) || next.libraryItems[key] != nil else { continue }
                next.progressEntries[key] = progress

                if !isDownloadsMode {
                    next.libraryItems[key] = CollectionService.shared.get(
                        mangaId: progress.mangaId, pluginId: progress.pluginId)
                }
            }
            case .deleted(let ids):
                for id in ids { next.progressEntries["\(id.pluginId)+\(id.mangaId)"] = nil }
        }

        if isDownloadsMode { filterManga(&next) } else { sortLibrary(&next) }
        library = next
    }

    private func sortLibrary(_ state: inout HomeLibraryState) {
        let keys = state.mangas.keys

        let sortedKeys = keys.sorted { key1, key2 in
            let libraryDate1 = state.libraryItems[key1]?.datetime
            let progressDate1 = state.progressEntries[key1]?.datetime
            let libraryDate2 = state.libraryItems[key2]?.datetime
            let progressDate2 = state.progressEntries[key2]?.datetime

            let newerDate1 = [libraryDate1, progressDate1].compactMap { $0 }.max()
            let newerDate2 = [libraryDate2, progressDate2].compactMap { $0 }.max()

            switch (newerDate1, newerDate2) { case (let date1?, let date2?):
                if abs(date1.timeIntervalSince(date2)) < 1e-3 { return key1 < key2 }
                return date1 > date2
                case (nil, _): return false
                case (_, nil): return true
            }
        }

        state.orders = sortedKeys
        filterManga(&state)
    }

    private func localizedManga(for key: String, in state: HomeLibraryState) -> Manga? {
        guard let manga = state.mangas[key] else { return nil }
        guard let plugin = state.plugins[key] else { return manga }
        return mangaLanguageService.localized(manga, plugin: plugin)
    }

    private func filterManga(_ state: inout HomeLibraryState) {
        var filtered = state.orders

        // Filter by search text
        if !searchText.isEmpty {
            filtered = filtered.filter { key in
                localizedManga(for: key, in: state)?.title?
                    .localizedCaseInsensitiveContains(searchText) ?? false
            }
        }

        if !isDownloadsMode {
            // Filter by shown sources and shares
            filtered = filtered.filter { key in
                guard let pluginID = state.libraryItems[key]?.pluginId else { return false }
                if pluginService.getPlugin(pluginID) != nil {
                    return shownSourceIDs.contains(pluginID)
                }
                return shownShareIDs.contains(pluginID)
            }

            // Filter by status
            if hasStatusFilter {
                filtered = filtered.filter { key in
                    guard let manga = localizedManga(for: key, in: state),
                        let libraryItem = state.libraryItems[key]
                    else { return false }

                    return (selectedStatuses.contains(.onGoing) && manga.status == .onGoing)
                        || (selectedStatuses.contains(.completed) && manga.status == .completed)
                        || (selectedStatuses.contains(.updated) && libraryItem.updates)
                        || (selectedStatuses.contains(.unread) && state.progressEntries[key] == nil)
                }
            }
        }

        state.filteredOrders = filtered
    }

    private func filterManga() {
        var next = library
        filterManga(&next)
        library = next
    }

    private func resetFilters() {
        shownSourceIDs = sourceIDs
        shownShareIDs = shareIDs
        selectedStatuses = Set(HomeMangaStatus.allCases)
        filterManga()
    }

    private func performUpdate() async {
        guard !isRefreshing else { return }
        isRefreshing = true

        try? await UpdateService.shared.update()

        isRefreshing = false
    }

    private func reloadDownloads() async {
        isLoadingDownloads = true
        defer { isLoadingDownloads = false }

        var next = HomeLibraryState()
        var downloadOrders: [String] = []

        if let downloadedMangas = try? await DownloadPlugin.shared.getDownloadedMangas() {
            for manga in downloadedMangas.compactMap({ $0.toManga() }) {
                if let pluginId = manga.meta {
                    let key = "\(pluginId)+\(manga.id)"

                    next.mangas[key] = manga
                    next.plugins[key] = allPlugins[pluginId] ?? DummyPlugin(pluginId)
                    downloadOrders.append(key)
                }
            }
        }

        next.orders = downloadOrders
        updateDownloadProgress(for: downloadOrders, state: &next)
        filterManga(&next)
        library = next
    }

    private func updateDownloadProgress(for keys: [String], state: inout HomeLibraryState) {
        guard !keys.isEmpty else { return }

        let ids = keys.compactMap { key -> (mangaId: String, pluginId: String)? in
            let parts = key.split(separator: "+", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { return nil }
            return (mangaId: parts[1], pluginId: parts[0])
        }

        let fetchedProgressEntries = ProgressService.shared.get(ids: ids)

        if keys == state.orders { state.progressEntries = [:] }

        for progress in fetchedProgressEntries {
            let key = "\(progress.pluginId)+\(progress.mangaId)"
            state.progressEntries[key] = progress
        }
    }

    private func checkInternetAndPrompt() {
        guard !isDownloadsMode else { return }

        let reachability = Reach()
        let status = reachability.connectionStatus()

        switch status { case .offline, .unknown: showNoInternetAlert = true default: break
        }
    }
}
