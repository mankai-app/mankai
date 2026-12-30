//
//  WebDavBrowsablePluginModel.swift
//  mankai
//
//  Created by Travis XU on 10/8/2026.
//

import Foundation
import GRDB

struct WebDavBrowsablePluginModel {
    struct Payload: Codable {
        var id: String
        var name: String?
        var baseURL: String
        var username: String?
        var password: String?
        var shouldSync: Bool
    }

    var id: String
    var name: String?
    var baseURL: String
    var username: String?
    var password: String?
    var shouldSync: Bool
    var datetime: Date

    var payload: Payload {
        Payload(
            id: id, name: name, baseURL: baseURL, username: username, password: password,
            shouldSync: shouldSync)
    }

    init(
        id: String, name: String?, baseURL: String, username: String?, password: String?,
        shouldSync: Bool, datetime: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.baseURL = baseURL
        self.username = username
        self.password = password
        self.shouldSync = shouldSync
        self.datetime = datetime
    }

    init(payload: Payload, datetime: Date = Date()) {
        self.init(
            id: payload.id, name: payload.name, baseURL: payload.baseURL,
            username: payload.username, password: payload.password, shouldSync: payload.shouldSync,
            datetime: datetime)
    }

    static func createTable(_ db: Database) throws {
        try db.create(table: WebDavBrowsablePluginModel.databaseTableName, ifNotExists: true) {
            $0.primaryKey("id", .text)

            $0.column("name", .text)
            $0.column("baseURL", .text).notNull()
            $0.column("username", .text)
            $0.column("password", .text)
            $0.column("shouldSync", .boolean).notNull()
            $0.column("datetime", .datetime).notNull()
        }
    }
}

extension WebDavBrowsablePluginModel: TableRecord {
    static let databaseTableName = "webdavbrowsableplugin"
}

extension WebDavBrowsablePluginModel: Codable, FetchableRecord, PersistableRecord {}
