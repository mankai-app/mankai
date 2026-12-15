//
//  CollectionService.swift
//  mankai
//
//  Created by Travis XU on 17/7/2025.
//

import Combine
import Foundation
import GRDB

@MainActor final class CollectionService: ObservableObject {
    enum Change {
        case upserted([SavedMangaModel])
        case deleted(mangaId: String, pluginId: String)
    }

    static let shared = CollectionService()
    private let changeSubject = PassthroughSubject<Change, Never>()
    var changes: AnyPublisher<Change, Never> { changeSubject.eraseToAnyPublisher() }

    private init() { Logger.collectionService.debug("Initializing CollectionService") }

    func get(mangaId: String, pluginId: String) -> SavedMangaModel? {
        do {
            return try DbService.shared.appDb?
                .read { db in
                    try SavedMangaModel.fetchOne(
                        db, key: ["mangaId": mangaId, "pluginId": pluginId])
                }
        } catch {
            Logger.collectionService.error("Failed to get library manga", error: error)
            return nil
        }
    }

    /// Saves a local edit and queues it for sync in the same transaction.
    func save(libraryItem: SavedMangaModel) async throws -> Bool {
        try await update(libraryItem: libraryItem, queueSync: true)
    }

    func batchSave(libraryItems: [SavedMangaModel]) async throws -> Bool {
        try await batchUpdate(libraryItems: libraryItems, queueSync: true)
    }

    /// Updates local data only when newer, without queueing sync.
    func batchUpdateLocal(libraryItems: [SavedMangaModel]) async throws -> Bool {
        try await batchUpdate(libraryItems: libraryItems, queueSync: false)
    }

    private func update(libraryItem: SavedMangaModel, queueSync: Bool) async throws -> Bool {
        try await batchUpdate(libraryItems: [libraryItem], queueSync: queueSync)
    }

    private func batchUpdate(libraryItems: [SavedMangaModel], queueSync: Bool) async throws -> Bool
    {
        guard let appDb = DbService.shared.appDb else {
            throw MankaiErrorCode.libraryFailedToUpdateSavedManga.makeError()
        }
        let updated = try await appDb.write { db in
            var updated: [SavedMangaModel] = []
            for var libraryItem in libraryItems {
                if !queueSync {
                    guard let mutation = SyncMutation(savedManga: libraryItem),
                        try SyncService.shouldApply(mutation, in: db)
                    else { continue }
                    if let current = try SavedMangaModel.fetchOne(
                        db, key: ["mangaId": libraryItem.mangaId, "pluginId": libraryItem.pluginId]),
                        !current.shouldSync
                            || !mutation.wins(over: SyncMutation.milliseconds(current.datetime))
                    {
                        continue
                    }
                }
                if queueSync { libraryItem = try SyncService.enqueue(libraryItem, in: db) }
                try libraryItem.upsert(db)
                updated.append(libraryItem)
            }
            return updated
        }

        if !updated.isEmpty { publish(.upserted(updated)) }
        if queueSync { SyncService.shared.scheduleSync() }
        return !updated.isEmpty
    }

    func remove(mangaId: String, pluginId: String) async throws -> Bool {
        try await delete(mangaId: mangaId, pluginId: pluginId, queueSync: true)
    }

    /// Deletes local data only, without queueing sync. A timestamp enables sync conflict checks.
    func deleteLocal(mangaId: String, pluginId: String, datetime: Date? = nil) async throws -> Bool
    { try await delete(mangaId: mangaId, pluginId: pluginId, queueSync: false, datetime: datetime) }

    private func delete(mangaId: String, pluginId: String, queueSync: Bool, datetime: Date? = nil)
        async throws -> Bool
    {
        guard let appDb = DbService.shared.appDb else {
            throw MankaiErrorCode.libraryFailedToDeleteSavedManga.makeError()
        }
        let mutation = SyncMutation(
            entry: .savedManga(key: .init(pluginId: pluginId, mangaId: mangaId), payload: nil),
            action: .delete, date: datetime ?? Date())
        let result = try await appDb.write { db -> Bool? in
            let key = ["mangaId": mangaId, "pluginId": pluginId]
            let current = try SavedMangaModel.fetchOne(db, key: key)
            if datetime != nil {
                guard try SyncService.shouldApply(mutation, in: db) else { return nil }
                if let current,
                    !current.shouldSync
                        || !mutation.wins(over: SyncMutation.milliseconds(current.datetime))
                {
                    return nil
                }
            }
            if queueSync, current?.shouldSync == true { try SyncService.enqueue(mutation, in: db) }
            return try SavedMangaModel.deleteOne(db, key: key)
        }

        guard let result else { return false }
        _ = try await MangaSnapshotService.shared.delete(mangaId: mangaId, pluginId: pluginId)
        publish(.deleted(mangaId: mangaId, pluginId: pluginId))
        if queueSync { SyncService.shared.scheduleSync() }
        return result
    }

    func getAll(shouldSync: Bool? = nil) -> [SavedMangaModel] {
        do {
            return try DbService.shared.appDb?
                .read { db in
                    var request = SavedMangaModel.order(Column("datetime").desc)
                    if let shouldSync {
                        request = request.filter(Column("shouldSync") == shouldSync)
                    }
                    return try request.fetchAll(db)
                } ?? []
        } catch {
            Logger.collectionService.error("Failed to get library mangas", error: error)
            return []
        }
    }

    private func publish(_ change: Change) {
        changeSubject.send(change)
        objectWillChange.send()
    }
}
