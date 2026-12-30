//
//  SmbBrowsablePlugin.swift
//  mankai
//
//  Created by Travis XU on 4/8/2026.
//

import Foundation
import GRDB
import SwiftSMB
import SwiftUI

struct SmbConnectionConfiguration: Sendable {
    let host: String
    let port: Int
    let share: String
    var username: String?
    var password: String?

    init(
        host: String, port: Int = 445, share: String, username: String? = nil,
        password: String? = nil
    ) throws {
        let trimmedShare = share.trimmingCharacters(in: .whitespacesAndNewlines)

        guard let normalizedHost = URL.normalizedHost(host), URL.isValidPort(port),
            PathUtilities.isValidComponent(trimmedShare), !trimmedShare.contains("\\")
        else { throw MankaiErrorCode.browseSmbInvalidConnectionConfiguration.makeError() }

        self.host = normalizedHost
        self.port = port
        self.share = trimmedShare
        self.username = username.trimmed
        self.password = password.trimmed
    }

    var server: SMB.Server { SMB.Server(host: host, port: port) }

    var credentials: SMB.Credentials? {
        guard username != nil || password != nil else { return nil }
        return SMB.Credentials(user: username, password: password)
    }
}

/// Owns one authenticated SMB session and recreates it after a connection failure.
actor SmbSession: BrowsableSession {
    typealias Config = SmbConnectionConfiguration

    static let backendName = "SMB"
    static let logger = Logger.smbBrowsablePlugin

    nonisolated let configuration: SmbConnectionConfiguration
    private var connection: SMB.Connection?
    private var connectionTask: Task<SMB.Connection, Error>?

    init(configuration: SmbConnectionConfiguration) { self.configuration = configuration }

    /// Authenticates with an SMB server and returns its browsable disk shares.
    static func discoverShares(host: String, port: Int, username: String?, password: String?)
        async throws -> [SMB.Share]
    {
        let configuration = try SmbConnectionConfiguration(
            host: host, port: port, share: "IPC$", username: username, password: password)

        let shares = try await SMB.listShares(
            server: configuration.server, credentials: configuration.credentials)
        return shares.filter { !$0.name.isEmpty }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func disconnect() async {
        connectionTask?.cancel()
        connectionTask = nil
        await invalidateConnection()
    }

    func list(path: String) async throws -> [BrowsableSessionEntry] {
        try await withConnectedConnection { connection in
            try await connection.listDirectory(at: path)
                .map { entry in
                    let isDirectory = entry.stat.type == .directory
                    return BrowsableSessionEntry(
                        name: entry.name, isDirectory: isDirectory, isRegularFile: !isDirectory,
                        fileSize: isDirectory ? nil : Int64(exactly: entry.stat.size),
                        modificationDate: entry.stat.modificationTime)
                }
        }
    }

    func download(path: String) async throws -> Data {
        try await withConnectedConnection { connection in try await connection.loadFile(at: path) }
    }

    func download(path: String, to localURL: URL, progress: ParserFileProgress? = nil) async throws
    {
        try await withConnectedConnection { connection in
            try await connection.downloadFile(remote: path, local: localURL) {
                completed, total, _, _ in
                let fraction = total > 0 ? min(1, max(0, Double(completed) / Double(total))) : nil
                progress?(fraction)
                if let fraction {
                    Logger.smbBrowsablePlugin.debug("Downloading \(path): \(Int(fraction * 100))%")
                }
                return !Task.isCancelled
            }
            try Task.checkCancellation()
        }
    }

    func upload(data: Data, path: String) async throws {
        try await withConnectedConnection { connection in
            try await connection.dumpToFile(data, to: path)
        }
    }

    func isOnline() async -> Bool {
        do {
            _ = try await withConnectedConnection { connection in try await connection.echo() }
            return true
        } catch { return false }
    }

    private func withConnectedConnection<T: Sendable>(
        _ operation: @Sendable (SMB.Connection) async throws -> T
    ) async throws -> T {
        let connection = try await connectedConnection()
        do { return try await operation(connection) } catch {
            if self.connection === connection { await invalidateConnection() }
            throw error
        }
    }

    private func connectedConnection() async throws -> SMB.Connection {
        if let connection, connection.isConnected { return connection }

        let task: Task<SMB.Connection, Error>
        if let connectionTask {
            task = connectionTask
        } else {
            let configuration = configuration
            task = Task {
                try await SMB.connect(
                    server: configuration.server, credentials: configuration.credentials,
                    share: configuration.share)
            }
            connectionTask = task
        }

        let result = await task.result
        if connectionTask == task {
            connectionTask = nil
            connection = try? result.get()
        }
        guard !task.isCancelled else { throw CancellationError() }
        return try result.get()
    }

    private func invalidateConnection() async {
        let connection = self.connection
        self.connection = nil
        try? await connection?.disconnect()
    }
}

final class SmbBrowsablePlugin: GenericBrowsablePlugin<SmbConnectionConfiguration, SmbSession> {

    /// Creates a new SMB plugin using an existing session.
    convenience init(session: SmbSession, name: String?) async throws {
        do {
            let identity = try await BrowsablePluginUtilities.resolveIdentity(
                using: session,
                invalidPluginError: MankaiErrorCode.browseSmbInvalidPlugin.makeError())

            try self.init(
                id: identity.id, name: name, configuration: session.configuration, session: session,
                shouldSync: identity.shouldSync)
        } catch {
            Logger.smbBrowsablePlugin.error(
                "Failed to create SMB browsable plugin for \(session.configuration.host):\(session.configuration.port)/\(session.configuration.share)",
                error: error)
            await session.disconnect()
            throw error
        }
    }

    init(
        id: String, name: String?, configuration: SmbConnectionConfiguration,
        session: SmbSession? = nil, shouldSync: Bool = true
    ) throws {
        try super
            .init(
                id: id, name: name, configuration: configuration, session: session,
                temporaryDirectoryName: "smb", shouldSync: shouldSync)
    }

    var host: String { configuration.host }

    var port: Int { configuration.port }

    var share: String { configuration.share }

    var username: String? { configuration.username }

    var password: String? { configuration.password }

    override var name: String? {
        displayName ?? (port == 445 ? "\(host)/\(share)" : "\(host):\(port)/\(share)")
    }

    override var tags: [String] { ["SMB"] }

    override class var defaultIcon: PluginIcon { .folder("SMB") }

    override class var defaultColor: Color { .orange }

    override class var syncType: String? { "smb" }

    override class var typeCapabilities: [PluginTypeCapability] { [.urlDecoding, .download] }

    override func encodeURL() -> String { BrowsablePluginUtilities.encode(model.payload) }

    override class func decodeURL(_ url: String, sourceId: String? = nil) async -> Plugin? {
        guard var payload: SmbBrowsablePluginModel.Payload = BrowsablePluginUtilities.decode(url)
        else { return nil }
        if let sourceId { payload.id = sourceId }
        return try? fromDataModel(SmbBrowsablePluginModel(payload: payload))
    }

    private static func fromDataModel(_ model: SmbBrowsablePluginModel) throws -> SmbBrowsablePlugin
    {
        let configuration = try SmbConnectionConfiguration(
            host: model.host, port: model.port, share: model.share, username: model.username,
            password: model.password)
        return try SmbBrowsablePlugin(
            id: model.id, name: model.name, configuration: configuration,
            shouldSync: model.shouldSync)
    }

    override class func loadStoredURL(_ id: String, in db: Database) throws -> String? {
        try SmbBrowsablePluginModel.fetchOne(db, key: id)
            .map { BrowsablePluginUtilities.encode($0.payload) }
    }

    nonisolated override class func loadStoredDatetime(_ id: String, in db: Database) throws
        -> Date?
    { try SmbBrowsablePluginModel.fetchDatetime(id: id, in: db) }

    override class func deleteStoredPlugin(_ id: String, in db: Database) throws {
        _ = try SmbBrowsablePluginModel.deleteOne(db, key: id)
    }

    private var model: SmbBrowsablePluginModel {
        SmbBrowsablePluginModel(
            id: id, name: displayName, host: host, port: port, share: share, username: username,
            password: password, shouldSync: supports(.sync))
    }

    override class func loadPlugins() -> [Plugin] {
        Logger.smbBrowsablePlugin.debug("Loading SMB browsable plugins")
        guard let dbPool = DbService.shared.appDb else {
            Logger.smbBrowsablePlugin.error("Database not available")
            return []
        }

        let models: [SmbBrowsablePluginModel]
        do { models = try dbPool.read { db in try SmbBrowsablePluginModel.fetchAll(db) } } catch {
            Logger.smbBrowsablePlugin.error(
                "Failed to fetch SmbBrowsablePluginModels", error: error)
            return []
        }

        var results: [SmbBrowsablePlugin] = []
        for model in models {
            do { try results.append(fromDataModel(model)) } catch {
                Logger.smbBrowsablePlugin.error(
                    "Failed to load SMB plugin \(model.id)", error: error)
            }
        }
        return results
    }

    override func savePlugin(db: Database? = nil, datetime: Date? = nil) throws {
        Logger.smbBrowsablePlugin.debug("Saving SMB plugin: \(id)")
        if let db {
            try savePlugin(in: db, datetime: datetime)
        } else {
            guard let dbPool = DbService.shared.appDb else {
                throw MankaiErrorCode.browseFilesystemDatabaseNotAvailable.makeError()
            }
            try dbPool.write { db in try savePlugin(in: db, datetime: datetime) }
        }
    }

    private func savePlugin(in db: Database, datetime: Date?) throws {
        var model = model
        model.datetime = try datetime ?? Self.loadStoredDatetime(id, in: db) ?? Date()
        try model.save(db)
    }

    override func deletePlugin(db: Database? = nil) throws {
        Logger.smbBrowsablePlugin.debug("Deleting SMB plugin: \(id)")
        if let db {
            _ = try SmbBrowsablePluginModel.deleteOne(db, key: id)
        } else {
            guard let dbPool = DbService.shared.appDb else {
                throw MankaiErrorCode.browseFilesystemDatabaseNotAvailable.makeError()
            }
            _ = try dbPool.write { db in try SmbBrowsablePluginModel.deleteOne(db, key: id) }
        }
        try super.deletePlugin(db: db)
    }
}
