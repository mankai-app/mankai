//
//  SyncMutation.swift
//  mankai
//
//  Created by Travis XU on 5/10/2026.
//

import Foundation
import ReerCodable

@Codable struct SyncMutation: Equatable {
    static let maxSafeInteger: Int64 = 9_007_199_254_740_991

    enum Kind: String, Codable {
        case plugin, browsableplugin, collection, savedManga, progress, readingTime
    }
    enum Action: String, Codable { case upsert, add, delete, clear }

    struct PluginKey: Codable, Equatable { var pluginId: String }

    struct CollectionKey: Codable, Equatable { var id: String }

    struct MangaKey: Codable, Hashable {
        var pluginId: String
        var mangaId: String
    }

    struct ReadingTimeKey: Codable, Hashable {
        var pluginId: String
        var mangaId: String
        var hour: Int
    }

    struct PluginPayload: Codable, Equatable {
        var url: String
        var type: String
    }

    struct BrowsablePluginPayload: Codable, Equatable {
        var data: String
        var type: String
    }

    struct CollectionPayload: Codable, Equatable {
        var name: String?
        var icon: String?
        var color: String?
        var isPrivate: Bool?
        var order: Int
    }

    struct SavedMangaPayload: Codable, Equatable {
        struct LatestChapter: Codable, Equatable {
            var id: String
            var title: String?
            var locked: Bool?
        }

        var updates: Bool
        var updatesDatetime: Int64
        var latestChapter: LatestChapter
        var collectionId: String?
    }

    @Codable struct ProgressPayload: Equatable {
        var chapterId: String
        @CustomCoding<String?>(encode: { encoder, title in
            try encoder.set(title.map { AnyCodable($0) } ?? .null, forKey: "chapterTitle")
        }) var chapterTitle: String?
        var chapterIndex: Int
        var chapterCount: Int
        var page: Int
        var pageCount: Int
        var recordedDatetime: Int64
    }

    struct ReadingTimePayload: Codable, Equatable { var duration: Int }

    @Decodable enum Entry: Equatable {
        @CodingCase(match: .string("plugin", at: "type")) case plugin(
            key: PluginKey, payload: PluginPayload?)

        @CodingCase(match: .string("browsableplugin", at: "type")) case browsableplugin(
            key: PluginKey, payload: BrowsablePluginPayload?)

        @CodingCase(match: .string("collection", at: "type")) case collection(
            key: CollectionKey, payload: CollectionPayload?)

        @CodingCase(match: .string("savedManga", at: "type")) case savedManga(
            key: MangaKey, payload: SavedMangaPayload?)

        @CodingCase(match: .string("progress", at: "type")) case progress(
            key: MangaKey?, payload: ProgressPayload?)

        @CodingCase(match: .string("readingTime", at: "type")) case readingTime(
            key: ReadingTimeKey?, payload: ReadingTimePayload?)
    }

    var operationId: String?
    var action: Action
    var datetime: Int64

    // Flatten the typed entry and omit nil key/payload fields on deletes and clears.
    // ReerCodable's enum encoder writes nil associated values as null.
    @CustomCoding<Entry>(
        decode: { try Entry(from: $0) },
        encode: { encoder, entry in
            switch entry { case .plugin(let key, let payload):
                try encoder.set("plugin", forKey: "type")
                try encoder.set(key, forKey: "key")
                try encoder.set(payload, forKey: "payload")
                case .browsableplugin(let key, let payload):
                    try encoder.set("browsableplugin", forKey: "type")
                    try encoder.set(key, forKey: "key")
                    try encoder.set(payload, forKey: "payload")
                case .collection(let key, let payload):
                    try encoder.set("collection", forKey: "type")
                    try encoder.set(key, forKey: "key")
                    try encoder.set(payload, forKey: "payload")
                case .savedManga(let key, let payload):
                    try encoder.set("savedManga", forKey: "type")
                    try encoder.set(key, forKey: "key")
                    try encoder.set(payload, forKey: "payload")
                case .progress(let key, let payload):
                    try encoder.set("progress", forKey: "type")
                    try encoder.set(key, forKey: "key")
                    try encoder.set(payload, forKey: "payload")
                case .readingTime(let key, let payload):
                    try encoder.set("readingTime", forKey: "type")
                    try encoder.set(key, forKey: "key")
                    try encoder.set(payload, forKey: "payload")
            }
        }) var entry: Entry

    init(entry: Entry, action: Action = .upsert, date: Date = Date()) {
        operationId = UUID().uuidString
        self.entry = entry
        self.action = action
        datetime = Self.milliseconds(date)
    }

    init(collection: CollectionModel) {
        self.init(
            entry: .collection(
                key: .init(id: collection.id),
                payload: .init(
                    name: collection.name, icon: collection.icon, color: collection.color,
                    isPrivate: collection.isPrivate, order: collection.order)),
            date: collection.datetime)
    }

    init?(savedManga: SavedMangaModel) {
        guard let chapter = savedManga.latestChapter else { return nil }
        self.init(
            entry: .savedManga(
                key: .init(pluginId: savedManga.pluginId, mangaId: savedManga.mangaId),
                payload: .init(
                    updates: savedManga.updates,
                    updatesDatetime: Self.milliseconds(savedManga.updatesDatetime),
                    latestChapter: .init(
                        id: chapter.id, title: chapter.title, locked: chapter.locked),
                    collectionId: savedManga.collectionId)), date: savedManga.datetime)
    }

    @MainActor init?(plugin: Plugin, browsable: Bool = false) {
        guard plugin.supports(.urlEncoding), let type = plugin.syncType else { return nil }
        let key = PluginKey(pluginId: plugin.id)
        let url = plugin.encodeURL()
        self.init(
            entry: browsable
                ? .browsableplugin(key: key, payload: .init(data: url, type: type))
                : .plugin(key: key, payload: .init(url: url, type: type)))
    }

    init(progress: ProgressModel) {
        self.init(
            entry: .progress(
                key: .init(pluginId: progress.pluginId, mangaId: progress.mangaId),
                payload: .init(
                    chapterId: progress.chapterId, chapterTitle: progress.chapterTitle,
                    chapterIndex: progress.chapterIndex, chapterCount: progress.chapterCount,
                    page: progress.page, pageCount: progress.pageCount,
                    recordedDatetime: Self.milliseconds(progress.recordedDatetime))),
            date: progress.datetime)
    }

    init(readingTime: ReadingTimeModel, action: Action = .upsert) {
        self.init(
            entry: .readingTime(
                key: .init(
                    pluginId: readingTime.pluginId, mangaId: readingTime.mangaId,
                    hour: readingTime.hour), payload: .init(duration: readingTime.duration)),
            action: action, date: readingTime.datetime)
    }

    static func milliseconds(_ date: Date) -> Int64 {
        // Rounding keeps a downloaded millisecond unchanged after conversion through Date.
        Int64((date.timeIntervalSince1970 * 1000).rounded())
    }

    static func date(_ milliseconds: Int64) -> Date {
        Date(timeIntervalSince1970: Double(milliseconds) / 1000)
    }

    var date: Date { Self.date(datetime) }

    var type: Kind {
        switch entry { case .plugin: return .plugin case .browsableplugin: return .browsableplugin
            case .collection: return .collection
            case .savedManga: return .savedManga
            case .progress: return .progress
            case .readingTime: return .readingTime
        }
    }

    var pluginId: String? {
        switch entry { case .plugin(let key, _), .browsableplugin(let key, _): return key.pluginId
            case .collection: return nil
            case .savedManga(let key, _): return key.pluginId
            case .progress(let key, _): return key?.pluginId
            case .readingTime(let key, _): return key?.pluginId
        }
    }

    var itemId: String? {
        switch entry { case .plugin, .browsableplugin: return nil case .collection(let key, _):
            return key.id
            case .savedManga(let key, _): return key.mangaId
            case .progress(let key, _): return key?.mangaId
            case .readingTime(let key, _): return key.map { "\($0.hour):\($0.mangaId)" }
        }
    }

    func wins(over datetime: Int64, action: Action = .upsert) -> Bool {
        self.datetime > datetime
            || (self.datetime == datetime && (self.action == .delete || action == .add)
                && action != .delete)
    }

    func wins(over other: SyncMutation) -> Bool { wins(over: other.datetime, action: other.action) }

    var isValid: Bool {
        guard (0...Self.maxSafeInteger).contains(datetime) else { return false }
        switch entry { case .plugin(let key, let payload):
            guard !key.pluginId.isEmpty else { return false }
            return action == .delete
                ? payload == nil
                : action == .upsert && payload?.url.isEmpty == false
                    && (payload?.type.utf16.count ?? 65) <= 64
                    && (payload?.url.utf16.count ?? 16385) <= 16384

            case .browsableplugin(let key, let payload):
                guard !key.pluginId.isEmpty else { return false }
                if action == .delete { return payload == nil }
                guard action == .upsert, let payload else { return false }
                return payload.type.utf16.count <= 64 && payload.data.utf16.count <= 16384

            case .collection(let key, let payload):
                guard !key.id.isEmpty, key.id.utf16.count <= 512 else { return false }
                if action == .delete { return payload == nil }
                guard action == .upsert, let payload else { return false }
                return (payload.name?.utf16.count ?? 0) <= 1024
                    && (payload.icon?.utf16.count ?? 0) <= 16384
                    && (payload.color?.utf16.count ?? 0) <= 64
                    && (0...Self.maxSafeInteger).contains(Int64(payload.order))

            case .savedManga(let key, let payload):
                guard !key.pluginId.isEmpty, !key.mangaId.isEmpty else { return false }
                if action == .delete { return payload == nil }
                guard action == .upsert, let payload else { return false }
                let validCollectionId =
                    payload.collectionId.map { !$0.isEmpty && $0.utf16.count <= 512 } ?? true
                return (0...Self.maxSafeInteger).contains(payload.updatesDatetime)
                    && !payload.latestChapter.id.isEmpty
                    && (payload.latestChapter.title?.utf16.count ?? 0) <= 1024 && validCollectionId

            case .progress(let key, let payload):
                if action == .clear { return key == nil && payload == nil }
                guard let key, !key.pluginId.isEmpty, !key.mangaId.isEmpty else { return false }
                if action == .delete { return payload == nil }
                guard action == .upsert, let payload else { return false }
                return !payload.chapterId.isEmpty && payload.chapterIndex >= 0
                    && payload.chapterCount >= 0 && payload.page >= 0 && payload.pageCount >= 0
                    && (0...Self.maxSafeInteger).contains(payload.recordedDatetime)
                    && (payload.chapterTitle?.utf16.count ?? 0) <= 1024

            case .readingTime(let key, let payload):
                if action == .clear { return key == nil && payload == nil }
                guard let key, !key.pluginId.isEmpty, key.pluginId.utf16.count <= 512,
                    !key.mangaId.isEmpty, key.mangaId.utf16.count <= 512,
                    (0...Self.maxSafeInteger).contains(Int64(key.hour))
                else { return false }
                if action == .delete { return payload == nil }
                guard action == .upsert || action == .add, let payload else { return false }
                return (0...Self.maxSafeInteger).contains(Int64(payload.duration))
        }
    }
}
