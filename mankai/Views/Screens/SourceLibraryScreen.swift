//
//  SourceLibraryScreen.swift
//  mankai
//
//  Created by Travis XU on 27/6/2025.
//

import SwiftUI

struct SourceLibraryScreen: View {
    let plugin: Plugin

    @State private var filterValues: [FilterValue]
    @State private var isFilterModalPresented = false

    @State private var isLoading: Bool = false
    @State private var listLoadID = UUID()
    @State private var mangasList: [[FilterValue]: [UInt: [Manga]]] = [:]
    @State private var errorMessage: String?

    @State private var searchQuery: String = ""
    @State private var searchSuggestions: [String] = []
    @State private var searchTask: Task<Void, Never>?
    @State private var navigateToSearch: Bool = false
    @State private var readerRoute: ReaderRoute?
    @State private var isUpdateMangaModalPresented = false

    private var filters: [Filter] { plugin.listFilters }

    private var hasActiveFilters: Bool { filters.hasActiveFilters(filterValues) }

    init(plugin: Plugin) {
        self.plugin = plugin
        _filterValues = State(initialValue: plugin.listFilters.defaultValues)
    }

    private var allMangas: [Manga] {
        guard let mangas = mangasList[filterValues] else { return [] }

        let sortedKeys = mangas.keys.sorted()
        return sortedKeys.flatMap { mangas[$0] ?? [] }
    }

    private var hasLoadedCurrentFilter: Bool { mangasList[filterValues] != nil }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack {
                    MangasListView(
                        mangas: allMangas, plugin: plugin, isLoading: isLoading,
                        errorMessage: errorMessage,
                        emptyState: hasLoadedCurrentFilter ? .noMangaAvailable : nil,
                        onRead: { readerRoute = $0 }
                    )
                    .id("mangasList")

                    Color.clear.frame(height: 1).onAppear { loadList() }
                }
            }
            .onChange(of: filterValues, initial: false) { _, _ in
                proxy.scrollTo("mangasList", anchor: .top)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $readerRoute) { route in
            ReaderScreen(
                plugin: route.plugin, manga: route.manga, downloadManga: route.downloadManga,
                usesDownloadedMetadata: route.usesDownloadedMetadata,
                chapterGroupIndex: route.chapterGroupIndex, chapter: route.chapter,
                initialPage: route.initialPage)
        }
        .capabilitySearchable(
            enabled: plugin.supports(.search), text: $searchQuery, prompt: "searchManga"
        ) {
            ForEach(searchSuggestions, id: \.self) { suggestion in
                Label(suggestion, systemImage: "magnifyingglass").foregroundColor(.secondary)
                    .searchCompletion(suggestion)
            }
        }
        .onSubmit(of: .search) { performSearch() }
        .onChange(of: searchQuery, initial: false) { _, newQuery in
            getSearchSuggestions(for: newQuery)
        }
        .onDisappear { searchTask?.cancel() }
        .navigationDestination(isPresented: $navigateToSearch) {
            SourceSearchScreen(plugin: plugin, query: searchQuery)
        }
        .sheet(isPresented: $isUpdateMangaModalPresented) {
            if let editablePlugin = plugin as? any Editable {
                UpdateMangaModal(plugin: editablePlugin)
            }
        }
        .sheet(isPresented: $isFilterModalPresented) {
            SourceFilterModal(filters: filters, values: filterValues) { applyFilters($0) }
        }
        .toolbar {
            if plugin is any Editable {
                ToolbarItem(placement: .primaryAction) {
                    Button(action: { isUpdateMangaModalPresented = true }) {
                        ToolbarIcon(systemName: "plus", legacySystemName: "plus.circle")
                    }
                }
            }

            if !filters.isEmpty || hasActiveFilters {
                ToolbarItem(placement: .topBarTrailing) {
                    FilterButton(hasActiveFilters: hasActiveFilters) {
                        isFilterModalPresented = true
                    }
                }
            }
        }
        .navigationTitleWithSubtitle(
            title: Text(plugin.name ?? plugin.id), subtitle: Text("library")
        )
        .onAppear { loadList() }.onReceive(plugin.objectWillChange) { reloadList() }
    }

    private func reloadList() {
        listLoadID = UUID()
        mangasList = [:]
        isLoading = false
        errorMessage = nil
        filterValues = filters.normalized(filterValues)
        loadList()
    }

    private func loadList() {
        if isLoading || !plugin.supports(.list) { return }

        let key = filterValues

        let maxPage = mangasList[key]?.keys.max() ?? 0

        // reach the end of the list
        if mangasList[key]?[maxPage]?.count == 0 { return }

        let page = maxPage + 1

        let loadID = listLoadID

        errorMessage = nil
        isLoading = true
        Task {
            do {
                let result = try await plugin.getList(page: page, filters: key)
                guard loadID == listLoadID else { return }

                if mangasList[key] == nil { mangasList[key] = [:] }

                mangasList[key]![page] = result

                isLoading = false
            } catch {
                guard loadID == listLoadID else { return }
                isLoading = false
                errorMessage = error.localizedDescription
            }
        }
    }

    private func applyFilters(_ values: [FilterValue]) {
        let normalized = filters.normalized(values)

        if filterValues != normalized {
            listLoadID = UUID()
            isLoading = false
            errorMessage = nil
            filterValues = normalized
        }

        loadList()
    }

    private func getSearchSuggestions(for query: String) {
        searchTask?.cancel()

        guard plugin.supports(.search), plugin.supports(.suggestions), !query.isEmpty else {
            searchSuggestions = []
            return
        }

        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(300))

            guard !Task.isCancelled else { return }

            do {
                let suggestions = try await plugin.getSuggestions(query)
                guard !Task.isCancelled else { return }
                searchSuggestions = suggestions
            } catch { searchSuggestions = [] }
        }
    }

    private func performSearch() {
        guard plugin.supports(.search), !searchQuery.isEmpty else { return }
        navigateToSearch = true
    }
}
