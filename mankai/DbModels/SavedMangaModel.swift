//
//  SavedMangaModel.swift
//  mankai
//
//  Created by Travis XU on 19/7/2025.
//

import Foundation
import GRDB

struct SavedMangaModel {
    var mangaId: String
    var pluginId: String
    var datetime: Date
    var updates: Bool
    var latestChapter: Chapter?
    var collectionId: String?

    var shouldSync: Bool = true

    static func createTable(_ db: Database) throws {
        try db.create(table: SavedMangaModel.databaseTableName, ifNotExists: true) {
            $0.primaryKey(["mangaId", "pluginId"])

            $0.column("mangaId", .text).notNull()
            $0.column("pluginId", .text).notNull()
            $0.column("datetime", .datetime).notNull()
            $0.column("updates", .boolean).notNull()
            $0.column("latestChapter", .text)
            $0.column("collectionId", .text)

            $0.column("shouldSync", .boolean).notNull().defaults(to: true)
        }
    }
}

extension SavedMangaModel: TableRecord { static let databaseTableName = "savedmanga" }

extension SavedMangaModel: Codable, FetchableRecord, PersistableRecord {}
