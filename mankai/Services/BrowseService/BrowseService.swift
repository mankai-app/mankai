//
//  BrowseService.swift
//  mankai
//
//  Created by Travis XU on 13/7/2026.
//

import Foundation
import GRDB
import SwiftUI

struct Entity: Hashable {
    enum Kind: Hashable {
        case book(fileType: String)
        case directory
    }

    let path: String
    let displayName: String
    let name: String
    let type: Kind
    let fileSize: Int64?
    let modificationDate: Date?

    init(
        path: String, displayName: String, name: String, type: Kind, fileSize: Int64? = nil,
        modificationDate: Date? = nil
    ) {
        self.path = path
        self.displayName = displayName
        self.name = name
        self.type = type
        self.fileSize = fileSize
        self.modificationDate = modificationDate
    }

    /// Display name for a file after its manga metadata has been parsed.
    func displayName(using manga: DetailedManga?) -> String {
        guard case .book(_) = type, let manga else { return displayName }

        let allChapters = manga.chapters.flatMap(\.chapters)
        if allChapters.count == 1, let chapterTitle = allChapters.first?.title {
            return chapterTitle
        }
        return manga.title ?? displayName
    }
}

@MainActor protocol Browsable {
    /// An optional user-defined display name for the plugin.
    ///
    /// When `nil`, the plugin uses its backend-specific default name.
    var displayName: String? { get set }

    /// Returns the entities at the given path.
    func getEntities(path: String?) async throws -> [Entity]

    /// Parses a supported manga file at the given path.
    /// The optional callback reports file download progress, or `nil` when unavailable.
    func parseFile(path: String, fileType: String, progress: ParserFileProgress?) async throws
        -> DetailedManga

    /// Returns a downloadable file, or `nil` when unavailable.
    func parserFile(path: String) async throws -> ParserFile?
    func parserFile(mangaId: String) async throws -> ParserFile?

    /// Returns the absolute filesystem URL for the given relative path,
    /// if the plugin is backed by a local filesystem directory.
    /// Returns `nil` for non-filesystem plugins.
    /// - Parameter path: A path relative to the plugin's root, or `nil` for the root.
    func absoluteURL(for path: String?) -> URL?
}

extension Browsable {
    func parserFile(mangaId: String) async throws -> ParserFile? {
        try await parserFile(path: mangaId)
    }

    func parseFile(path: String, fileType: String) async throws -> DetailedManga {
        try await parseFile(path: path, fileType: fileType, progress: nil)
    }
}

/// A browsable source that can delete individual files.
@MainActor protocol FileDeletable { func deleteFile(path: String) async throws }

typealias BrowsablePlugin = Browsable & Plugin

@MainActor protocol LocalBrowsablePluginConvertible { func convertToLocalPlugin() }

enum BrowsePluginAddConflictResolution {
    case reject
    case overwrite
    case makeLocal
}

@MainActor final class BrowseService: ObservableObject {
    static let shared = BrowseService()

    /// Each type loads its saved instances, including the built-in folder.
    nonisolated private static let pluginTypes: [Plugin.Type] = [
        AppDirBrowsablePlugin.self, FsBrowsablePlugin.self, SmbBrowsablePlugin.self,
        FtpBrowsablePlugin.self, NfsBrowsablePlugin.self, WebDavBrowsablePlugin.self,
        OpdsBrowsablePlugin.self
    ]

    nonisolated static func storedDatetime(for id: String, in db: Database) throws -> Date? {
        try pluginTypes.compactMap { try $0.loadStoredDatetime(id, in: db) }.max()
    }

    private init() {
        Logger.browseService.debug("Initializing BrowseService")

        loadPlugins()
    }

    private var _plugins: [String: BrowsablePlugin] = [:]

    /// A list of all available plugins, with `AppDirBrowsablePlugin` always placed first.
    var plugins: [BrowsablePlugin] {
        let appDir = AppDirBrowsablePlugin.shared
        let others = _plugins.values.filter { $0.id != appDir.id }.sorted { $0.id < $1.id }
        return [appDir] + others
    }

    private func loadPlugins() {
        for pluginType in Self.pluginTypes {
            let plugins = pluginType.loadPlugins().compactMap { $0 as? BrowsablePlugin }
            Logger.browseService.info(
                "Loaded \(plugins.count) browsable plugins from \(pluginType)")
            for plugin in plugins { _plugins[plugin.id] = plugin }
        }
    }

    /// Retrieves a plugin by its identifier.
    /// - Parameter id: The unique identifier of the plugin.
    /// - Returns: The `BrowsablePlugin` instance if found, otherwise `nil`.
    func getPlugin(_ id: String) -> BrowsablePlugin? { return _plugins[id] }

    /// Reconstructs a downloaded folder configuration without contacting its server or requeueing it.
    func updatePlugin(data: String, type: String, pluginId: String, datetime: Date) async throws {
        let mutation = SyncMutation(
            entry: .browsableplugin(
                key: .init(pluginId: pluginId), payload: .init(data: data, type: type)),
            date: datetime)
        guard let appDb = DbService.shared.appDb else {
            throw MankaiErrorCode.syncInvalidResponse.makeError()
        }
        if let plugin = _plugins[pluginId] {
            guard plugin.supports(.urlEncoding) else {
                throw MankaiErrorCode.browseInvalidPlugin.makeError()
            }
            if plugin.syncType == type, plugin.encodeURL() == data {
                try update(plugin: plugin, mutation: mutation, replace: false)
                return
            }
        }
        let shouldApply = try await appDb.read { db in
            guard try SyncService.shouldApply(mutation, in: db) else { return false }
            if let current = try Self.storedDatetime(for: pluginId, in: db),
                !mutation.wins(over: SyncMutation.milliseconds(current))
            {
                return false
            }
            return true
        }
        guard shouldApply else { return }
        guard
            let pluginType = Self.pluginTypes.first(where: {
                $0.syncType == type && $0.typeCapabilities.contains(.urlDecoding)
            }),
            let plugin = await pluginType.decodeURL(data, sourceId: pluginId) as? BrowsablePlugin
        else { throw MankaiErrorCode.browseInvalidPlugin.makeError() }
        try Task.checkCancellation()
        try update(plugin: plugin, mutation: mutation)
    }

    private func update(plugin: BrowsablePlugin, mutation: SyncMutation, replace: Bool = true)
        throws
    {
        guard let appDb = DbService.shared.appDb else {
            throw MankaiErrorCode.syncInvalidResponse.makeError()
        }
        let updated = try appDb.write { db in
            guard try SyncService.shouldApply(mutation, in: db) else { return false }
            if let current = try Self.storedDatetime(for: plugin.id, in: db),
                !mutation.wins(over: SyncMutation.milliseconds(current))
            {
                return false
            }
            if replace { try deleteStoredPlugins(plugin.id, in: db) }
            try plugin.savePlugin(db: db, datetime: mutation.date)
            return true
        }
        if updated, replace {
            _plugins[plugin.id] = plugin
            objectWillChange.send()
        }
    }

    /// Remote deletions retain library, progress, and local filesystem folders.
    func deletePlugin(_ sourceId: String, datetime: Date) throws {
        if let plugin = _plugins[sourceId], !plugin.supports(.urlEncoding) { return }
        guard let appDb = DbService.shared.appDb else {
            throw MankaiErrorCode.syncInvalidResponse.makeError()
        }
        let mutation = SyncMutation(
            entry: .browsableplugin(key: .init(pluginId: sourceId), payload: nil), action: .delete,
            date: datetime)
        let deleted = try appDb.write { db in
            guard try SyncService.shouldApply(mutation, in: db) else { return false }
            if let current = try Self.storedDatetime(for: sourceId, in: db),
                !mutation.wins(over: SyncMutation.milliseconds(current))
            {
                return false
            }
            try deleteStoredPlugins(sourceId, in: db)
            return true
        }
        if deleted {
            _plugins[sourceId] = nil
            objectWillChange.send()
        }
    }

    private func deleteStoredPlugins(_ sourceId: String, in db: Database) throws {
        for pluginType in Self.pluginTypes where pluginType.typeCapabilities.contains(.urlDecoding)
        { try pluginType.deleteStoredPlugin(sourceId, in: db) }
    }

    /// Saves portable settings and their pending mutation in the same transaction.
    func savePlugin(_ plugin: BrowsablePlugin) throws { try savePlugin(plugin, date: Date()) }

    private func savePlugin(_ plugin: BrowsablePlugin, date: Date) throws {
        if plugin.supports(.urlEncoding), let type = plugin.syncType {
            try save(plugin: plugin, type: type, date: date)
            SyncService.shared.scheduleSync()
        } else {
            try plugin.savePlugin()
        }

        objectWillChange.send()
    }

    private func save(plugin: BrowsablePlugin, type: String, date: Date) throws {
        guard let appDb = DbService.shared.appDb else {
            throw MankaiErrorCode.syncInvalidResponse.makeError()
        }
        let url = plugin.encodeURL()
        try appDb.write { db in
            let storedURL = try Self.pluginTypes.first(where: { $0.syncType == type })?
                .loadStoredURL(plugin.id, in: db)
            let datetime: Date?
            if storedURL != url {
                datetime = try SyncService.enqueuePlugin(
                    id: plugin.id, url: url, type: type, browsable: true, date: date, in: db)
            } else {
                datetime = nil
            }
            try plugin.savePlugin(db: db, datetime: datetime)
        }
    }

    /// Adds a new plugin to the service.
    /// - Parameters:
    ///   - plugin: The `BrowsablePlugin` instance to add.
    ///   - conflictResolution: How to handle an existing plugin with the same identifier.
    /// - Throws: An error if saving the plugin fails.
    func addPlugin(
        _ plugin: BrowsablePlugin, conflictResolution: BrowsePluginAddConflictResolution = .reject
    ) throws {
        let originalPluginID = plugin.id
        let existingPlugin = _plugins[originalPluginID]
        var shouldOverwriteExisting = false

        if existingPlugin != nil {
            switch conflictResolution { case .reject:
                Logger.browseService.warning("Plugin ID already exists: \(plugin.id)")
                throw MankaiErrorCode.pluginDuplicateId.makeError(
                    messageOverride: String(localized: "duplicateShareIdMessageFormat"),
                    messageArguments: [plugin.id],
                    additionalUserInfo: [MankaiErrorUserInfoKey.pluginId: plugin.id])
                case .overwrite: shouldOverwriteExisting = true
                case .makeLocal:
                    guard let convertible = plugin as? LocalBrowsablePluginConvertible else {
                        throw MankaiErrorCode.browseInvalidPlugin.makeError()
                    }
                    convertible.convertToLocalPlugin()
            }
        }

        if plugin.id != originalPluginID, _plugins[plugin.id] != nil {
            Logger.browseService.warning("Local plugin ID already exists: \(plugin.id)")
            throw MankaiErrorCode.pluginDuplicateId.makeError(
                messageOverride: String(localized: "duplicateShareIdMessageFormat"),
                messageArguments: [plugin.id],
                additionalUserInfo: [MankaiErrorUserInfoKey.pluginId: plugin.id])
        }

        Logger.browseService.debug("Adding plugin: \(plugin.id)")
        do {
            var saveDate = Date()
            if shouldOverwriteExisting, let existingPlugin {
                if let appDb = DbService.shared.appDb,
                    let storedDatetime = try appDb.read({
                        try Self.storedDatetime(for: existingPlugin.id, in: $0)
                    })
                {
                    saveDate = max(
                        saveDate,
                        Date(
                            timeIntervalSince1970: Double(
                                SyncMutation.milliseconds(storedDatetime) + 1) / 1000))
                }
                try existingPlugin.deletePlugin()
            }
            try savePlugin(plugin, date: saveDate)
            _plugins[plugin.id] = plugin

            objectWillChange.send()

            Logger.browseService.info("Plugin added successfully: \(plugin.id)")
        } catch {
            if shouldOverwriteExisting, let existingPlugin {
                do { try savePlugin(existingPlugin) } catch {
                    Logger.browseService.error(
                        "Failed to restore overwritten plugin: \(originalPluginID)", error: error)
                }
            }
            Logger.browseService.error("Failed to save plugin: \(plugin.id)", error: error)
            throw error
        }
    }

    /// Removes a plugin from the service by its identifier.
    /// - Parameter id: The unique identifier of the plugin to remove.
    /// - Throws: An error if deleting the plugin fails.
    func removePlugin(_ id: String) throws {
        Logger.browseService.debug("Removing plugin: \(id)")
        if let plugin = _plugins[id] {
            do {
                if plugin.supports(.urlEncoding) {
                    guard let appDb = DbService.shared.appDb else {
                        throw MankaiErrorCode.syncInvalidResponse.makeError()
                    }
                    let mutation = SyncMutation(
                        entry: .browsableplugin(key: .init(pluginId: id), payload: nil),
                        action: .delete)
                    try appDb.write { db in
                        _ = try SyncService.enqueue(mutation, in: db)
                        try plugin.deletePlugin(db: db)
                    }
                    SyncService.shared.scheduleSync()
                } else {
                    try plugin.deletePlugin()
                }

                _plugins[id] = nil
                objectWillChange.send()
                Logger.browseService.info("Plugin removed successfully: \(id)")
            } catch {
                Logger.browseService.error("Failed to delete plugin: \(id)", error: error)
                throw error
            }
        } else {
            Logger.browseService.warning("Plugin not found for removal: \(id)")
        }
    }
}
