//
//  PluginWrapper.swift
//  mankai
//
//  Created by Travis XU on 16/2/2026.
//

import Foundation
import GRDB
import SwiftUI

enum CacheDirectory {
    static let regular = "regular"
    static let index = "index"
}

private enum CacheMethod: String {
    case getSuggestion
    case search
    case getList
    case getDetailedManga
    case getChapter
}

class PluginWrapper: Plugin {
    private let plugin: Plugin
    private let cache: PluginCache?
    private let requestCooldown: PluginCooldown?

    private var configurablePlugin: any Configurable {
        guard let configurablePlugin = plugin as? any Configurable else {
            preconditionFailure("Configurable wrapper requires a configurable plugin")
        }
        return configurablePlugin
    }

    static func wrapping(_ plugin: Plugin) -> Plugin {
        let cooldown = plugin.cooldown
        let cachesRequests = plugin.typeCapabilities.contains(.cache)
        guard cooldown != nil || cachesRequests else { return plugin }

        if let editable = plugin as? any Editable {
            if plugin is any Configurable {
                return ConfigurableEditablePluginWrapper(
                    plugin: editable, cachesRequests: cachesRequests, cooldown: cooldown)
            }
            return EditablePluginWrapper(
                plugin: editable, cachesRequests: cachesRequests, cooldown: cooldown)
        }

        if plugin is any Configurable {
            return ConfigurablePluginWrapper(
                plugin: plugin, cachesRequests: cachesRequests, cooldown: cooldown)
        }

        return PluginWrapper(plugin: plugin, cachesRequests: cachesRequests, cooldown: cooldown)
    }

    fileprivate init(plugin: Plugin, cachesRequests: Bool, cooldown: Cooldown?) {
        self.plugin = plugin
        cache = cachesRequests ? PluginCache() : nil
        requestCooldown = cooldown.map { PluginCooldown($0, pluginID: plugin.id) }
        super.init()
    }

    // MARK: - Metadata Delegation

    override var id: String { plugin.id }

    override var name: String? { plugin.name }

    override var typeName: String? { plugin.typeName }

    override var version: String? { plugin.version }

    override var tags: [String] { plugin.tags }

    override var description: String? { plugin.description }

    override var authors: [String] { plugin.authors }

    override var repository: String? { plugin.repository }

    override var icon: String? { plugin.icon }

    override var color: Color { plugin.color }

    override var homePage: String? { plugin.homePage }

    override var availableGenres: [SourceGenre] { plugin.availableGenres }

    override var availableSorts: [SourceSort] { plugin.availableSorts }

    var configs: [Config] { configurablePlugin.configs }

    override var cooldown: Cooldown? { plugin.cooldown }

    override var capabilities: [PluginCapability] { plugin.capabilities }

    override var typeCapabilities: [PluginTypeCapability] { plugin.typeCapabilities }

    override var syncType: String? { plugin.syncType }

    override func encodeURL() -> String { plugin.encodeURL() }

    override var underlyingPlugin: Plugin { plugin.underlyingPlugin }

    // MARK: - Configs Delegation

    func getConfig(_ key: String) -> Any { configurablePlugin.getConfig(key) }

    func setConfig(key: String, value: Any) throws {
        defer { objectWillChange.send() }
        try configurablePlugin.setConfig(key: key, value: value)
    }

    func resetConfigs() throws {
        defer { objectWillChange.send() }
        try configurablePlugin.resetConfigs()
    }

    override func savePlugin(db: Database? = nil, datetime: Date? = nil) throws {
        try plugin.savePlugin(db: db, datetime: datetime)
    }

    override func deletePlugin(db: Database? = nil) throws { try plugin.deletePlugin(db: db) }

    func clearMemoryCache() {
        guard let cache else { return }
        cache.clear()
        objectWillChange.send()
    }

    // MARK: - Requests

    private func cached<Value: Sendable>(
        _ method: CacheMethod, parameters: [String],
        load: @escaping @MainActor @Sendable () async throws -> Value
    ) async throws -> Value {
        guard let cache else { return try await load() }

        let encodedParameters = parameters.map {
            $0.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? $0
        }
        let key = "\(id)+\(method.rawValue)+\(encodedParameters.joined(separator: "+"))"
        return try await cache.value(for: key, load: load)
    }

    override func isOnline() async throws -> Bool {
        try await requestCooldown?.wait(before: "isOnline")
        return try await plugin.isOnline()
    }

    override func getSuggestions(_ query: String) async throws -> [String] {
        try await cached(.getSuggestion, parameters: [query]) {
            try await self.requestCooldown?.wait(before: "getSuggestions")
            return try await self.plugin.getSuggestions(query)
        }
    }

    override func search(
        _ query: String, page: UInt, genre: SourceGenre, status: SourceStatusFilter?,
        isAuthor: Bool, sortBy: SourceSort
    ) async throws -> [Manga] {
        try await cached(
            .search,
            parameters: [
                query, String(page), genre.value ?? "", status.map { String($0.rawValue) } ?? "",
                String(isAuthor), genre.customValue.map { "custom:" + $0 } ?? "",
                sortBy.value ?? "", sortBy.customValue ?? ""
            ]
        ) {
            try await self.requestCooldown?.wait(before: "search")
            return try await self.plugin.search(
                query, page: page, genre: genre, status: status, isAuthor: isAuthor, sortBy: sortBy)
        }
    }

    override func getList(
        page: UInt, genre: SourceGenre, status: SourceStatusFilter?, sortBy: SourceSort
    ) async throws -> [Manga] {
        try await cached(
            .getList,
            parameters: [
                String(page), genre.value ?? "", status.map { String($0.rawValue) } ?? "",
                genre.customValue.map { "custom:" + $0 } ?? "", sortBy.value ?? "",
                sortBy.customValue ?? ""
            ]
        ) {
            try await self.requestCooldown?.wait(before: "getList")
            return try await self.plugin.getList(
                page: page, genre: genre, status: status, sortBy: sortBy)
        }
    }

    override func getMangas(_ ids: [String]) async throws -> [Manga] {
        try await requestCooldown?.wait(before: "getMangas")
        return try await plugin.getMangas(ids)
    }

    override func getMangaUpdates(_ mangas: [MangaUpdateRequest]) async throws
        -> [MangaUpdateResponse]
    {
        try await requestCooldown?.wait(before: "getMangaUpdates")
        return try await plugin.getMangaUpdates(mangas)
    }

    override func getDetailedManga(_ id: String) async throws -> DetailedManga {
        try await cached(.getDetailedManga, parameters: [id]) {
            try await self.requestCooldown?.wait(before: "getDetailedManga")
            return try await self.plugin.getDetailedManga(id)
        }
    }

    override func getChapter(manga: DetailedManga, chapter: Chapter) async throws -> [ChapterImage]
    {
        try await cached(.getChapter, parameters: [manga.id, chapter.id]) {
            try await self.getUncachedChapter(manga: manga, chapter: chapter)
        }
    }

    /// Loads a fresh manifest while honoring the source's cooldown.
    func getUncachedChapter(manga: DetailedManga, chapter: Chapter) async throws -> [ChapterImage] {
        try await requestCooldown?.wait(before: "getChapter")
        return try await plugin.getChapter(manga: manga, chapter: chapter)
    }

    override func getImage(_ image: ChapterImage) async throws -> Data {
        guard cache != nil else { return try await getUncachedImage(image) }
        let key = image.identifier
        Logger.cacheWrapper.debug("Checking disk cache for image key: \(key)")
        return try await ImageCacheManager.shared.image(for: key, pluginID: id) {
            try await self.getUncachedImage(image)
        }
    }

    /// Loads an image directly while honoring the source's cooldown and concurrency limit.
    func getUncachedImage(_ image: ChapterImage) async throws -> Data {
        guard let requestCooldown else { return try await plugin.getImage(image) }
        return try await requestCooldown.loadImage { try await self.plugin.getImage(image) }
    }
}

@MainActor private final class PluginCache {
    private final class CachedValue: Sendable {
        let value: any Sendable

        init(_ value: any Sendable) { self.value = value }
    }

    private let cache = NSCache<NSString, CachedValue>()
    private let requests = AsyncLoadRegistry<CachedValue>()
    private var itemCountObserver: NSObjectProtocol?

    init() {
        updateItemCount()
        itemCountObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: nil
        ) { [weak self] _ in Task { @MainActor [weak self] in self?.updateItemCount() } }
    }

    isolated deinit {
        if let itemCountObserver { NotificationCenter.default.removeObserver(itemCountObserver) }
    }

    private func updateItemCount() {
        let count = UserDefaults.standard.integer(
            forKey: SettingsKey.inMemoryCacheItemCount.rawValue)
        let limit = count > 0 ? count : SettingsDefaults.inMemoryCacheItemCount
        if cache.countLimit != limit { cache.countLimit = limit }
    }

    func value<Value: Sendable>(
        for key: String, load: @escaping @MainActor @Sendable () async throws -> Value
    ) async throws -> Value {
        if let cached = cache.object(forKey: key as NSString)?.value as? Value {
            Logger.cacheWrapper.debug("Cache hit for key: \(key)")
            return cached
        }
        Logger.cacheWrapper.debug("Cache miss for key: \(key)")

        let result = try await requests.value(for: key) { @MainActor [self] in
            if let cached = cache.object(forKey: key as NSString) { return cached }

            let result = CachedValue(try await load())
            cache.setObject(result, forKey: key as NSString)
            return result
        }

        guard let value = result.value as? Value else {
            preconditionFailure("Cached request type mismatch for key: \(key)")
        }
        return value
    }

    func clear() {
        Logger.cacheWrapper.info("Clearing all in-memory cache")
        cache.removeAllObjects()
    }
}

private final class ConfigurablePluginWrapper: PluginWrapper, Configurable {}

private class EditablePluginWrapper: PluginWrapper, Editable {
    private let editablePlugin: any Editable

    init(plugin: any Editable, cachesRequests: Bool, cooldown: Cooldown?) {
        editablePlugin = plugin
        super.init(plugin: plugin, cachesRequests: cachesRequests, cooldown: cooldown)
    }

    func upsertManga(_ manga: EditableManga) async throws -> String {
        let id = try await editablePlugin.upsertManga(manga)
        clearMemoryCache()
        return id
    }

    func deleteManga(_ mangaId: String) async throws {
        try await editablePlugin.deleteManga(mangaId)
        clearMemoryCache()
    }

    func upsertCover(mangaId: String, image: Data) async throws {
        try await editablePlugin.upsertCover(mangaId: mangaId, image: image)
        clearMemoryCache()
    }

    func upsertChapterGroup(_ group: EditableChapterGroup) async throws -> String {
        let id = try await editablePlugin.upsertChapterGroup(group)
        clearMemoryCache()
        return id
    }

    func deleteChapterGroup(id: String) async throws {
        try await editablePlugin.deleteChapterGroup(id: id)
        clearMemoryCache()
    }

    func getChapters(groupId: String) async throws -> [Chapter] {
        try await editablePlugin.getChapters(groupId: groupId)
    }

    func upsertChapter(_ chapter: EditableChapter) async throws -> String {
        let id = try await editablePlugin.upsertChapter(chapter)
        clearMemoryCache()
        return id
    }

    func deleteChapter(id: String) async throws {
        try await editablePlugin.deleteChapter(id: id)
        clearMemoryCache()
    }

    func arrangeChapterOrder(ids: [String]) async throws {
        try await editablePlugin.arrangeChapterOrder(ids: ids)
        clearMemoryCache()
    }

    func addImages(chapterId: String, images: [Data]) async throws {
        try await editablePlugin.addImages(chapterId: chapterId, images: images)
        clearMemoryCache()
    }

    func deleteImages(ids: [String]) async throws {
        try await editablePlugin.deleteImages(ids: ids)
        clearMemoryCache()
    }

    func arrangeImageOrder(ids: [String]) async throws {
        try await editablePlugin.arrangeImageOrder(ids: ids)
        clearMemoryCache()
    }
}

private final class ConfigurableEditablePluginWrapper: EditablePluginWrapper, Configurable {}
