//
//  SmbBrowsablePluginModel.swift
//  mankai
//
//  Created by Travis XU on 4/8/2026.
//

import Foundation
import GRDB

struct SmbBrowsablePluginModel {
    struct Payload: Codable {
        var id: String
        var name: String?
        var host: String
        var port: Int
        var share: String
        var username: String?
        var password: String?
        var shouldSync: Bool
    }

    var id: String
    var name: String?
    var host: String
    var port: Int
    var share: String
    var username: String?
    var password: String?
    var shouldSync: Bool
    var datetime: Date

    var payload: Payload {
        Payload(
            id: id, name: name, host: host, port: port, share: share, username: username,
            password: password, shouldSync: shouldSync)
    }

    init(
        id: String, name: String?, host: String, port: Int, share: String, username: String?,
        password: String?, shouldSync: Bool, datetime: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.host = host
        self.port = port
        self.share = share
        self.username = username
        self.password = password
        self.shouldSync = shouldSync
        self.datetime = datetime
    }

    init(payload: Payload, datetime: Date = Date()) {
        self.init(
            id: payload.id, name: payload.name, host: payload.host, port: payload.port,
            share: payload.share, username: payload.username, password: payload.password,
            shouldSync: payload.shouldSync, datetime: datetime)
    }

    static func createTable(_ db: Database) throws {
        try db.create(table: SmbBrowsablePluginModel.databaseTableName, ifNotExists: true) {
            $0.primaryKey("id", .text)

            $0.column("name", .text)
            $0.column("host", .text).notNull()
            $0.column("port", .integer).notNull()
            $0.column("share", .text).notNull()
            $0.column("username", .text)
            $0.column("password", .text)
            $0.column("shouldSync", .boolean).notNull()
            $0.column("datetime", .datetime).notNull()
        }
    }
}

extension SmbBrowsablePluginModel: TableRecord {
    static let databaseTableName = "smbbrowsableplugin"
}

extension SmbBrowsablePluginModel: Codable, FetchableRecord, PersistableRecord {}
