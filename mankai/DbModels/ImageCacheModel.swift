//
//  ImageCacheModel.swift
//  mankai
//
//  Created by Travis XU on 30/11/2026.
//

import GRDB

struct ImageCacheModel {
    var path: String
    var size: Int64
    var lastAccess: Double

    static func totalSize(_ db: Database) throws -> Int64 {
        try select(sum(Column("size")), as: Int64.self).fetchOne(db) ?? 0
    }

    static func createTable(_ db: Database) throws {
        try db.create(table: ImageCacheModel.databaseTableName, ifNotExists: true) {
            $0.primaryKey("path", .text)

            $0.column("size", .integer).notNull()
            $0.column("lastAccess", .real).notNull()
        }

        try db.create(
            index: "imagecache_on_lastAccess_path", on: ImageCacheModel.databaseTableName,
            columns: ["lastAccess", "path"], ifNotExists: true)
    }
}

extension ImageCacheModel: TableRecord { static let databaseTableName = "imagecache" }

extension ImageCacheModel: Codable, FetchableRecord, PersistableRecord, Sendable {}
