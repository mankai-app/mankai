//
//  OpdsBrowsablePluginModel.swift
//  mankai
//
//  Created by Travis XU on 19/8/2026.
//

import Foundation
import GRDB

struct OpdsBrowsablePluginModel {
    struct Payload: Codable {
        var id: String
        var name: String?
        var catalogURL: String
        var username: String?
        var password: String?
        var shouldSync: Bool
    }

    var id: String
    var name: String?
    var catalogURL: String
    var username: String?
    var password: String?
    var shouldSync: Bool
    var datetime: Date

    var payload: Payload {
        Payload(
            id: id, name: name, catalogURL: catalogURL, username: username, password: password,
            shouldSync: shouldSync)
    }

    init(
        id: String, name: String?, catalogURL: String, username: String?, password: String?,
        shouldSync: Bool, datetime: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.catalogURL = catalogURL
        self.username = username
        self.password = password
        self.shouldSync = shouldSync
        self.datetime = datetime
    }

    init(payload: Payload, datetime: Date = Date()) {
        self.init(
            id: payload.id, name: payload.name, catalogURL: payload.catalogURL,
            username: payload.username, password: payload.password, shouldSync: payload.shouldSync,
            datetime: datetime)
    }

    static func createTable(_ db: Database) throws {
        try db.create(table: OpdsBrowsablePluginModel.databaseTableName, ifNotExists: true) {
            $0.primaryKey("id", .text)

            $0.column("name", .text)
            $0.column("catalogURL", .text).notNull()
            $0.column("username", .text)
            $0.column("password", .text)
            $0.column("shouldSync", .boolean).notNull()
            $0.column("datetime", .datetime).notNull()
        }
    }
}

extension OpdsBrowsablePluginModel: TableRecord {
    static let databaseTableName = "opdsbrowsableplugin"
}

extension OpdsBrowsablePluginModel: Codable, FetchableRecord, PersistableRecord {}
