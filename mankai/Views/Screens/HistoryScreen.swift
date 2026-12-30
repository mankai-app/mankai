//
//  HistoryScreen.swift
//  mankai
//
//  Created by Travis XU on 12/7/2025.
//

import SwiftUI

extension ProgressModel: Identifiable {
    internal struct ID: Hashable {
        let mangaId: String
        let pluginId: String
    }

    internal var id: ID { ID(mangaId: mangaId, pluginId: pluginId) }
}

struct HistoryScreen: View {
    @State private var progressEntries: [ProgressModel] = []
    @State private var isLoading = false
    @State private var hasLoadedAll = false
    @State private var historyError: String?
    @State private var historyErrorTitle: LocalizedStringKey = "failedToRemoveHistoryRecord"
    @State private var showingClearHistoryConfirmation = false
    @State private var isClearingHistory = false

    private let batchSize = 25

    var body: some View {
        ZStack {
            if progressEntries.isEmpty && !isLoading {
                ContentUnavailableView(
                    "noHistory", systemImage: "clock.badge.xmark",
                    description: Text("noHistoryDescription"))
            } else {
                List {
                    Section {
                        ForEach(progressEntries) { progress in
                            HistoryItemView(progress: progress).deleteDisabled(isClearingHistory)
                                .onAppear {
                                    if progress.id == progressEntries.last?.id && !hasLoadedAll {
                                        loadMoreProgress()
                                    }
                                }
                        }
                        .onDelete { offsets in
                            guard !isClearingHistory else { return }
                            let entries = offsets.compactMap { index in
                                progressEntries.indices.contains(index)
                                    ? progressEntries[index] : nil
                            }

                            Task { for entry in entries { await removeProgress(entry) } }
                        }

                        if isLoading { ProgressView().frame(maxWidth: .infinity) }
                    } header: {
                        Spacer(minLength: 0)
                    }
                }
            }
        }
        .navigationTitle("history").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingClearHistoryConfirmation = true
                } label: {
                    Label("clearHistory", systemImage: "trash")
                }
                .disabled(progressEntries.isEmpty || isClearingHistory)
                .confirmationDialog(
                    "clearHistory", isPresented: $showingClearHistoryConfirmation,
                    titleVisibility: .visible
                ) {
                    Button("clearHistory", role: .destructive) { Task { await clearHistory() } }
                    Button("cancel", role: .cancel) {}
                } message: {
                    Text("clearHistoryMessage")
                }
            }
        }
        .onAppear { if progressEntries.isEmpty { loadInitialProgress() } }
        .onReceive(ProgressService.shared.objectWillChange) { refreshProgress() }
        .alert(
            historyErrorTitle,
            isPresented: .init(get: { historyError != nil }, set: { if !$0 { historyError = nil } })
        ) {
            Button("ok", role: .cancel) {}
        } message: {
            if let historyError { Text(historyError) }
        }
    }

    private func loadInitialProgress() {
        progressEntries = []
        hasLoadedAll = false
        loadMoreProgress()
    }

    private func loadMoreProgress() {
        guard !isLoading, !hasLoadedAll else { return }

        isLoading = true

        let newProgressEntries = ProgressService.shared.getAll(
            limit: batchSize, offset: progressEntries.count)

        progressEntries.append(contentsOf: newProgressEntries)
        hasLoadedAll = newProgressEntries.count < batchSize
        isLoading = false
    }

    private func refreshProgress() {
        let limit = max(progressEntries.count, batchSize)
        let newProgressEntries = ProgressService.shared.getAll(limit: limit)
        progressEntries = newProgressEntries
        hasLoadedAll = newProgressEntries.count < limit
    }

    private func removeProgress(_ progress: ProgressModel) async {
        do {
            _ = try await ProgressService.shared.remove(
                mangaId: progress.mangaId, pluginId: progress.pluginId)
        } catch {
            Logger.ui.error("Failed to remove history record", error: error)
            historyErrorTitle = "failedToRemoveHistoryRecord"
            historyError = error.localizedDescription
        }
    }

    private func clearHistory() async {
        guard !isClearingHistory else { return }
        isClearingHistory = true
        defer { isClearingHistory = false }

        do { try await ProgressService.shared.clear() } catch {
            Logger.ui.error("Failed to clear history", error: error)
            historyErrorTitle = "failedToClearHistory"
            historyError = error.localizedDescription
        }
    }
}

struct HistoryItemView: View {
    var progress: ProgressModel

    @State private var manga: Manga?
    @State private var plugin: Plugin?
    @State private var isLoading: Bool = true

    var body: some View {
        Group {
            if isLoading {
                ProgressView().frame(maxWidth: .infinity)
            } else {
                NavigationLink(destination: {
                    if let manga = manga, let plugin = plugin {
                        MangaDetailsScreen(plugin: plugin, manga: manga)
                    } else {
                        ContentUnavailableView {
                            Label("somethingWentWrong", systemImage: "exclamationmark.circle")
                        } description: {
                            Text("failedToLoadMangaDetails")
                        }
                    }
                }) {
                    HStack(spacing: 12) {
                        MangaCoverView(coverUrl: manga?.cover, plugin: plugin)
                            .aspectRatio(3 / 4, contentMode: .fit)

                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(manga?.title ?? progress.mangaId).lineLimit(1)

                                if !progress.shouldSync {
                                    Image("custom.arrow.trianglehead.2.clockwise.rotate.90.slash")
                                        .foregroundStyle(.orange).font(.subheadline)
                                }
                            }

                            HStack(spacing: 4) {
                                if let chapterTitle = progress.chapterTitle {
                                    Text(chapterTitle.localizedChapterLabel)
                                } else {
                                    Text(
                                        String(
                                            format: String(localized: "chapterFormat"),
                                            progress.chapterId))
                                }

                                Text(verbatim: "•")
                                Text(
                                    String(
                                        format: String(localized: "historyPageFormat"),
                                        progress.page + 1))
                            }
                            .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)

                            HStack(spacing: 8) {
                                ProgressView(value: progress.clampedPercentage)
                                    .progressViewStyle(.linear)

                                Text(
                                    progress.clampedPercentage,
                                    format: .percent.precision(.fractionLength(0))
                                )
                                .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                                .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                            }

                            Text(progress.datetime.formatted()).font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
            }
        }
        .frame(height: 100).task { await loadMangaData() }
    }

    private func loadMangaData() async {
        plugin =
            PluginService.shared.getPlugin(progress.pluginId)
            ?? BrowseService.shared.getPlugin(progress.pluginId)

        let key = MangaSnapshotService.Key(pluginId: progress.pluginId, mangaId: progress.mangaId)
        do {
            var manga = try await MangaSnapshotService.shared.fetchSnapshots(ids: [key])[key]
            try Task.checkCancellation()
            if manga == nil, let plugin {
                if plugin.supports(.batchMangas) {
                    manga = try await plugin.getManga(id: progress.mangaId)
                } else if plugin.supports(.mangaDetails) {
                    manga = try await plugin.getDetailedManga(progress.mangaId).toManga()
                }
            }
            try Task.checkCancellation()
            self.manga = manga
        } catch is CancellationError { return } catch {
            Logger.ui.error("Failed to fetch manga for progress", error: error)
        }

        isLoading = false

        if manga == nil { Logger.ui.warning("Failed to load manga for progress: \(progress)") }
    }
}
