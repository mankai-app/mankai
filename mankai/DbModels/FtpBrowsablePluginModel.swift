//
//  FtpBrowsablePluginModel.swift
//  mankai
//
//  Created by Travis XU on 26/11/2026.
//

import Foundation
import GRDB

extension FtpTransferProtocol: DatabaseValueConvertible {}

struct FtpBrowsablePluginModel {
    struct Payload: Codable {
        var id: String
        var name: String?
        var host: String
        var port: Int
        var username: String
        var password: String
        var shouldSync: Bool
        var transferProtocol: FtpTransferProtocol
    }

    var id: String
    var name: String?
    var host: String
    var port: Int
    var username: String
    var password: String
    var shouldSync: Bool
    var transferProtocol: FtpTransferProtocol
    var datetime: Date

    var payload: Payload {
        Payload(
            id: id, name: name, host: host, port: port, username: username, password: password,
            shouldSync: shouldSync, transferProtocol: transferProtocol)
    }

    init(
        id: String, name: String?, host: String, port: Int, username: String, password: String,
        shouldSync: Bool, transferProtocol: FtpTransferProtocol, datetime: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.host = host
        self.port = port
        self.username = username
        self.password = password
        self.shouldSync = shouldSync
        self.transferProtocol = transferProtocol
        self.datetime = datetime
    }

    init(payload: Payload, datetime: Date = Date()) {
        self.init(
            id: payload.id, name: payload.name, host: payload.host, port: payload.port,
            username: payload.username, password: payload.password, shouldSync: payload.shouldSync,
            transferProtocol: payload.transferProtocol, datetime: datetime)
    }

    static func createTable(_ db: Database) throws {
        try db.create(table: databaseTableName, ifNotExists: true) {
            $0.primaryKey("id", .text)

            $0.column("name", .text)
            $0.column("host", .text).notNull()
            $0.column("port", .integer).notNull()
            $0.column("username", .text).notNull()
            $0.column("password", .text).notNull()
            $0.column("shouldSync", .boolean).notNull()
            $0.column("transferProtocol", .text).notNull()
            $0.column("datetime", .datetime).notNull()
        }
    }
}

extension FtpBrowsablePluginModel: TableRecord {
    static let databaseTableName = "ftpbrowsableplugin"
}

extension FtpBrowsablePluginModel: Codable, FetchableRecord, PersistableRecord {}
