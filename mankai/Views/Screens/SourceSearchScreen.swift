//
//  SourceSearchScreen.swift
//  mankai
//
//  Created by Travis XU on 27/6/2025.
//

import SwiftUI

struct SourceSearchScreen: View {
    let plugin: Plugin
    let query: String
    let pluginService = PluginService.shared

    @State private var filterValues: [FilterValue]
    @State private var isFilterModalPresented = false

    @State var isLoading: Bool = false
    @State var mangas: [UInt: [Manga]] = [:]
    @State private var errorMessage: String?
    @State private var searchTask: Task<Void, Never>?
    @State private var readerRoute: ReaderRoute?

    private var filters: [Filter] { plugin.searchFilters }

    private var hasActiveFilters: Bool { filters.hasActiveFilters(filterValues) }

    private var allMangas: [Manga] {
        let sortedKeys = mangas.keys.sorted()
        return sortedKeys.flatMap { mangas[$0] ?? [] }
    }

    init(plugin: Plugin, query: String) {
        self.plugin = plugin
        self.query = query
        _filterValues = State(initialValue: plugin.searchFilters.defaultValues)
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack {
                    MangasListView(
                        mangas: allMangas, plugin: plugin, isLoading: isLoading,
                        errorMessage: errorMessage, errorTitle: "failedToSearchManga",
                        emptyState: mangas.isEmpty ? nil : .noResults, onRead: { readerRoute = $0 }
                    )
                    .id("mangasList")

                    Color.clear.frame(height: 1).onAppear { search() }
                }
            }
            .onChange(of: filterValues, initial: false) { _, _ in
                proxy.scrollTo("mangasList", anchor: .top)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .navigationTitleWithSubtitle(title: Text(plugin.name ?? plugin.id), subtitle: Text(query))
        .navigationDestination(item: $readerRoute) { route in
            ReaderScreen(
                plugin: route.plugin, manga: route.manga, downloadManga: route.downloadManga,
                usesDownloadedMetadata: route.usesDownloadedMetadata,
                chapterGroupIndex: route.chapterGroupIndex, chapter: route.chapter,
                initialPage: route.initialPage)
        }
        .sheet(isPresented: $isFilterModalPresented) {
            SourceFilterModal(filters: filters, values: filterValues) { applyFilters($0) }
        }
        .toolbar {
            if !filters.isEmpty || hasActiveFilters {
                ToolbarItem(placement: .topBarTrailing) {
                    FilterButton(hasActiveFilters: hasActiveFilters) {
                        isFilterModalPresented = true
                    }
                }
            }
        }
        .onAppear { search() }.onReceive(pluginService.objectWillChange) { search() }
        .onDisappear {
            searchTask?.cancel()
            isLoading = false
        }
    }

    private func applyFilters(_ values: [FilterValue]) {
        let normalized = filters.normalized(values)
        guard filterValues != normalized else { return }

        searchTask?.cancel()
        filterValues = normalized
        mangas = [:]
        isLoading = false
        errorMessage = nil
        search()
    }

    private func search() {
        let normalized = filters.normalized(filterValues)
        if filterValues != normalized {
            applyFilters(normalized)
            return
        }

        if isLoading || !plugin.supports(.search) { return }

        let maxPage = mangas.keys.max() ?? 0

        // reach the end of the list
        if mangas[maxPage]?.count == 0 { return }

        let page = maxPage + 1
        let requestFilters = filterValues

        errorMessage = nil
        isLoading = true
        searchTask = Task {
            defer { if !Task.isCancelled { isLoading = false } }
            do {
                let result = try await plugin.search(query, page: page, filters: requestFilters)

                guard !Task.isCancelled, requestFilters == filterValues, plugin.supports(.search)
                else { return }

                mangas[page] = result
            } catch is CancellationError {
                // Ignore requests cancelled by a filter change or view dismissal.
            } catch {
                guard !Task.isCancelled, requestFilters == filterValues else { return }

                errorMessage = error.localizedDescription
            }
        }
    }
}
