//
//  ReadingTimeService.swift
//  mankai
//
//  Created by Travis XU on 2/1/2027.
//

import Combine
import Foundation
import GRDB

@MainActor final class ReadingTimeService: ObservableObject {
    enum Change {
        case upserted([ReadingTimeModel])
        case deleted([(mangaId: String, pluginId: String, hour: Int)])
    }

    static let shared = ReadingTimeService()

    private let changeSubject = PassthroughSubject<Change, Never>()
    var changes: AnyPublisher<Change, Never> { changeSubject.eraseToAnyPublisher() }

    private init() { Logger.readingTimeService.debug("Initializing ReadingTimeService") }

    private static var isIncognitoMode: Bool {
        UserDefaults.standard.object(forKey: SettingsKey.incognitoMode.rawValue) as? Bool
            ?? SettingsDefaults.incognitoMode
    }

    func get(mangaId: String, pluginId: String, hour: Int) -> ReadingTimeModel? {
        do {
            return try DbService.shared.appDb?
                .read { db in
                    try ReadingTimeModel.fetchOne(
                        db, key: ["mangaId": mangaId, "pluginId": pluginId, "hour": hour])
                }
        } catch {
            Logger.readingTimeService.error("Failed to get reading time", error: error)
            return nil
        }
    }

    func get(mangaId: String, pluginId: String) -> [ReadingTimeModel] {
        do {
            return try DbService.shared.appDb?
                .read { db in
                    try ReadingTimeModel.filter(
                        Column("mangaId") == mangaId && Column("pluginId") == pluginId
                    )
                    .order(Column("hour").desc).fetchAll(db)
                } ?? []
        } catch {
            Logger.readingTimeService.error("Failed to get reading time for manga", error: error)
            return []
        }
    }

    func getAll(from startHour: Int? = nil, to endHour: Int? = nil) -> [ReadingTimeModel] {
        do {
            return try DbService.shared.appDb?
                .read { db in
                    var request = ReadingTimeModel.order(Column("hour").desc)
                    if let startHour { request = request.filter(Column("hour") >= startHour) }
                    if let endHour { request = request.filter(Column("hour") <= endHour) }
                    return try request.fetchAll(db)
                } ?? []
        } catch {
            Logger.readingTimeService.error("Failed to get reading time records", error: error)
            return []
        }
    }

    /// Adds reading duration for the hour bucket of `date` and queues a delta sync mutation.
    func add(mangaId: String, pluginId: String, duration: Int, at date: Date = Date()) async throws
        -> Bool
    {
        guard !Self.isIncognitoMode, duration > 0 else { return false }
        guard let appDb = DbService.shared.appDb else {
            throw MankaiErrorCode.readingTimeDatabaseNotAvailable.makeError()
        }

        let hour = ReadingTimeModel.hour(for: date)
        let shouldSync = SyncService.syncablePluginIds.contains(pluginId)
        let updated = try await appDb.write { db -> ReadingTimeModel in
            let existing = try ReadingTimeModel.fetchOne(
                db, key: ["mangaId": mangaId, "pluginId": pluginId, "hour": hour])
            let totalDuration = Int(
                min(SyncMutation.maxSafeInteger, Int64(existing?.duration ?? 0) + Int64(duration)))
            let effectiveDate =
                shouldSync
                ? try SyncService.enqueueReadingTimeAdd(
                    mangaId: mangaId, pluginId: pluginId, hour: hour, duration: duration,
                    date: date, in: db) : date

            let model = ReadingTimeModel(
                mangaId: mangaId, pluginId: pluginId, hour: hour, duration: totalDuration,
                datetime: effectiveDate)

            try model.upsert(db)
            return model
        }

        publish(.upserted([updated]))
        if shouldSync { SyncService.shared.scheduleSync() }
        return true
    }

    /// Saves and queues a local reading time edit.
    func save(readingTime: ReadingTimeModel) async throws -> Bool {
        guard !Self.isIncognitoMode else { return false }
        return try await batchUpdate(readingTimeEntries: [readingTime], queueSync: true)
    }

    /// Saves and queues local reading time updates without incognito checks.
    func batchSave(readingTimeEntries: [ReadingTimeModel]) async throws -> Bool {
        try await batchUpdate(readingTimeEntries: readingTimeEntries, queueSync: true)
    }

    /// Updates local data only when newer, without queueing sync.
    func batchUpdateLocal(readingTimeEntries: [ReadingTimeModel]) async throws -> Bool {
        try await batchUpdate(readingTimeEntries: readingTimeEntries, queueSync: false)
    }

    private func batchUpdate(readingTimeEntries: [ReadingTimeModel], queueSync: Bool) async throws
        -> Bool
    {
        guard let appDb = DbService.shared.appDb else {
            throw MankaiErrorCode.readingTimeDatabaseNotAvailable.makeError()
        }
        let syncablePluginIds = queueSync ? SyncService.syncablePluginIds : []
        let nonSyncablePluginIds = queueSync ? [] : SyncService.nonSyncablePluginIds
        let updated = try await appDb.write { db in
            var updated: [ReadingTimeModel] = []
            for var entry in readingTimeEntries {
                if !queueSync {
                    let mutation = SyncMutation(readingTime: entry)
                    guard !nonSyncablePluginIds.contains(entry.pluginId),
                        try SyncService.shouldApply(mutation, in: db)
                    else { continue }
                    let hasPendingAdd =
                        try SyncQueueModel.request(for: mutation).fetchOne(db)?.mutation.action
                        == .add
                    if let current = try ReadingTimeModel.fetchOne(
                        db,
                        key: [
                            "mangaId": entry.mangaId, "pluginId": entry.pluginId, "hour": entry.hour
                        ])
                    {
                        let currentMs = SyncMutation.milliseconds(current.datetime)
                        let wins =
                            mutation.wins(over: currentMs, action: hasPendingAdd ? .add : .upsert)
                            || (mutation.datetime == currentMs && entry.duration > current.duration)
                        if !wins { continue }
                    }
                }
                if queueSync, syncablePluginIds.contains(entry.pluginId) {
                    entry = try SyncService.enqueue(entry, in: db)
                }
                try entry.upsert(db)
                updated.append(entry)
            }
            return updated
        }

        if !updated.isEmpty { publish(.upserted(updated)) }
        if queueSync { SyncService.shared.scheduleSync() }
        return !updated.isEmpty
    }

    /// Deletes a reading time record and queues the removal for sync in the same transaction.
    func remove(mangaId: String, pluginId: String, hour: Int) async throws -> Bool {
        try await delete(mangaId: mangaId, pluginId: pluginId, hour: hour, queueSync: true)
    }

    /// Deletes local data only, without queueing sync, after checking the sync timestamp.
    func deleteLocal(mangaId: String, pluginId: String, hour: Int, datetime: Date) async throws
        -> Bool
    {
        try await delete(
            mangaId: mangaId, pluginId: pluginId, hour: hour, queueSync: false, datetime: datetime)
    }

    private func delete(
        mangaId: String, pluginId: String, hour: Int, queueSync: Bool, datetime: Date? = nil
    ) async throws -> Bool {
        guard let appDb = DbService.shared.appDb else {
            throw MankaiErrorCode.readingTimeDatabaseNotAvailable.makeError()
        }
        let shouldSync = SyncService.shouldSync(pluginId: pluginId, default: !queueSync)
        let mutation = SyncMutation(
            entry: .readingTime(
                key: .init(pluginId: pluginId, mangaId: mangaId, hour: hour), payload: nil),
            action: .delete, date: datetime ?? Date())
        let deleted = try await appDb.write { db in
            let key: [String: any DatabaseValueConvertible] = [
                "mangaId": mangaId, "pluginId": pluginId, "hour": hour
            ]
            let current = try ReadingTimeModel.fetchOne(db, key: key)
            if !queueSync {
                guard shouldSync, try SyncService.shouldApply(mutation, in: db) else {
                    return false
                }
                if let current, !mutation.wins(over: SyncMutation.milliseconds(current.datetime)) {
                    return false
                }
            }
            if queueSync, shouldSync, current != nil { try SyncService.enqueue(mutation, in: db) }
            return try ReadingTimeModel.deleteOne(db, key: key)
        }
        if deleted { publish(.deleted([(mangaId: mangaId, pluginId: pluginId, hour: hour)])) }
        if queueSync { SyncService.shared.scheduleSync() }
        return deleted
    }

    /// Clears reading time and queues a clear marker for sync.
    func clear() async throws { try await clear(through: nil, queueSync: true) }

    /// Clears covered local reading time only, without queueing sync.
    func clearLocal(through date: Date) async throws {
        try await clear(through: date, queueSync: false)
    }

    private func clear(through date: Date?, queueSync: Bool) async throws {
        guard let appDb = DbService.shared.appDb else {
            throw MankaiErrorCode.readingTimeDatabaseNotAvailable.makeError()
        }
        let nonSyncablePluginIds = queueSync ? [] : SyncService.nonSyncablePluginIds
        let deleted = try await appDb.write { db in
            let mutation: SyncMutation
            if queueSync {
                mutation = try SyncService.enqueueReadingTimeClear(in: db)
            } else {
                guard let date else { return [ReadingTimeModel]() }
                mutation = SyncMutation(
                    entry: .readingTime(key: nil, payload: nil), action: .clear, date: date)
                guard try SyncService.shouldApply(mutation, in: db) else {
                    return [ReadingTimeModel]()
                }
            }

            var request = ReadingTimeModel.all()
            if !queueSync {
                request = request.filter(
                    !nonSyncablePluginIds.contains(Column("pluginId"))
                        && Column("datetime") <= mutation.date)
            }
            let deleted = try request.fetchAll(db)
            try request.deleteAll(db)
            try SyncService.discardReadingTimeMutations(through: mutation.datetime, in: db)
            return deleted
        }

        if !deleted.isEmpty {
            publish(
                .deleted(
                    deleted.map { (mangaId: $0.mangaId, pluginId: $0.pluginId, hour: $0.hour) }))
        }
        if queueSync { SyncService.shared.scheduleSync() }
    }

    private func publish(_ change: Change) {
        changeSubject.send(change)
        objectWillChange.send()
    }
}
