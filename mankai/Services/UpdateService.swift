//
//  UpdateService.swift
//  mankai
//
//  Created by Travis XU on 20/7/2025.
//

import Foundation

@MainActor final class UpdateService: ObservableObject {
    struct UpdateProgress: Equatable {
        var completed: Int
        let total: Int

        var fractionCompleted: Double {
            guard total > 0 else { return 0 }
            return Double(completed) / Double(total)
        }
    }

    private struct Persistence {
        let libraryItem: SavedMangaModel?
        let manga: MangaModel?
        let progress: ProgressModel?
    }

    /// The shared singleton instance of UpdateService.
    static let shared = UpdateService()

    private init() { Logger.updateService.debug("Initializing UpdateService") }

    /// The timestamp of the last update check.
    var lastUpdateTime: Date? {
        let defaults = UserDefaults.standard
        return defaults.object(forKey: "UpdateService.lastUpdateTime") as? Date
    }

    /// The current update progress, or `nil` when no update is running.
    @Published private(set) var progress: UpdateProgress?

    private var updateTask: Task<Void, Error>?

    /// Triggers the update process to check for new manga chapters.
    /// - Throws: An error if the update process fails.
    func update() async throws {
        guard updateTask == nil else {
            Logger.updateService.debug("Update already in progress, skipping")
            return
        }

        progress = UpdateProgress(completed: 0, total: 0)
        let task = Task {
            defer {
                self.progress = nil
                self.updateTask = nil
            }
            try await self.internalUpdate()
        }
        updateTask = task
        Logger.updateService.debug("Starting update process")

        do { try await task.value } catch is CancellationError {
            Logger.updateService.debug("Update cancelled")
            throw CancellationError()
        } catch {
            Logger.updateService.error("Update failed", error: error)
            if case .online = Reach().connectionStatus() {
                let message = String(localized: "failedToUpdateLibraryFormat")
                NotificationService.shared.showError(
                    String(format: message, error.localizedDescription))
            }
            throw error
        }
    }

    private func internalUpdate() async throws {
        // Check if sync is needed (only if the sync engine is active)
        if SyncService.shared.engine?.active == true {
            if let lastSyncTime = SyncService.shared.lastSyncTime {
                // Check if last sync was more than 1 minute ago
                let timeInterval = Date().timeIntervalSince(lastSyncTime)
                if timeInterval > 60 {  // 1 minute in seconds
                    Logger.updateService.info("Syncing before update (last sync: \(lastSyncTime))")
                    do { try await SyncService.shared.sync(wait: true, showError: false) } catch {
                        Logger.updateService.error("Sync failed before update", error: error)
                        throw MankaiErrorCode.updateSyncFailed.makeError(underlyingError: error)
                    }
                }
            } else {
                // No sync has been performed yet
                Logger.updateService.info("Syncing before update (first sync)")
                do { try await SyncService.shared.sync(wait: true, showError: false) } catch {
                    Logger.updateService.error("Initial sync failed", error: error)
                    throw MankaiErrorCode.updateSyncFailed.makeError(underlyingError: error)
                }
            }
        }

        // Get all library mangas
        let libraryItems = CollectionService.shared.getAll()
        progress = UpdateProgress(completed: 0, total: libraryItems.count)
        Logger.updateService.debug(
            "Found \(libraryItems.count) library mangas to check for updates")

        let snapshots = try await MangaSnapshotService.shared.fetchSnapshots(
            ids: libraryItems.map { .init(pluginId: $0.pluginId, mangaId: $0.mangaId) })
        let progressEntries = Dictionary(
            uniqueKeysWithValues: ProgressService.shared
                .get(ids: libraryItems.map { (mangaId: $0.mangaId, pluginId: $0.pluginId) })
                .map { (MangaSnapshotService.Key(pluginId: $0.pluginId, mangaId: $0.mangaId), $0) })

        // Group library items by pluginId
        let libraryItemsByPlugin = Dictionary(grouping: libraryItems, by: \.pluginId)

        // Process each plugin's library mangas
        var updatedLibraryItemCount = 0
        var updatedMangaCount = 0
        var updatedProgressCount = 0

        for (pluginId, pluginLibraryItems) in libraryItemsByPlugin {
            Logger.updateService.debug(
                "Checking updates for plugin: \(pluginId) (\(pluginLibraryItems.count) mangas)")
            // Get the plugin
            guard let plugin = PluginService.shared.getPlugin(pluginId) else {
                Logger.updateService.warning("Plugin not found: \(pluginId)")
                await advanceProgress(by: pluginLibraryItems.count)
                continue  // Skip if plugin doesn't exist
            }

            guard plugin.supportsUpdates else {
                Logger.updateService.debug("Skipping plugin without update support: \(pluginId)")
                await advanceProgress(by: pluginLibraryItems.count)
                continue
            }

            var hydrationIds: [String] = []
            var updateRequests: [MangaUpdateRequest] = []
            var snapshotBaselines: [SavedMangaModel] = []
            var completedMangaIds: Set<String> = []
            let usesCustomUpdates = plugin.supports(.mangaUpdates)
            for var libraryItem in pluginLibraryItems {
                let key = MangaSnapshotService.Key(pluginId: pluginId, mangaId: libraryItem.mangaId)
                let snapshot = snapshots[key]
                let progress = progressEntries[key]
                let latestChapter = libraryItem.latestChapter
                if let latestChapter {
                    updateRequests.append(
                        MangaUpdateRequest(
                            id: libraryItem.mangaId, latestChapter: latestChapter,
                            progress: progress.map {
                                MangaUpdateRequest.Progress(
                                    chapterId: $0.chapterId, chapterTitle: $0.chapterTitle,
                                    chapterIndex: $0.chapterIndex, chapterCount: $0.chapterCount)
                            }))
                } else if let latestChapter = snapshot?.latestChapter {
                    let now = Date()
                    libraryItem.latestChapter = latestChapter
                    libraryItem.datetime = now
                    libraryItem.updatesDatetime = now
                    snapshotBaselines.append(libraryItem)
                    completedMangaIds.insert(libraryItem.mangaId)
                    continue
                }

                if (usesCustomUpdates && snapshot == nil) || latestChapter == nil {
                    hydrationIds.append(libraryItem.mangaId)
                }
            }

            if !snapshotBaselines.isEmpty {
                _ = try await CollectionService.shared.batchSave(libraryItems: snapshotBaselines)
                updatedLibraryItemCount += snapshotBaselines.count
                await advanceProgress(by: snapshotBaselines.count)
            }

            var unresolvedHydrationIds = Set(hydrationIds)
            var pluginHadError = false
            let libraryItemsByMangaId = Dictionary(
                uniqueKeysWithValues: pluginLibraryItems.map { ($0.mangaId, $0) })

            // Let the update result provide the manga snapshot whenever possible.
            if !updateRequests.isEmpty {
                var results: [MangaUpdateResponse] = []
                do { results = try await plugin.getMangaUpdates(updateRequests) } catch {
                    pluginHadError = true
                    Logger.updateService.error(
                        "Failed to check manga updates for plugin \(pluginId)", error: error)
                }

                let requestIds = Set(updateRequests.map(\.id))
                let completedBeforeRequest = completedMangaIds.count
                var persistenceBatch: [Persistence] = []
                for result in results {
                    guard requestIds.contains(result.id) else {
                        Logger.updateService.warning(
                            "Ignoring manga update result for unexpected ID \(result.id) from plugin \(pluginId)"
                        )
                        continue
                    }

                    guard var libraryItem = libraryItemsByMangaId[result.id] else { continue }
                    let key = MangaSnapshotService.Key(pluginId: pluginId, mangaId: result.id)
                    let hasUpdate = result.updates

                    var resolvedManga: Manga? = nil
                    if let updatedManga = result.manga {
                        var manga = snapshots[key] ?? updatedManga
                        manga.id = result.id
                        if let title = updatedManga.title { manga.title = title }
                        if let cover = updatedManga.cover { manga.cover = cover }
                        if let status = updatedManga.status { manga.status = status }
                        if let latestChapter = updatedManga.latestChapter {
                            manga.latestChapter = latestChapter
                        }
                        if !updatedManga.authors.isEmpty { manga.authors = updatedManga.authors }
                        if let meta = updatedManga.meta { manga.meta = meta }
                        if let localizations = updatedManga.localizations {
                            manga.localizations = localizations
                        }
                        resolvedManga = manga
                        unresolvedHydrationIds.remove(result.id)
                    }

                    var updatedProgress: ProgressModel? = nil
                    if let progressUpdate = result.progress, var progress = progressEntries[key] {
                        var changed = false
                        if let chapterIndex = progressUpdate.chapterIndex, chapterIndex >= 0,
                            progress.chapterIndex != chapterIndex
                        {
                            progress.chapterIndex = chapterIndex
                            changed = true
                        }

                        if let chapterCount = progressUpdate.chapterCount, chapterCount >= 0,
                            progress.chapterCount != chapterCount
                        {
                            progress.chapterCount = chapterCount
                            changed = true
                        }

                        if changed {
                            progress.datetime = Date()
                            updatedProgress = progress
                        }
                    }

                    if hasUpdate {
                        if let latestChapter = result.manga?.latestChapter {
                            libraryItem.latestChapter = latestChapter
                        }
                        let now = Date()
                        libraryItem.datetime = now
                        libraryItem.updatesDatetime = now
                        libraryItem.updates = true
                        Logger.updateService.info(
                            "Plugin reported an update for manga: \(result.id) (Plugin: \(pluginId))"
                        )
                    }

                    if let resolvedManga {
                        persistenceBatch.append(
                            makePersistence(
                                manga: resolvedManga, mangaId: result.id, libraryItem: libraryItem,
                                pluginId: pluginId, hasUpdate: hasUpdate, progress: updatedProgress)
                        )
                    } else if hasUpdate || updatedProgress != nil {
                        persistenceBatch.append(
                            Persistence(
                                libraryItem: hasUpdate ? libraryItem : nil, manga: nil,
                                progress: updatedProgress))
                    }

                    if hasUpdate { updatedLibraryItemCount += 1 }
                    if updatedProgress != nil { updatedProgressCount += 1 }
                    if !unresolvedHydrationIds.contains(result.id) {
                        completedMangaIds.insert(result.id)
                    }
                }

                updatedMangaCount += try await persist(persistenceBatch, comparedTo: snapshots)
                await advanceProgress(by: completedMangaIds.count - completedBeforeRequest)
            }

            // Hydrate only manga that the update response did not resolve.
            if !unresolvedHydrationIds.isEmpty, plugin.supports(.batchMangas) {
                var mangas: [Manga] = []
                do { mangas = try await plugin.getMangas(Array(unresolvedHydrationIds)) } catch {
                    pluginHadError = true
                    Logger.updateService.error(
                        "Failed to hydrate manga snapshots in a batch for plugin \(pluginId)",
                        error: error)
                }

                let completedBeforeRequest = completedMangaIds.count
                var persistenceBatch: [Persistence] = []
                for manga in mangas where unresolvedHydrationIds.contains(manga.id) {
                    guard let libraryItem = libraryItemsByMangaId[manga.id] else { continue }
                    persistenceBatch.append(
                        makePersistence(
                            manga: manga, mangaId: manga.id, libraryItem: libraryItem,
                            pluginId: pluginId))
                    unresolvedHydrationIds.remove(manga.id)
                    completedMangaIds.insert(manga.id)
                }

                updatedMangaCount += try await persist(persistenceBatch, comparedTo: snapshots)
                await advanceProgress(by: completedMangaIds.count - completedBeforeRequest)
            }

            if !unresolvedHydrationIds.isEmpty, plugin.supports(.mangaDetails) {
                for mangaId in hydrationIds where unresolvedHydrationIds.contains(mangaId) {
                    let manga: Manga
                    do { manga = try await plugin.getDetailedManga(mangaId).toManga() } catch {
                        pluginHadError = true
                        Logger.updateService.error(
                            "Failed to hydrate manga snapshot \(mangaId) for plugin \(pluginId)",
                            error: error)
                        if completedMangaIds.insert(mangaId).inserted { await advanceProgress() }
                        continue
                    }

                    guard let libraryItem = libraryItemsByMangaId[mangaId] else { continue }
                    let persistence = makePersistence(
                        manga: manga, mangaId: mangaId, libraryItem: libraryItem, pluginId: pluginId
                    )
                    updatedMangaCount += try await persist([persistence], comparedTo: snapshots)
                    unresolvedHydrationIds.remove(mangaId)
                    if completedMangaIds.insert(mangaId).inserted { await advanceProgress() }
                }
            }

            if !unresolvedHydrationIds.isEmpty {
                Logger.updateService.warning(
                    "Could not hydrate \(unresolvedHydrationIds.count) manga snapshots for plugin \(pluginId)"
                )
            }

            await advanceProgress(by: pluginLibraryItems.count - completedMangaIds.count)

            if pluginHadError, case .online = Reach().connectionStatus() {
                let message = String(localized: "failedToCheckUpdatesForSourceFormat")
                NotificationService.shared.showWarning(String(format: message, pluginId))
            }
        }

        if updatedLibraryItemCount > 0 || updatedMangaCount > 0 || updatedProgressCount > 0 {
            Logger.updateService.info(
                "Live updated \(updatedLibraryItemCount) library items, \(updatedMangaCount) mangas, and \(updatedProgressCount) progress entries"
            )

            if updatedLibraryItemCount > 0 || updatedProgressCount > 0,
                SyncService.shared.engine?.active == true
            {
                do { try await SyncService.shared.sync() } catch {
                    Logger.updateService.error("Sync failed after update", error: error)
                }
            }
        } else {
            Logger.updateService.debug("No updates found")
        }

        // Update last update time
        UserDefaults.standard.set(Date(), forKey: "UpdateService.lastUpdateTime")

        objectWillChange.send()
        Logger.updateService.debug("Update process completed")
    }

    private func makePersistence(
        manga: Manga, mangaId: String, libraryItem: SavedMangaModel, pluginId: String,
        hasUpdate: Bool = false, progress: ProgressModel? = nil
    ) -> Persistence {
        var libraryItem = libraryItem
        var libraryItemChanged = hasUpdate
        if libraryItem.latestChapter == nil, let latestChapter = manga.latestChapter {
            let now = Date()
            libraryItem.latestChapter = latestChapter
            libraryItem.datetime = now
            libraryItem.updatesDatetime = now
            libraryItemChanged = true
        }
        let mangaModel = MangaSnapshotService.shared.makeSnapshot(for: manga, pluginId: pluginId)

        return Persistence(
            libraryItem: libraryItemChanged ? libraryItem : nil, manga: mangaModel,
            progress: progress)
    }

    /// Saves new or changed snapshots and library entries changed by an update or hydration.
    private func persist(
        _ batch: [Persistence], comparedTo snapshots: [MangaSnapshotService.Key: Manga]
    ) async throws -> Int {
        guard !batch.isEmpty else { return 0 }

        var snapshotsToSave: [MangaSnapshotService.Key: MangaModel] = [:]
        for item in batch {
            guard let snapshot = item.manga else { continue }
            let key = MangaSnapshotService.Key(
                pluginId: snapshot.pluginId, mangaId: snapshot.mangaId)
            snapshotsToSave[key] = snapshots[key] == snapshot.info ? nil : snapshot
        }

        if !snapshotsToSave.isEmpty {
            try await MangaSnapshotService.shared.batchUpsert(
                Array(snapshotsToSave.values), onlyIfChanged: false)
        }

        let libraryItems = batch.compactMap(\.libraryItem)
        if !libraryItems.isEmpty {
            _ = try await CollectionService.shared.batchSave(libraryItems: libraryItems)
        }

        let progressEntries = batch.compactMap(\.progress)
        if !progressEntries.isEmpty {
            _ = try await ProgressService.shared.batchSave(progressEntries: progressEntries)
        }

        return snapshotsToSave.count
    }

    private func advanceProgress(by count: Int = 1) async {
        guard count > 0 else { return }
        guard var progress else { return }
        progress.completed = min(progress.completed + count, progress.total)
        self.progress = progress
    }
}
