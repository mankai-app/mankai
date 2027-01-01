//
//  Plugin.swift
//  mankai
//
//  Created by Travis XU on 21/6/2025.
//

import Foundation
import GRDB
import SwiftUI

/// The fallback icon shown for a plugin type or instance.
enum PluginIcon {
    case system(String)
    case asset(String)
    case text(String)
    case folder(String)
}

enum PluginStyle {
    static let palette: [Color] = [
        .red, .orange, .yellow, .green, .mint, .teal, .cyan, .blue, .indigo, .purple, .pink, .brown
    ]

    static func color(for id: String) -> Color {
        var hash: UInt64 = 5381
        for byte in id.utf8 { hash = (hash &<< 5) &+ hash &+ UInt64(byte) }
        let index = Int(hash % UInt64(palette.count))
        return palette[index]
    }
}

struct Cooldown: Codable {
    var `default`: Int?
    var getImage: Int?
    var getImageConcurrency: Int?
}

/// Operations and options supported by a plugin instance.
/// List and search options are opt-in and require `list` or `search`, respectively.
enum PluginCapability: String, Codable, CaseIterable {
    /// Checks source availability with `isOnline()`.
    case onlineCheck

    /// Provides query suggestions with `getSuggestions(_:)`.
    case suggestions

    // MARK: - List

    /// Lists manga with `getList(page:filters:)`.
    case list

    // MARK: - Search

    /// Searches manga with `search(_:page:filters:)`.
    case search

    // MARK: - Manga and Reading

    /// Retrieves full manga details with `getDetailedManga(_:)`.
    case mangaDetails

    /// Retrieves manga in batches with `getMangas(_:)` and supplies the default update check.
    case batchMangas

    /// Checks for manga updates with `getMangaUpdates(_:)`.
    case mangaUpdates

    /// Retrieves chapter pages with `getChapter(manga:chapter:)`.
    case chapter

    /// Retrieves page image data with `getImage(_:)`.
    case image

    // MARK: - Sync

    /// Exports source configuration with `encodeURL()`.
    /// Requires a stable `syncType` and transactional saves and deletes through `savePlugin(db:datetime:)` and `deletePlugin(db:)`.
    case urlEncoding

    /// Enables synchronization of saved manga and reading progress.
    case sync

    // MARK: - Defaults

    /// Basic source operations assumed when capability metadata is absent.
    static let defaultCapabilities: [PluginCapability] = [
        .onlineCheck, .suggestions, .list, .search, .mangaDetails, .batchMangas, .chapter, .image
    ]
}

/// Behaviors supplied by a plugin type, separate from its instance capabilities.
enum PluginTypeCapability: String, Codable, CaseIterable {
    /// Requires `decodeURL(_:sourceId:)`, `loadStoredURL(_:in:)`, `loadStoredDatetime(_:in:)`,
    /// and `deleteStoredPlugin(_:in:)`.
    /// Decoded instances must support `savePlugin(db:datetime:)` within the caller's sync transaction.
    case urlDecoding

    /// Caches responses from supported operations, requires no additional plugin methods.
    case cache

    /// Enables whole-file downloads through `Browsable` or offline chapter downloads.
    /// Chapter downloads require `PluginCapability.chapter` and `PluginCapability.image`.
    case download
}

@MainActor class Plugin: Identifiable, ObservableObject {
    init() {}

    /// Capabilities available before an instance has been loaded or decoded.
    class var typeCapabilities: [PluginTypeCapability] { [.download] }

    /// Stable type identifier carried in portable sync payloads.
    class var syncType: String? { nil }

    /// The localized name of this plugin type, when available.
    class var typeName: String? { nil }

    /// The default icon and background supplied by this plugin type.
    class var defaultIcon: PluginIcon { .system("puzzlepiece.extension.fill") }

    class var defaultColor: Color { .gray }

    var syncType: String? { type(of: self).syncType }

    /// Restores the saved instances owned by this plugin type.
    /// Required for registered plugin types, independent of capabilities.
    class func loadPlugins() -> [Plugin] { [] }

    /// Reads the saved portable URL within the caller's database transaction.
    /// Required by `PluginTypeCapability.urlDecoding` to compare saved URLs before syncing changes.
    class func loadStoredURL(_ id: String, in db: Database) throws -> String? { nil }

    /// Reads the saved sync timestamp within the caller's database transaction.
    /// Required by `PluginTypeCapability.urlDecoding` for local sync conflict checks.
    nonisolated class func loadStoredDatetime(_ id: String, in db: Database) throws -> Date? { nil }

    /// Deletes only this type's saved configuration within the caller's transaction.
    /// Required by `PluginTypeCapability.urlDecoding` for synced replacements and deletions.
    class func deleteStoredPlugin(_ id: String, in db: Database) throws {}

    /// Decodes a supported URL, or returns `nil` when this type does not recognize it.
    /// Required by `PluginTypeCapability.urlDecoding`.
    class func decodeURL(_ url: String, sourceId: String? = nil) async -> Plugin? { nil }

    var underlyingPlugin: Plugin { self }

    var interactiveSignIn: (any Plugin & PluginSignIn)? {
        underlyingPlugin as? any Plugin & PluginSignIn
    }

    // MARK: - Metadata

    /// The unique identifier of the plugin.
    /// Required for all registered plugins, independent of capabilities.
    /// - Returns: A unique string identifier.
    var id: String { fatalError("Not Implemented") }

    var name: String? { nil }

    var typeName: String? { type(of: self).typeName }

    var version: String? { nil }

    var tags: [String] { typeName.map { [$0] } ?? [] }

    var description: String? { nil }

    var authors: [String] { [] }

    var repository: String? { nil }

    var icon: String? { nil }

    var color: Color { PluginStyle.color(for: id) }

    var homePage: String? { nil }

    /// Filters advertised for `getList(page:filters:)`.
    var listFilters: [Filter] { [] }

    /// Filters advertised for `search(_:page:filters:)`.
    var searchFilters: [Filter] { [] }

    var cooldown: Cooldown? { nil }

    /// Operations and options supported by this plugin instance.
    /// Sources without capability metadata use `PluginCapability.defaultCapabilities`.
    /// Advertise supported list and search options explicitly.
    var capabilities: [PluginCapability] { PluginCapability.defaultCapabilities }

    /// Type capabilities exposed by this instance, including through wrappers.
    var typeCapabilities: [PluginTypeCapability] { type(of: self).typeCapabilities }

    /// Encodes this plugin and its portable configuration.
    /// Required by `PluginCapability.urlEncoding`, callers must check that capability first.
    func encodeURL() -> String { fatalError("Not Implemented") }

    // MARK: - Abstract Methods

    /// Saves the plugin configuration or state.
    /// Required for all registered plugins, independent of capabilities, built-in plugins may do nothing.
    /// When a database is supplied, save directly without opening another database transaction.
    /// - Parameters:
    ///   - db: The caller's database transaction, or `nil` to use the application database.
    ///   - datetime: The sync timestamp to persist, or `nil` to preserve the stored timestamp.
    /// - Throws: An error if saving fails.
    func savePlugin(db: Database? = nil, datetime: Date? = nil) throws {
        fatalError("Not Implemented")
    }

    /// Deletes the plugin and cleans up resources.
    /// Required for all registered plugins, independent of capabilities, built-in plugins may do nothing.
    /// When a database is supplied, delete directly without opening another database transaction.
    /// - Parameter db: The caller's database transaction, or `nil` to use the application database.
    /// - Throws: An error if deletion fails.
    func deletePlugin(db: Database? = nil) throws { fatalError("Not Implemented") }

    /// Checks if the plugin is currently online and reachable.
    /// Required by `PluginCapability.onlineCheck`.
    /// - Returns: `true` if online, `false` otherwise.
    /// - Throws: An error if the check fails.
    func isOnline() async throws -> Bool { fatalError("Not Implemented") }

    /// Gets search suggestions based on a query.
    /// Required by `PluginCapability.suggestions`.
    /// - Parameter query: The search query string.
    /// - Returns: A list of suggested search terms.
    /// - Throws: An error if the request fails.
    func getSuggestions(_: String) async throws -> [String] { fatalError("Not Implemented") }

    /// Searches for manga using the requested filters.
    /// Required by `PluginCapability.search`.
    /// - Parameters:
    ///   - query: The search query string.
    ///   - page: The page number for pagination.
    ///   - filters: Filter values matching `searchFilters`.
    /// - Returns: A list of `Manga` objects matching the query.
    /// - Throws: An error if the search fails.
    func search(_: String, page _: UInt, filters _: [FilterValue] = []) async throws -> [Manga] {
        fatalError("Not Implemented")
    }

    /// Retrieves a list of manga using the requested filters.
    /// Required by `PluginCapability.list`.
    /// - Parameters:
    ///   - page: The page number for pagination.
    ///   - filters: Filter values matching `listFilters`.
    /// - Returns: A list of `Manga` objects.
    /// - Throws: An error if the request fails.
    func getList(page _: UInt, filters _: [FilterValue] = []) async throws -> [Manga] {
        fatalError("Not Implemented")
    }

    /// Retrieves details for multiple mangas by their IDs.
    /// Required by `PluginCapability.batchMangas` and used by the default `getMangaUpdates(_:)`.
    /// - Parameter ids: A list of manga IDs.
    /// - Returns: A list of `Manga` objects.
    /// - Throws: An error if the request fails.
    func getMangas(_: [String]) async throws -> [Manga] { fatalError("Not Implemented") }

    /// Retrieves whether each manga should be marked as updated along with optional current metadata.
    /// Called for `PluginCapability.mangaUpdates` or the `batchMangas` update fallback.
    /// The default implementation delegates to `getMangas(_:)`.
    /// Plugins advertising `mangaUpdates` without `batchMangas` must override this method.
    /// - Parameter mangas: Manga IDs paired with their last known latest chapters.
    /// - Returns: Update results pairing each manga ID with its `updates` flag and optional `Manga` data.
    /// - Throws: An error if the request fails.
    func getMangaUpdates(_ mangas: [MangaUpdateRequest]) async throws -> [MangaUpdateResponse] {
        let requests = Dictionary(uniqueKeysWithValues: mangas.map { ($0.id, $0) })
        return try await getMangas(mangas.map(\.id))
            .map { manga in
                guard let request = requests[manga.id] else {
                    return MangaUpdateResponse(id: manga.id, updates: false, manga: manga)
                }

                let hasUpdates: Bool
                let progressUpdate: MangaUpdateResponse.Progress?
                if let latestChapter = manga.latestChapter,
                    latestChapter.id != request.latestChapter.id
                {
                    hasUpdates = true
                    progressUpdate = Self.estimateProgressUpdate(
                        for: request, latestChapter: latestChapter)
                } else {
                    hasUpdates = false
                    progressUpdate = nil
                }

                return MangaUpdateResponse(
                    id: manga.id, updates: hasUpdates, manga: manga, progress: progressUpdate)
            }
    }

    private static func estimateProgressUpdate(
        for request: MangaUpdateRequest, latestChapter: Chapter
    ) -> MangaUpdateResponse.Progress? {
        guard let progress = request.progress, progress.chapterCount > 0,
            let oldLatest = request.latestChapter.title?.parsedChapterNumber,
            let newLatest = latestChapter.title?.parsedChapterNumber,
            oldLatest.isVolume == newLatest.isVolume
        else { return nil }

        let delta = newLatest.number - oldLatest.number
        guard delta > 0 else { return nil }

        if let progressParsed = progress.chapterTitle?.parsedChapterNumber {
            guard progressParsed.isVolume == oldLatest.isVolume,
                oldLatest.number >= progressParsed.number
            else { return nil }

            let expectedRemaining = Double(
                max(progress.chapterCount - 1 - progress.chapterIndex, 0))
            let titleRemaining = oldLatest.number - progressParsed.number
            guard abs(titleRemaining - expectedRemaining) <= max(3.0, expectedRemaining * 0.25)
            else { return nil }
        } else if progress.chapterId == request.latestChapter.id {
            guard progress.chapterIndex == progress.chapterCount - 1 else { return nil }
        } else {
            let expectedCount = Double(progress.chapterCount)
            guard abs(oldLatest.number - expectedCount) <= max(3.0, expectedCount * 0.25) else {
                return nil
            }
        }

        let addedChapters = max(1, Int((delta - 1e-9).rounded(.up)))
        guard addedChapters <= max(50, progress.chapterCount) else { return nil }

        return MangaUpdateResponse.Progress(chapterCount: progress.chapterCount + addedChapters)
    }

    /// Retrieves detailed information for a specific manga.
    /// Required by `PluginCapability.mangaDetails`.
    /// - Parameter id: The ID of the manga.
    /// - Returns: A `DetailedManga` object.
    /// - Throws: An error if the request fails.
    func getDetailedManga(_: String) async throws -> DetailedManga { fatalError("Not Implemented") }

    /// Retrieves the images for a specific chapter in reading order.
    /// Each image must have a unique identifier within the chapter.
    /// Required by `PluginCapability.chapter` and used for `PluginTypeCapability.download`.
    /// - Parameters:
    ///   - manga: The manga containing the chapter.
    ///   - chapter: The chapter to retrieve images for.
    /// - Returns: Images with a required URL and optional ID and metadata.
    /// - Throws: An error if the request fails.
    func getChapter(manga _: DetailedManga, chapter _: Chapter) async throws -> [ChapterImage] {
        fatalError("Not Implemented")
    }

    /// Retrieves image data, using the image identifier when the plugin supports caching.
    /// Required by `PluginCapability.image` and used for `PluginTypeCapability.download`.
    /// - Parameter image: The image to load.
    /// - Returns: The image data.
    /// - Throws: An error if the request fails.
    func getImage(_: ChapterImage) async throws -> Data { fatalError("Not Implemented") }
}

extension Plugin {
    var displayTags: [String] {
        var tags = self.tags
        if let version { tags.append("v\(version)") }
        if self is Editable, !tags.contains(String(localized: "editable")) {
            tags.append(String(localized: "editable"))
        }
        return tags
    }

    func configuredURL(_ url: String, values: [ConfigValue]) -> String? {
        guard var components = URLComponents(string: url) else { return nil }
        let keys = Set(values.map(\.key))
        var items = (components.queryItems ?? []).filter { !keys.contains($0.name) }
        items += values.sorted { $0.key < $1.key }
            .map { URLQueryItem(name: $0.key, value: $0.value.queryString) }
        components.queryItems = items.isEmpty ? nil : items
        return components.string
    }

    /// Returns whether the plugin advertises support for a capability.
    func supports(_ capability: PluginCapability) -> Bool { capabilities.contains(capability) }

    /// Whether this plugin can check saved manga for updates.
    /// Requires `mangaUpdates` or `batchMangas`, batch support uses the default update implementation.
    var supportsUpdates: Bool {
        capabilities.contains(.batchMangas) || capabilities.contains(.mangaUpdates)
    }

    /// Whether the source can resolve chapters and fetch their images.
    var supportsRemoteReading: Bool { supports(.chapter) && supports(.image) }

    /// Whether the source offers whole-file or offline chapter downloads.
    var supportsDownloads: Bool {
        typeCapabilities.contains(.download) && (self is any Browsable || supportsRemoteReading)
    }

    /// Whether the source supports the chapter download queue.
    var supportsChapterDownloads: Bool { supportsDownloads && !(self is any Browsable) }

    /// Retrieves one manga through `getMangas(_:)`, requires `PluginCapability.batchMangas`.
    func getManga(id: String) async throws -> Manga {
        let mangas = try await getMangas([id])

        if let manga = mangas.first {
            return manga
        } else {
            throw MankaiErrorCode.pluginMangaNotFound.makeError()
        }
    }
}

extension Config.Value {
    fileprivate var queryString: String {
        switch self { case .number(let value): String(value) case .boolean(let value): String(value)
            case .string(let value): value
            case .strings(let value):
                (try? String(decoding: JSONEncoder().encode(value), as: UTF8.self)) ?? "[]"
        }
    }
}
