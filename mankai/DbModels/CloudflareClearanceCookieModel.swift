//
//  CloudflareClearanceCookieModel.swift
//  mankai
//
//  Created by Travis XU on 13/12/2026.
//

import Foundation
import GRDB

struct CloudflareClearanceCookieModel {
    let domain: String
    let path: String
    let expiresAt: TimeInterval?
    let cookie: CookieAuthSession.Cookie
    let userAgent: String

    static func createTable(_ db: Database) throws {
        try db.create(table: databaseTableName, ifNotExists: true) {
            $0.primaryKey(["domain", "path"])
            $0.column("domain", .text).notNull()
            $0.column("path", .text).notNull()
            $0.column("expiresAt", .real)
            $0.column("cookie", .text).notNull()
            $0.column("userAgent", .text).notNull()
        }
    }
}

extension CloudflareClearanceCookieModel: TableRecord {
    static let databaseTableName = "cloudflareclearancecookie"
}

extension CloudflareClearanceCookieModel: Codable, FetchableRecord, PersistableRecord, Sendable {}
