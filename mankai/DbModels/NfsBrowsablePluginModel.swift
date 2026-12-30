//
//  NfsBrowsablePluginModel.swift
//  mankai
//
//  Created by Travis XU on 28/8/2026.
//

import Foundation
import GRDB

struct NfsBrowsablePluginModel {
    struct Payload: Codable {
        var id: String
        var name: String?
        var host: String
        var export: String
        var shouldSync: Bool
    }

    var id: String
    var name: String?
    var host: String
    var export: String
    var shouldSync: Bool
    var datetime: Date

    var payload: Payload {
        Payload(id: id, name: name, host: host, export: export, shouldSync: shouldSync)
    }

    init(
        id: String, name: String?, host: String, export: String, shouldSync: Bool,
        datetime: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.host = host
        self.export = export
        self.shouldSync = shouldSync
        self.datetime = datetime
    }

    init(payload: Payload, datetime: Date = Date()) {
        self.init(
            id: payload.id, name: payload.name, host: payload.host, export: payload.export,
            shouldSync: payload.shouldSync, datetime: datetime)
    }

    static func createTable(_ db: Database) throws {
        try db.create(table: NfsBrowsablePluginModel.databaseTableName, ifNotExists: true) {
            $0.primaryKey("id", .text)

            $0.column("name", .text)
            $0.column("host", .text).notNull()
            $0.column("export", .text).notNull()
            $0.column("shouldSync", .boolean).notNull()
            $0.column("datetime", .datetime).notNull()
        }
    }
}

extension NfsBrowsablePluginModel: TableRecord {
    static let databaseTableName = "nfsbrowsableplugin"
}

extension NfsBrowsablePluginModel: Codable, FetchableRecord, PersistableRecord {}
