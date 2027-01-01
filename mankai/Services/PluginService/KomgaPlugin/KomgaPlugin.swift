//
//  KomgaPlugin.swift
//  mankai
//
//  Created by Travis XU on 8/10/2026.
//

import Foundation
import GRDB
import SwiftUI

final class KomgaPlugin: Plugin, Configurable, PluginCredentialConfigurable {
    private var model: KomgaPluginModel
    private var session: KomgaSession

    override class var syncType: String? { "komga" }

    override class var typeName: String? { String(localized: "komga") }

    override class var defaultIcon: PluginIcon { .asset("KomgaIcon") }

    override class var defaultColor: Color { .clear }

    override class var typeCapabilities: [PluginTypeCapability] {
        [.urlDecoding, .cache, .download]
    }

    override var capabilities: [PluginCapability] {
        [
            .onlineCheck, .suggestions, .list, .search, .mangaDetails, .batchMangas, .chapter,
            .image, .urlEncoding, .sync
        ]
    }

    private var statusFilters: [Filter] {
        [
            try! Filter(
                type: .select, key: "status", name: String(localized: "status"),
                choices: .init(
                    values: ["onGoing", "completed"],
                    names: [
                        "onGoing": Status.onGoing.localizedName,
                        "completed": Status.completed.localizedName
                    ]))
        ]
    }

    override var listFilters: [Filter] { statusFilters }

    override var searchFilters: [Filter] {
        statusFilters + [
            try! Filter(
                type: .boolean, key: "isAuthor", name: String(localized: "searchByAuthor"),
                defaultValue: .boolean(false))
        ]
    }

    override var id: String { model.id }

    override var name: String? {
        let name = model.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "Komga (\(session.configuration.baseURL.host ?? ""))" : name
    }

    override var description: String? { String(localized: "komgaSourceDescription") }

    init(
        id: String? = nil, baseUrl: String, name: String = "", username: String = "",
        password: String = "", apiKey: String = "", authMode: PasswordOrAPIKeyCredentials.Mode
    ) throws {
        let configuration = try KomgaConnectionConfiguration(
            baseUrl: baseUrl, username: username, password: password, apiKey: apiKey,
            authMode: authMode)

        model = KomgaPluginModel(
            id: id ?? configuration.baseURL.stablePluginID(prefix: "komga"),
            baseUrl: configuration.baseURL.absoluteString, name: name, username: username,
            password: password, apiKey: apiKey, authMode: authMode.rawValue, datetime: Date())
        session = KomgaSession(configuration: configuration)

        super.init()
    }

    // MARK: - Configuration

    var configs: [Config] {
        [
            try! Config(
                type: .text, key: "name", name: String(localized: "name"), defaultValue: .string("")
            )
        ]
    }

    var configValues: [ConfigValue] { [ConfigValue(key: "name", value: .string(model.name))] }

    func getConfig(_ key: String) -> Config.Value? { configValues.first { $0.key == key }?.value }

    func setConfig(key: String, value: Config.Value) throws {
        guard key == "name", let value = value.stringValue, model.name != value else { return }
        model.name = value
        objectWillChange.send()
    }

    func resetConfigs() throws { try setConfig(key: "name", value: .string("")) }

    // MARK: - Authentication

    var configuredCredentials: PasswordOrAPIKeyCredentials {
        PasswordOrAPIKeyCredentials(
            authMode: session.configuration.authMode, username: model.username,
            password: model.password, apiKey: model.apiKey)
    }

    func updateCredentials(
        _ credentials: PasswordOrAPIKeyCredentials, save: @MainActor () throws -> Void
    ) async throws {
        let credentials = credentials.selectedCredentials
        let configuration = try KomgaConnectionConfiguration(
            baseUrl: model.baseUrl, username: credentials.username, password: credentials.password,
            apiKey: credentials.apiKey, authMode: credentials.authMode)
        let candidate = KomgaSession(configuration: configuration)
        try await candidate.validateConnection()
        try Task.checkCancellation()

        let previousModel = model
        model.username = credentials.username
        model.password = credentials.password
        model.apiKey = credentials.apiKey
        model.authMode = credentials.authMode.rawValue
        do { try save() } catch {
            model = previousModel
            throw error
        }
        session = candidate
    }

    // MARK: - Persistence and Sync

    private var authenticationURLValues: [ConfigValue] {
        [
            ConfigValue(key: "username", value: .string(model.username)),
            ConfigValue(key: "password", value: .string(model.password)),
            ConfigValue(key: "apiKey", value: .string(model.apiKey)),
            ConfigValue(key: "authMode", value: .string(model.authMode))
        ]
    }

    override func encodeURL() -> String {
        configuredURL(model.baseUrl, values: configValues + authenticationURLValues)!
    }

    override class func decodeURL(_ url: String, sourceId: String? = nil) async -> Plugin? {
        guard let configuration = PluginURLConfiguration(url) else { return nil }

        let values = configuration.configValues
        let credentials = PasswordOrAPIKeyCredentials.fromSetupLink(values) ?? .init()

        return try? KomgaPlugin(
            id: sourceId, baseUrl: configuration.baseURL.absoluteString, name: values["name"] ?? "",
            username: credentials.username, password: credentials.password,
            apiKey: credentials.apiKey, authMode: credentials.authMode)
    }

    private static func fromDataModel(_ model: KomgaPluginModel) throws -> KomgaPlugin {
        guard let authMode = PasswordOrAPIKeyCredentials.Mode(rawValue: model.authMode) else {
            throw MankaiErrorCode.pluginKomgaInvalidCredentials.makeError()
        }

        return try KomgaPlugin(
            id: model.id, baseUrl: model.baseUrl, name: model.name, username: model.username,
            password: model.password, apiKey: model.apiKey, authMode: authMode)
    }

    override class func loadPlugins() -> [Plugin] {
        guard let db = DbService.shared.appDb else { return [] }

        do {
            return try db.read { db in
                try KomgaPluginModel.fetchAll(db)
                    .compactMap { model in
                        do { return try fromDataModel(model) } catch {
                            Logger.komgaPlugin.error(
                                "Failed to load Komga plugin: \(model.id)", error: error)

                            return nil
                        }
                    }
            }
        } catch {
            Logger.komgaPlugin.error("Failed to load Komga plugins", error: error)
            return []
        }
    }

    override class func loadStoredURL(_ id: String, in db: Database) throws -> String? {
        guard let model = try KomgaPluginModel.fetchOne(db, key: id) else { return nil }

        return try fromDataModel(model).encodeURL()
    }

    nonisolated override class func loadStoredDatetime(_ id: String, in db: Database) throws
        -> Date?
    { try KomgaPluginModel.fetchDatetime(id: id, in: db) }

    override class func deleteStoredPlugin(_ id: String, in db: Database) throws {
        _ = try KomgaPluginModel.filter(Column("id") == id).deleteAll(db)
    }

    override func savePlugin(db: Database? = nil, datetime: Date? = nil) throws {
        if let db {
            try savePlugin(in: db, datetime: datetime)
        } else {
            guard let dbPool = DbService.shared.appDb else {
                throw MankaiErrorCode.pluginKomgaDatabaseNotAvailable.makeError()
            }
            try dbPool.write { try savePlugin(in: $0, datetime: datetime) }
        }
    }

    private func savePlugin(in db: Database, datetime: Date?) throws {
        var model = model
        model.datetime = try datetime ?? Self.loadStoredDatetime(model.id, in: db) ?? Date()
        try model.save(db)
    }

    override func deletePlugin(db: Database? = nil) throws {
        if let db {
            try Self.deleteStoredPlugin(id, in: db)
            return
        }
        guard let dbPool = DbService.shared.appDb else {
            throw MankaiErrorCode.pluginKomgaDatabaseNotAvailable.makeError()
        }

        let id = id
        try dbPool.write { try Self.deleteStoredPlugin(id, in: $0) }
    }

    // MARK: - Manga API

    func validateConnection() async throws { try await session.validateConnection() }

    override func isOnline() async throws -> Bool {
        do {
            try await validateConnection()
            return true
        } catch {
            try Task.checkCancellation()
            return false
        }
    }

    override func getSuggestions(_ query: String) async throws -> [String] {
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }

        let series = try await session.seriesList(page: 1, query: query, statuses: [])
        var seen = Set<String>()
        return series.map(title).filter { seen.insert($0).inserted }
    }

    override func getList(page: UInt, filters: [FilterValue]) async throws -> [Manga] {
        let statusValue = filters["status"]?.stringValue
        return
            try await session.seriesList(
                page: page, query: nil, statuses: statuses(for: statusValue)
            )
            .map { manga($0) }
    }

    override func search(_ query: String, page: UInt, filters: [FilterValue]) async throws
        -> [Manga]
    {
        let statusValue = filters["status"]?.stringValue
        let isAuthor = filters["isAuthor"]?.boolValue ?? false
        return
            try await session.seriesList(
                page: page, query: query, statuses: statuses(for: statusValue), isAuthor: isAuthor
            )
            .map { manga($0) }
    }

    override func getMangas(_ ids: [String]) async throws -> [Manga] {
        var mangas: [Manga] = []

        for id in ids {
            try Task.checkCancellation()

            do {
                let series = try await session.series(id: id)
                let latest = try await session.books(seriesId: id, latestOnly: true).first

                mangas.append(manga(series, latestChapter: latest.map(chapter)))
            } catch let error
                where (error as NSError).userInfo[MankaiErrorUserInfoKey.httpStatusCode] as? Int
                == 404
            {
                // A removed series should not prevent updates for the remaining titles.
                continue
            }
        }

        return mangas
    }

    override func getDetailedManga(_ id: String) async throws -> DetailedManga {
        let session = session

        async let seriesRequest = session.series(id: id)
        async let booksRequest = session.books(seriesId: id)

        let (series, books) = try await (seriesRequest, booksRequest)

        var result = DetailedManga()
        result.id = series.id
        result.title = title(series)
        result.cover = cover(series.id)
        result.status = status(series.metadata.status)
        result.readingDirection = readingDirection(series.metadata.readingDirection)
        result.latestChapter = books.last.map(chapter)

        result.description =
            series.metadata.summary?.isEmpty == false
            ? series.metadata.summary : series.booksMetadata?.summary
        result.externalLink = session.configuration.url(path: ["series", series.id]).absoluteString
        result.updatedAt = series.lastModified.flatMap { ISO8601DateFormatter().date(from: $0) }

        result.authors = authors(series)

        var genres = Set<String>()
        result.genres = (series.metadata.genres ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && genres.insert($0).inserted }
        result.chapters = [
            ChapterGroup(title: String(localized: "series"), chapters: books.map(chapter))
        ]

        return result
    }

    override func getChapter(manga: DetailedManga, chapter: Chapter) async throws -> [ChapterImage]
    {
        let session = session

        let pages = try await session.pages(bookId: chapter.id)
        guard !pages.isEmpty else { throw MankaiErrorCode.pluginKomgaInvalidResponse.makeError() }

        return pages.sorted { $0.number < $1.number }
            .map {
                let url = session.configuration.url(path: [
                    "api", "v1", "books", chapter.id, "pages", String($0.number)
                ])
                return ChapterImage(url: url.absoluteString)
            }
    }

    override func getImage(_ image: ChapterImage) async throws -> Data {
        guard let url = URL.normalizedHTTPURL(image.url, allowsQuery: true) else {
            throw MankaiErrorCode.pluginKomgaInvalidUrl.makeError()
        }

        return try await session.image(url: url)
    }

    // MARK: - Metadata Mapping

    private func title(_ series: KomgaSeries) -> String {
        series.metadata.title?.isEmpty == false ? series.metadata.title! : series.name
    }

    private func cover(_ id: String) -> String {
        session.configuration.url(path: ["api", "v1", "series", id, "thumbnail"]).absoluteString
    }

    private func authors(_ series: KomgaSeries) -> [String] {
        var authors = Set<String>()
        return (series.booksMetadata?.authors ?? []).map(\.name)
            .filter { authors.insert($0).inserted }
    }

    private func manga(_ series: KomgaSeries, latestChapter: Chapter? = nil) -> Manga {
        Manga(
            id: series.id, title: title(series), cover: cover(series.id),
            status: status(series.metadata.status), latestChapter: latestChapter,
            authors: authors(series), meta: nil)
    }

    private func chapter(_ book: KomgaBook) -> Chapter {
        Chapter(
            id: book.id,
            title: book.metadata.title?.isEmpty == false ? book.metadata.title : book.name)
    }

    private func statuses(for status: String?) -> [String] {
        switch status { case "onGoing": ["ONGOING", "HIATUS"] case "completed":
            ["ENDED", "ABANDONED"]
            default: []
        }
    }

    private func status(_ value: String?) -> Status? {
        switch value?.uppercased() { case "ONGOING", "HIATUS": .onGoing

            case "ENDED", "ABANDONED": .completed

            default: nil
        }
    }

    private func readingDirection(_ value: String?) -> ReadingDirection? {
        switch value?.uppercased() { case "LEFT_TO_RIGHT": .leftToRight

            case "RIGHT_TO_LEFT": .rightToLeft

            case "VERTICAL", "WEBTOON": .vertical

            default: nil
        }
    }
}
