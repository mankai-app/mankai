//
//  ReadingTimeModel.swift
//  mankai
//
//  Created by Travis XU on 2/1/2027.
//

import Foundation
import GRDB

struct ReadingTimeModel {
    var mangaId: String
    var pluginId: String
    var hour: Int
    var duration: Int
    var datetime: Date

    static func createTable(_ db: Database) throws {
        try db.create(table: ReadingTimeModel.databaseTableName, ifNotExists: true) {
            $0.primaryKey(["mangaId", "pluginId", "hour"])

            $0.column("mangaId", .text).notNull()
            $0.column("pluginId", .text).notNull()
            $0.column("hour", .integer).notNull()
            $0.column("duration", .integer).notNull()
            $0.column("datetime", .datetime).notNull()
        }
    }
}

extension ReadingTimeModel: TableRecord { static let databaseTableName = "readingtime" }

extension ReadingTimeModel: Codable, FetchableRecord, PersistableRecord {}

extension ReadingTimeModel: Equatable {}
