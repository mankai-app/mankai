//
//  PluginService.swift
//  mankai
//
//  Created by Travis XU on 21/6/2025.
//

import Foundation
import GRDB

enum PluginAddConflictResolution: Equatable {
    case reject
    case overwrite
}

@MainActor final class PluginService: ObservableObject {
    /// The shared singleton instance of `PluginService`.
    static let shared = PluginService()

    /// Each loader owns its stored instances, including any editable variants.
    nonisolated private static let pluginTypes: [Plugin.Type] = [
        AppDirPlugin.self, JsPlugin.self, ReadFsPlugin.self, HttpPlugin.self, KomgaPlugin.self,
        KavitaPlugin.self, SuwayomiPlugin.self
    ]

    nonisolated static func storedDatetime(for id: String, in db: Database) throws -> Date? {
        try pluginTypes.compactMap { try $0.loadStoredDatetime(id, in: db) }.max()
    }

    private init() {
        Logger.pluginService.debug("Initializing PluginService")

        loadPlugins()
    }

    private var _plugins: [String: Plugin] = [:]

    /// A list of all available plugins.
    var plugins: [Plugin] { return Array(_plugins.values) }

    /// Selects the registered decoder using the explicit plugin type.
    func decodeURL(_ url: String, type: String, sourceId: String? = nil) async -> Plugin? {
        guard !Task.isCancelled,
            let pluginType = Self.pluginTypes.first(where: {
                $0.syncType == type && $0.typeCapabilities.contains(.urlDecoding)
            })
        else { return nil }
        let plugin = await pluginType.decodeURL(url, sourceId: sourceId)
        return Task.isCancelled ? nil : plugin
    }

    /// Reconstruct and save a downloaded plugin without queueing it again.
    func updatePlugin(url: String, type: String, pluginId: String, datetime: Date) async throws {
        let mutation = SyncMutation(
            entry: .plugin(key: .init(pluginId: pluginId), payload: .init(url: url, type: type)),
            date: datetime)
        guard let appDb = DbService.shared.appDb else {
            throw MankaiErrorCode.syncHttpInvalidResponse.makeError()
        }
        if let plugin = _plugins[pluginId], plugin.syncType == type, plugin.supports(.urlEncoding),
            plugin.encodeURL() == url
        {
            try update(plugin: plugin, mutation: mutation, replace: false)
            return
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

        let decodedPlugin = await decodeURL(url, type: type, sourceId: pluginId)
        try Task.checkCancellation()
        guard let plugin = decodedPlugin, plugin.typeCapabilities.contains(.urlDecoding) else {
            throw MankaiErrorCode.browseInvalidPlugin.makeError()
        }

        try update(plugin: plugin, mutation: mutation)
    }

    private func update(plugin: Plugin, mutation: SyncMutation, replace: Bool = true) throws {
        guard let appDb = DbService.shared.appDb else {
            throw MankaiErrorCode.syncHttpInvalidResponse.makeError()
        }
        let sourceId = plugin.id
        let updated = try appDb.write { db in
            guard try SyncService.shouldApply(mutation, in: db) else { return false }
            if let current = try Self.storedDatetime(for: sourceId, in: db),
                !mutation.wins(over: SyncMutation.milliseconds(current))
            {
                return false
            }
            if replace { try deleteStoredPlugins(sourceId, in: db) }
            try plugin.savePlugin(db: db, datetime: mutation.date)
            return true
        }

        if updated, replace {
            _plugins[sourceId] = PluginWrapper.wrapping(plugin)
            objectWillChange.send()
        }
    }

    /// Downloaded deletions keep the plugin's library and progress and never enqueue a delete.
    func deletePlugin(_ sourceId: String, datetime: Date) throws {
        if let plugin = _plugins[sourceId], !plugin.supports(.urlEncoding) { return }
        guard let appDb = DbService.shared.appDb else {
            throw MankaiErrorCode.syncHttpInvalidResponse.makeError()
        }
        let mutation = SyncMutation(
            entry: .plugin(key: .init(pluginId: sourceId), payload: nil), action: .delete,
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

    private func loadPlugins() {
        for pluginType in Self.pluginTypes {
            let plugins = pluginType.loadPlugins()
            Logger.pluginService.info("Loaded \(plugins.count) plugins from \(pluginType)")
            for plugin in plugins { _plugins[plugin.id] = PluginWrapper.wrapping(plugin) }
        }
    }

    /// Retrieves a plugin by its identifier.
    /// - Parameter id: The unique identifier of the plugin.
    /// - Returns: The `Plugin` instance if found, otherwise `nil`.
    func getPlugin(_ id: String) -> Plugin? { return _plugins[id] }

    /// Saves portable settings and their pending mutation in the same transaction.
    func savePlugin(_ plugin: Plugin) throws {
        if plugin.supports(.urlEncoding), let type = plugin.syncType {
            try save(plugin: plugin, type: type)
            SyncService.shared.scheduleSync()
        } else {
            try plugin.savePlugin()
        }

        objectWillChange.send()
    }

    private func save(plugin: Plugin, type: String) throws {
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
                    id: plugin.id, url: url, type: type, in: db)
            } else {
                datetime = nil
            }

            try plugin.savePlugin(db: db, datetime: datetime)
        }
    }

    /// Adds a new plugin to the service.
    /// - Parameters:
    ///   - plugin: The `Plugin` instance to add.
    ///   - conflictResolution: How to handle an existing plugin with the same identifier.
    /// - Returns: The registered instance, including any wrappers.
    /// - Throws: An error if saving the plugin fails.
    @discardableResult func addPlugin(
        _ plugin: Plugin, conflictResolution: PluginAddConflictResolution = .reject
    ) throws -> Plugin {
        Logger.pluginService.debug("Adding plugin: \(plugin.id)")

        let existingPlugin = _plugins[plugin.id]
        if existingPlugin != nil, conflictResolution == .reject {
            Logger.pluginService.warning("Plugin ID already exists: \(plugin.id)")
            throw MankaiErrorCode.pluginDuplicateId.makeError(
                messageArguments: [plugin.id],
                additionalUserInfo: [MankaiErrorUserInfoKey.pluginId: plugin.id])
        }

        do {
            if let existingPlugin { try removePlugin(existingPlugin.id) }
            try savePlugin(plugin)
            let installed = PluginWrapper.wrapping(plugin)
            _plugins[plugin.id] = installed

            objectWillChange.send()

            Logger.pluginService.info("Plugin added successfully: \(plugin.id)")
            return installed
        } catch {
            if let existingPlugin {
                do {
                    try savePlugin(existingPlugin)
                    _plugins[plugin.id] = existingPlugin
                    objectWillChange.send()
                } catch {
                    Logger.pluginService.error(
                        "Failed to restore overwritten plugin: \(plugin.id)", error: error)
                }
            }
            Logger.pluginService.error("Failed to save plugin: \(plugin.id)", error: error)
            throw error
        }
    }

    /// Removes a plugin from the service by its identifier.
    /// - Parameter id: The unique identifier of the plugin to remove.
    /// - Throws: An error if deleting the plugin fails.
    func removePlugin(_ id: String) throws {
        Logger.pluginService.debug("Removing plugin: \(id)")
        if let plugin = _plugins[id] {
            do {
                if plugin.supports(.urlEncoding) {
                    guard let appDb = DbService.shared.appDb else {
                        throw MankaiErrorCode.syncHttpInvalidResponse.makeError()
                    }
                    let mutation = SyncMutation(
                        entry: .plugin(key: .init(pluginId: id), payload: nil), action: .delete)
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
                Logger.pluginService.info("Plugin removed successfully: \(id)")
            } catch {
                Logger.pluginService.error("Failed to delete plugin: \(id)", error: error)
                throw error
            }
        } else {
            Logger.pluginService.warning("Plugin not found for removal: \(id)")
        }
    }
}
