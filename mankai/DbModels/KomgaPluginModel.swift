//
//  KomgaPluginModel.swift
//  mankai
//
//  Created by Travis XU on 8/10/2026.
//

import Foundation
import GRDB

struct KomgaPluginModel {
    var id: String
    var baseUrl: String
    var name: String
    var username: String
    var password: String
    var apiKey: String
    var authMode: String
    var datetime: Date

    static func createTable(_ db: Database) throws {
        try db.create(table: databaseTableName, ifNotExists: true) {
            $0.primaryKey("id", .text)

            $0.column("baseUrl", .text).notNull()
            $0.column("name", .text).notNull()
            $0.column("username", .text).notNull()
            $0.column("password", .text).notNull()
            $0.column("apiKey", .text).notNull()
            $0.column("authMode", .text).notNull()
            $0.column("datetime", .datetime).notNull()
        }
    }
}

extension KomgaPluginModel: TableRecord { static let databaseTableName = "komgaplugin" }

extension KomgaPluginModel: Codable, FetchableRecord, PersistableRecord {}
