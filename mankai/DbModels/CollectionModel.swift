//
//  CollectionModel.swift
//  mankai
//
//  Created by Travis XU on 27/12/2026.
//

import Foundation
import GRDB

struct CollectionModel: Identifiable, Equatable {
    var id: String
    var name: String?
    var icon: String?
    var color: String?
    var isPrivate: Bool?
    var order: Int
    var datetime: Date

    static func createTable(_ db: Database) throws {
        try db.create(table: CollectionModel.databaseTableName, ifNotExists: true) {
            $0.primaryKey("id", .text)

            $0.column("datetime", .datetime).notNull()
            $0.column("name", .text)
            $0.column("icon", .text)
            $0.column("color", .text)
            $0.column("isPrivate", .boolean)
            $0.column("order", .integer).notNull()
        }
    }
}

extension CollectionModel: TableRecord { static let databaseTableName = "collection" }

extension CollectionModel: Codable, FetchableRecord, PersistableRecord {}
