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
        case collectionsUpserted([CollectionModel])
        case collectionDeleted(id: String)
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
        let syncablePluginIds = queueSync ? SyncService.syncablePluginIds : []
        let nonSyncablePluginIds = queueSync ? [] : SyncService.nonSyncablePluginIds
        let updated = try await appDb.write { db in
            var updated: [SavedMangaModel] = []
            for var libraryItem in libraryItems {
                if libraryItem.collectionId?.isEmpty == true { libraryItem.collectionId = nil }
                if !queueSync {
                    guard !nonSyncablePluginIds.contains(libraryItem.pluginId),
                        let mutation = SyncMutation(savedManga: libraryItem),
                        try SyncService.shouldApply(mutation, in: db)
                    else { continue }
                    if let current = try SavedMangaModel.fetchOne(
                        db, key: ["mangaId": libraryItem.mangaId, "pluginId": libraryItem.pluginId]),
                        !mutation.wins(over: SyncMutation.milliseconds(current.datetime))
                    {
                        continue
                    }
                }
                if queueSync, syncablePluginIds.contains(libraryItem.pluginId) {
                    libraryItem = try SyncService.enqueue(libraryItem, in: db)
                }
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
        let shouldSync = SyncService.shouldSync(pluginId: pluginId, default: !queueSync)
        let mutation = SyncMutation(
            entry: .savedManga(key: .init(pluginId: pluginId, mangaId: mangaId), payload: nil),
            action: .delete, date: datetime ?? Date())
        let result = try await appDb.write { db -> Bool? in
            let key = ["mangaId": mangaId, "pluginId": pluginId]
            let current = try SavedMangaModel.fetchOne(db, key: key)
            if datetime != nil {
                guard shouldSync, try SyncService.shouldApply(mutation, in: db) else { return nil }
                if let current, !mutation.wins(over: SyncMutation.milliseconds(current.datetime)) {
                    return nil
                }
            }
            if queueSync, shouldSync, current != nil { try SyncService.enqueue(mutation, in: db) }
            return try SavedMangaModel.deleteOne(db, key: key)
        }

        guard let result else { return false }
        _ = try await MangaSnapshotService.shared.delete(mangaId: mangaId, pluginId: pluginId)
        publish(.deleted(mangaId: mangaId, pluginId: pluginId))
        if queueSync { SyncService.shared.scheduleSync() }
        return result
    }

    func getAll() -> [SavedMangaModel] {
        do {
            return try DbService.shared.appDb?
                .read { db in try SavedMangaModel.order(Column("updatesDatetime").desc).fetchAll(db)
                } ?? []
        } catch {
            Logger.collectionService.error("Failed to get library mangas", error: error)
            return []
        }
    }

    /// Returns saved manga in the given collection. Pass `nil` for the default collection,
    /// which also includes items whose `collectionId` does not match any existing collection.
    func getAll(inCollection collectionId: String?) -> [SavedMangaModel] {
        do {
            return try DbService.shared.appDb?
                .read { db in
                    var request = SavedMangaModel.order(Column("updatesDatetime").desc)
                    if let collectionId, !collectionId.isEmpty {
                        guard try CollectionModel.exists(db, key: ["id": collectionId]) else {
                            return []
                        }
                        request = request.filter(Column("collectionId") == collectionId)
                    } else {
                        let existingIds = try String.fetchSet(
                            db, CollectionModel.select(Column("id")))
                        request = request.filter(
                            Column("collectionId") == nil
                                || !existingIds.contains(Column("collectionId")))
                    }
                    return try request.fetchAll(db)
                } ?? []
        } catch {
            Logger.collectionService.error(
                "Failed to get library mangas for collection", error: error)
            return []
        }
    }

    /// Moves a saved manga to a collection, or back to the default collection when `collectionId` is `nil`.
    func setCollection(collectionId: String?, forMangaId mangaId: String, pluginId: String)
        async throws -> Bool
    {
        guard var libraryItem = get(mangaId: mangaId, pluginId: pluginId) else { return false }
        let normalizedId = collectionId?.isEmpty == false ? collectionId : nil
        guard libraryItem.collectionId != normalizedId else { return false }
        let now = Date()
        libraryItem.collectionId = normalizedId
        libraryItem.datetime = now
        libraryItem.updatesDatetime = now
        return try await save(libraryItem: libraryItem)
    }

    // MARK: - Collections

    func getAllCollections() -> [CollectionModel] {
        do {
            let collections =
                try DbService.shared.appDb?.read { db in try CollectionModel.fetchAll(db) } ?? []
            return collections.sorted { lhs, rhs in
                if lhs.order != rhs.order { return lhs.order < rhs.order }
                let comparison = lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName)
                if comparison != .orderedSame { return comparison == .orderedAscending }
                return lhs.id < rhs.id
            }
        } catch {
            Logger.collectionService.error("Failed to get collections", error: error)
            return []
        }
    }

    /// Creates or updates a collection and queues it for sync in the same transaction.
    func save(collection: CollectionModel) async throws -> Bool {
        try await batchUpdateCollections([collection], queueSync: true)
    }

    /// Updates the order of collections whose `order` changed and queues them for sync in one transaction.
    func reorderCollections(_ collections: [CollectionModel]) async throws -> Bool {
        let now = Date()
        var changed: [CollectionModel] = []
        for (index, var collection) in collections.enumerated() where collection.order != index {
            collection.order = index
            collection.datetime = now
            changed.append(collection)
        }
        guard !changed.isEmpty else { return false }
        return try await batchUpdateCollections(changed, queueSync: true)
    }

    /// Updates local collections only when newer, without queueing sync.
    func batchUpdateCollectionsLocal(_ collections: [CollectionModel]) async throws -> Bool {
        try await batchUpdateCollections(collections, queueSync: false)
    }

    private func batchUpdateCollections(_ collections: [CollectionModel], queueSync: Bool)
        async throws -> Bool
    {
        guard let appDb = DbService.shared.appDb else {
            throw MankaiErrorCode.libraryFailedToUpdateCollection.makeError()
        }
        let updated = try await appDb.write { db in
            var updated: [CollectionModel] = []
            for var collection in collections {
                if !queueSync {
                    let mutation = SyncMutation(collection: collection)
                    guard try SyncService.shouldApply(mutation, in: db) else { continue }
                    if let current = try CollectionModel.fetchOne(db, key: ["id": collection.id]),
                        !mutation.wins(over: SyncMutation.milliseconds(current.datetime))
                    {
                        continue
                    }
                }
                if queueSync { collection = try SyncService.enqueue(collection, in: db) }
                try collection.upsert(db)
                updated.append(collection)
            }
            return updated
        }

        if !updated.isEmpty { publish(.collectionsUpserted(updated)) }
        if queueSync { SyncService.shared.scheduleSync() }
        return !updated.isEmpty
    }

    /// Deletes a collection and moves all of its saved manga back to the default collection.
    func removeCollection(id: String) async throws -> Bool {
        guard let appDb = DbService.shared.appDb else {
            throw MankaiErrorCode.libraryFailedToDeleteCollection.makeError()
        }
        let now = Date()
        let syncablePluginIds = SyncService.syncablePluginIds
        let mutation = SyncMutation(
            entry: .collection(key: .init(id: id), payload: nil), action: .delete, date: now)
        let (deleted, movedItems) = try await appDb.write { db -> (Bool, [SavedMangaModel]) in
            if try CollectionModel.exists(db, key: ["id": id]) {
                try SyncService.enqueue(mutation, in: db)
            }
            let deleted = try CollectionModel.deleteOne(db, key: ["id": id])

            let items = try SavedMangaModel.filter(Column("collectionId") == id).fetchAll(db)
            var moved: [SavedMangaModel] = []
            for var item in items {
                item.collectionId = nil
                item.datetime = now
                item.updatesDatetime = now
                if syncablePluginIds.contains(item.pluginId) {
                    item = try SyncService.enqueue(item, in: db)
                }
                try item.upsert(db)
                moved.append(item)
            }
            return (deleted, moved)
        }

        if !movedItems.isEmpty { publish(.upserted(movedItems)) }
        if deleted { publish(.collectionDeleted(id: id)) }
        if deleted || !movedItems.isEmpty { SyncService.shared.scheduleSync() }
        return deleted
    }

    /// Deletes a local collection only, without queueing sync, after checking the sync timestamp.
    func deleteCollectionLocal(id: String, datetime: Date) async throws -> Bool {
        guard let appDb = DbService.shared.appDb else {
            throw MankaiErrorCode.libraryFailedToDeleteCollection.makeError()
        }
        let mutation = SyncMutation(
            entry: .collection(key: .init(id: id), payload: nil), action: .delete, date: datetime)
        let deleted = try await appDb.write { db -> Bool in
            guard try SyncService.shouldApply(mutation, in: db) else { return false }
            if let current = try CollectionModel.fetchOne(db, key: ["id": id]),
                !mutation.wins(over: SyncMutation.milliseconds(current.datetime))
            {
                return false
            }
            return try CollectionModel.deleteOne(db, key: ["id": id])
        }

        if deleted { publish(.collectionDeleted(id: id)) }
        return deleted
    }

    private func publish(_ change: Change) {
        changeSubject.send(change)
        objectWillChange.send()
    }
}
