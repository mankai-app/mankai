//
//  ProgressService.swift
//  mankai
//
//  Created by Travis XU on 17/7/2025.
//

import Combine
import Foundation
import GRDB

@MainActor final class ProgressService: ObservableObject {
    enum Change {
        case upserted([ProgressModel])
        case deleted([(mangaId: String, pluginId: String)])
    }

    static let shared = ProgressService()
    private let changeSubject = PassthroughSubject<Change, Never>()
    var changes: AnyPublisher<Change, Never> { changeSubject.eraseToAnyPublisher() }

    private init() { Logger.progressService.debug("Initializing ProgressService") }

    func get(mangaId: String, pluginId: String) -> ProgressModel? {
        do {
            return try DbService.shared.appDb?
                .read { db in
                    try ProgressModel.fetchOne(db, key: ["mangaId": mangaId, "pluginId": pluginId])
                }
        } catch {
            Logger.progressService.error("Failed to get reading progress", error: error)
            return nil
        }
    }

    func get(ids: [(mangaId: String, pluginId: String)]) -> [ProgressModel] {
        do {
            let keys = ids.map { ["mangaId": $0.mangaId, "pluginId": $0.pluginId] }
            return try DbService.shared.appDb?.read { try ProgressModel.fetchAll($0, keys: keys) }
                ?? []
        } catch {
            Logger.progressService.error("Failed to get reading progress", error: error)
            return []
        }
    }

    private static var isIncognitoMode: Bool {
        UserDefaults.standard.object(forKey: SettingsKey.incognitoMode.rawValue) as? Bool
            ?? SettingsDefaults.incognitoMode
    }

    /// Saves and queues a local edit, then lets CollectionService clear the update badge.
    func save(progress: ProgressModel) async throws -> Bool {
        guard !Self.isIncognitoMode else { return false }

        let result = try await update(progress: progress, queueSync: true)
        if var libraryItem = CollectionService.shared.get(
            mangaId: progress.mangaId, pluginId: progress.pluginId), libraryItem.updates
        {
            let now = Date()
            libraryItem.updates = false
            libraryItem.datetime = now
            libraryItem.updatesDatetime = now
            _ = try await CollectionService.shared.save(libraryItem: libraryItem)
        }
        return result
    }

    /// Saves and queues local progress updates without altering update badges or incognito checks.
    func batchSave(progressEntries: [ProgressModel]) async throws -> Bool {
        try await batchUpdate(progressEntries: progressEntries, queueSync: true)
    }

    /// Updates local data only when newer, without queueing sync.
    func batchUpdateLocal(progressEntries: [ProgressModel]) async throws -> Bool {
        try await batchUpdate(progressEntries: progressEntries, queueSync: false)
    }

    private func update(progress: ProgressModel, queueSync: Bool) async throws -> Bool {
        try await batchUpdate(progressEntries: [progress], queueSync: queueSync)
    }

    private func batchUpdate(progressEntries: [ProgressModel], queueSync: Bool) async throws -> Bool
    {
        guard let appDb = DbService.shared.appDb else {
            throw MankaiErrorCode.historyFailedToUpdateHistoryRecord.makeError()
        }
        let syncablePluginIds = queueSync ? SyncService.syncablePluginIds : []
        let nonSyncablePluginIds = queueSync ? [] : SyncService.nonSyncablePluginIds
        let updated = try await appDb.write { db in
            var updated: [ProgressModel] = []
            for var progress in progressEntries {
                if !queueSync {
                    let mutation = SyncMutation(progress: progress)
                    guard !nonSyncablePluginIds.contains(progress.pluginId),
                        try SyncService.shouldApply(mutation, in: db)
                    else { continue }
                    if let current = try ProgressModel.fetchOne(
                        db, key: ["mangaId": progress.mangaId, "pluginId": progress.pluginId]),
                        !mutation.wins(over: SyncMutation.milliseconds(current.datetime))
                    {
                        continue
                    }
                }
                if queueSync, syncablePluginIds.contains(progress.pluginId) {
                    progress = try SyncService.enqueue(progress, in: db)
                }
                try progress.upsert(db)
                updated.append(progress)
            }
            return updated
        }

        if !updated.isEmpty { publish(.upserted(updated)) }
        if queueSync { SyncService.shared.scheduleSync() }
        return !updated.isEmpty
    }

    /// Deletes a history record and queues the removal for sync in the same transaction.
    func remove(mangaId: String, pluginId: String) async throws -> Bool {
        try await delete(mangaId: mangaId, pluginId: pluginId, queueSync: true)
    }

    /// Deletes local data only, without queueing sync, after checking the sync timestamp.
    func deleteLocal(mangaId: String, pluginId: String, datetime: Date) async throws -> Bool {
        try await delete(mangaId: mangaId, pluginId: pluginId, queueSync: false, datetime: datetime)
    }

    private func delete(mangaId: String, pluginId: String, queueSync: Bool, datetime: Date? = nil)
        async throws -> Bool
    {
        guard let appDb = DbService.shared.appDb else {
            throw MankaiErrorCode.historyFailedToUpdateHistoryRecord.makeError()
        }
        let shouldSync = SyncService.shouldSync(pluginId: pluginId, default: !queueSync)
        let mutation = SyncMutation(
            entry: .progress(key: .init(pluginId: pluginId, mangaId: mangaId), payload: nil),
            action: .delete, date: datetime ?? Date())
        let deleted = try await appDb.write { db in
            let key = ["mangaId": mangaId, "pluginId": pluginId]
            let current = try ProgressModel.fetchOne(db, key: key)
            if !queueSync {
                guard shouldSync, try SyncService.shouldApply(mutation, in: db) else {
                    return false
                }
                if let current, !mutation.wins(over: SyncMutation.milliseconds(current.datetime)) {
                    return false
                }
            }
            if queueSync, shouldSync, current != nil { try SyncService.enqueue(mutation, in: db) }
            return try ProgressModel.deleteOne(db, key: key)
        }
        if deleted { publish(.deleted([(mangaId: mangaId, pluginId: pluginId)])) }
        if queueSync { SyncService.shared.scheduleSync() }
        return deleted
    }

    func getAll(limit: Int? = nil, offset: Int = 0) -> [ProgressModel] {
        do {
            return try DbService.shared.appDb?
                .read { db in
                    var request = ProgressModel.order(Column("recordedDatetime").desc)
                    if let limit { request = request.limit(limit, offset: offset) }
                    return try request.fetchAll(db)
                } ?? []
        } catch {
            Logger.progressService.error("Failed to get reading progress", error: error)
            return []
        }
    }

    /// Clears progress and queues a clear marker for sync.
    func clear() async throws { try await clear(through: nil, queueSync: true) }

    /// Clears covered local progress only, without queueing sync.
    func clearLocal(through date: Date) async throws {
        try await clear(through: date, queueSync: false)
    }

    private func clear(through date: Date?, queueSync: Bool) async throws {
        guard let appDb = DbService.shared.appDb else {
            throw MankaiErrorCode.historyFailedToUpdateHistoryRecord.makeError()
        }
        let nonSyncablePluginIds = queueSync ? [] : SyncService.nonSyncablePluginIds
        let deleted = try await appDb.write { db in
            let mutation: SyncMutation
            if queueSync {
                mutation = try SyncService.enqueueClear(in: db)
            } else {
                guard let date else { return [ProgressModel]() }
                mutation = SyncMutation(
                    entry: .progress(key: nil, payload: nil), action: .clear, date: date)
                guard try SyncService.shouldApply(mutation, in: db) else {
                    return [ProgressModel]()
                }
            }

            var request = ProgressModel.all()
            if !queueSync {
                request = request.filter(
                    !nonSyncablePluginIds.contains(Column("pluginId"))
                        && Column("datetime") <= mutation.date)
            }
            let deleted = try request.fetchAll(db)
            try request.deleteAll(db)
            try SyncService.discardProgressMutations(through: mutation.datetime, in: db)
            return deleted
        }

        if !deleted.isEmpty {
            publish(.deleted(deleted.map { (mangaId: $0.mangaId, pluginId: $0.pluginId) }))
        }
        if queueSync { SyncService.shared.scheduleSync() }
    }

    private func publish(_ change: Change) {
        changeSubject.send(change)
        objectWillChange.send()
    }
}
