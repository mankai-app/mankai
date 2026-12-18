//
//  MangaSnapshotService.swift
//  mankai
//
//  Created by Travis XU on 10/9/2026.
//

import Combine
import Foundation
import GRDB

/// Reads, caches, and syncs snapshots of manga metadata.
@MainActor final class MangaSnapshotService: ObservableObject {
    typealias Key = SyncMutation.MangaKey
    typealias Upsert = SyncEngine.MangaSnapshot

    enum Change {
        case upserted([Upsert])
        case deleted(mangaId: String, pluginId: String)
    }

    static let shared = MangaSnapshotService()

    nonisolated private static let batchSize = 400
    private let changeSubject = PassthroughSubject<Change, Never>()
    private var pendingUploads: [Key: Upsert] = [:]
    private var isUploading = false

    /// Publishes snapshot changes after their database transaction commits.
    var changes: AnyPublisher<Change, Never> { changeSubject.eraseToAnyPublisher() }

    private init() { Logger.mangaSnapshotService.debug("Initializing MangaSnapshotService") }

    /// Returns the locally cached snapshot, or `nil` when it is unavailable or invalid.
    func cachedSnapshot(mangaId: String, pluginId: String, in db: Database? = nil) -> Manga? {
        let key = Key(pluginId: pluginId, mangaId: mangaId)
        return cachedSnapshots(ids: [key], in: db)[key]
    }

    /// Reads cached snapshots using both parts of the manga key.
    func cachedSnapshots(ids: [Key], in db: Database? = nil) -> [Key: Manga] {
        guard !ids.isEmpty else { return [:] }
        let ids = Array(Set(ids))

        do {
            if let db { return try Self.fetch(ids: ids, in: db) }
            return try DbService.shared.appDb?.read { try Self.fetch(ids: ids, in: $0) } ?? [:]
        } catch {
            Logger.mangaSnapshotService.error("Failed to read cached manga snapshots", error: error)
            return [:]
        }
    }

    /// Reads cached snapshots and asks the active sync engine for misses in a mixed-plugin batch.
    func fetchSnapshots(ids: [Key]) async throws -> [Key: Manga] {
        var mangas = cachedSnapshots(ids: ids)
        guard let engine = SyncService.shared.engine, engine.active else { return mangas }

        let missing = Array(
            Set(ids)
                .filter { mangas[$0] == nil && plugin(for: $0.pluginId)?.supports(.sync) != false })
        var fetched: [Key: Manga] = [:]
        for start in stride(from: 0, to: missing.count, by: Self.batchSize) {
            try Task.checkCancellation()
            let keys = Array(missing[start..<min(start + Self.batchSize, missing.count)])
            do {
                let snapshots = try await engine.fetchMangaSnapshots(keys: keys)
                let requested = Set(keys)
                for snapshot in snapshots where requested.contains(snapshot.key) {
                    fetched[snapshot.key] = snapshot.manga
                }
            } catch {
                try Task.checkCancellation()
                Logger.mangaSnapshotService.error(
                    "Failed to fetch synced manga snapshots", error: error)
            }
        }

        try Task.checkCancellation()
        guard !fetched.isEmpty else { return mangas }

        if let appDb = DbService.shared.appDb {
            do {
                let (cached, upserts) = try await appDb.write { [fetched] db in
                    let current = try Self.fetch(ids: Array(fetched.keys), in: db)
                    var upserts: [Upsert] = []
                    for (key, manga) in fetched where current[key] == nil {
                        try MangaModel(mangaId: key.mangaId, pluginId: key.pluginId, info: manga)
                            .upsert(db)
                        upserts.append(Upsert(pluginId: key.pluginId, manga: manga))
                    }
                    return (current.merging(fetched) { current, _ in current }, upserts)
                }
                fetched = cached
                if !upserts.isEmpty { publish(.upserted(upserts)) }
            } catch {
                Logger.mangaSnapshotService.error(
                    "Failed to cache synced manga snapshots", error: error)
            }
        }

        try Task.checkCancellation()
        mangas.merge(fetched) { _, snapshot in snapshot }
        return mangas
    }

    /// Wraps manga metadata for local persistence.
    func makeSnapshot(for manga: Manga, pluginId: String) -> MangaModel {
        MangaModel(mangaId: manga.id, pluginId: pluginId, info: manga)
    }

    /// Saves a snapshot if it is missing or differs from the stored snapshot.
    @discardableResult func upsert(_ snapshot: MangaModel) async throws -> Upsert? {
        try await batchUpsert([snapshot]).first
    }

    /// Saves multiple snapshots in one transaction, skipping unchanged snapshots by default.
    @discardableResult func batchUpsert(_ snapshots: [MangaModel], onlyIfChanged: Bool = true)
        async throws -> [Upsert]
    {
        guard let appDb = DbService.shared.appDb else {
            throw MankaiErrorCode.libraryFailedToUpdateSavedManga.makeError()
        }

        let upserts = try await appDb.write { db -> [Upsert] in
            var current: [Key: Manga] = [:]
            if onlyIfChanged {
                let keys = Set(snapshots.map { Key(pluginId: $0.pluginId, mangaId: $0.mangaId) })
                current = try Self.fetch(ids: Array(keys), in: db)
            }

            var upserts: [Upsert] = []
            upserts.reserveCapacity(snapshots.count)

            for snapshot in snapshots {
                if onlyIfChanged {
                    let key = Key(pluginId: snapshot.pluginId, mangaId: snapshot.mangaId)
                    guard current[key] != snapshot.info else { continue }
                    current[key] = snapshot.info
                }

                try snapshot.upsert(db)
                upserts.append(Upsert(pluginId: snapshot.pluginId, manga: snapshot.info))
            }

            return upserts
        }

        if !upserts.isEmpty {
            queueUpload(upserts)
            publish(.upserted(upserts))
        }

        return upserts
    }

    /// Deletes a snapshot in its own database transaction.
    @discardableResult func delete(mangaId: String, pluginId: String) async throws -> Bool {
        guard let appDb = DbService.shared.appDb else {
            throw MankaiErrorCode.libraryFailedToDeleteSavedManga.makeError()
        }

        let deleted = try await appDb.write { db in
            try MangaModel.filter(Column("mangaId") == mangaId && Column("pluginId") == pluginId)
                .deleteAll(db) > 0
        }

        if deleted { publish(.deleted(mangaId: mangaId, pluginId: pluginId)) }
        return deleted
    }

    nonisolated private static func fetch(ids: [Key], in db: Database) throws -> [Key: Manga] {
        var mangas: [Key: Manga] = [:]
        for start in stride(from: 0, to: ids.count, by: batchSize) {
            let keys = ids[start..<min(start + batchSize, ids.count)]
                .map { ["mangaId": $0.mangaId, "pluginId": $0.pluginId] }
            let rows = try MangaModel.filter(keys: keys).asRequest(of: Row.self).fetchAll(db)
            for row in rows {
                let key = Key(pluginId: row["pluginId"], mangaId: row["mangaId"])
                do { mangas[key] = try MangaModel(row: row).info } catch {
                    Logger.mangaSnapshotService.error(
                        "Failed to decode manga snapshot \(key.mangaId) from plugin \(key.pluginId)",
                        error: error)
                }
            }
        }
        return mangas
    }

    private func plugin(for pluginId: String) -> Plugin? {
        PluginService.shared.getPlugin(pluginId) ?? BrowseService.shared.getPlugin(pluginId)
    }

    private func queueUpload(_ upserts: [Upsert]) {
        guard SyncService.shared.engine?.active == true else { return }
        let snapshots = upserts.compactMap { upsert -> Upsert? in
            guard plugin(for: upsert.pluginId)?.supports(.sync) == true else { return nil }
            var manga = upsert.manga
            manga.updates = nil
            return Upsert(pluginId: upsert.pluginId, manga: manga)
        }
        guard !snapshots.isEmpty else { return }

        for snapshot in snapshots { pendingUploads[snapshot.key] = snapshot }
        guard !isUploading else { return }
        isUploading = true

        // Coalesce pending edits by key and allow only one upload at a time.
        Task {
            while !pendingUploads.isEmpty, let engine = SyncService.shared.engine, engine.active {
                let batch = Array(pendingUploads.values.prefix(Self.batchSize))
                for snapshot in batch { pendingUploads.removeValue(forKey: snapshot.key) }
                do { try await engine.updateMangaSnapshots(batch) } catch {
                    Logger.mangaSnapshotService.error(
                        "Failed to upload manga snapshots", error: error)
                }
            }
            pendingUploads.removeAll()
            isUploading = false
        }
    }

    private func publish(_ change: Change) {
        changeSubject.send(change)
        objectWillChange.send()
    }
}
