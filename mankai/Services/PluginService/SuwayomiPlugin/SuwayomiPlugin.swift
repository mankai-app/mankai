//
//  SuwayomiPlugin.swift
//  mankai
//
//  Created by Travis XU on 9/10/2026.
//

import Foundation
import GRDB
import SwiftUI

final class SuwayomiPlugin: Plugin, Configurable, PluginCredentialConfigurable {
    private var model: SuwayomiPluginModel
    private var session: SuwayomiSession

    override class var syncType: String? { "suwayomi" }

    override class var typeName: String? { String(localized: "suwayomi") }

    override class var defaultIcon: PluginIcon { .asset("SuwayomiIcon") }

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
        return name.isEmpty ? "Suwayomi (\(session.configuration.baseURL.host ?? ""))" : name
    }

    override var description: String? { String(localized: "suwayomiSourceDescription") }

    init(
        id: String? = nil, baseUrl: String, name: String = "", username: String = "",
        password: String = "", authMode: String = "none"
    ) throws {
        let configuration = try SuwayomiConnectionConfiguration(
            baseUrl: baseUrl, username: username, password: password, authMode: authMode)

        model = SuwayomiPluginModel(
            id: id ?? configuration.baseURL.stablePluginID(prefix: "suwayomi"),
            baseUrl: configuration.baseURL.absoluteString, name: name, username: username,
            password: password, authMode: authMode, datetime: Date())
        session = SuwayomiSession(configuration: configuration)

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

    var configuredCredentials: Credentials {
        Credentials(
            username: model.username, password: model.password, mode: session.configuration.authMode
        )
    }

    func updateCredentials(_ credentials: Credentials, save: @MainActor () throws -> Void)
        async throws
    {
        let credentials = try credentials.validated()
        let configuration = try SuwayomiConnectionConfiguration(
            baseUrl: model.baseUrl, username: credentials.username, password: credentials.password,
            authMode: credentials.mode.rawValue)
        let candidate = SuwayomiSession(configuration: configuration)
        try await candidate.validateConnection()
        try Task.checkCancellation()

        let previousModel = model
        model.username = credentials.username
        model.password = credentials.password
        model.authMode = credentials.mode.rawValue
        do { try save() } catch {
            model = previousModel
            throw error
        }
        session = candidate
    }

    struct Credentials: Sendable {
        var username = ""
        var password = ""
        var mode: SuwayomiConnectionConfiguration.AuthMode = .none

        func validated() throws -> Self {
            if mode == .none { return Self() }
            guard !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw MankaiErrorCode.pluginSuwayomiInvalidCredentials.makeError()
            }
            return self
        }
    }

    // MARK: - Persistence and Sync

    private var authenticationURLValues: [ConfigValue] {
        [
            ConfigValue(key: "username", value: .string(model.username)),
            ConfigValue(key: "password", value: .string(model.password)),
            ConfigValue(key: "authMode", value: .string(model.authMode))
        ]
    }

    override func encodeURL() -> String {
        configuredURL(model.baseUrl, values: configValues + authenticationURLValues)!
    }

    override class func decodeURL(_ url: String, sourceId: String? = nil) async -> Plugin? {
        guard let configuration = PluginURLConfiguration(url) else { return nil }

        let values = configuration.configValues

        return try? SuwayomiPlugin(
            id: sourceId, baseUrl: configuration.baseURL.absoluteString, name: values["name"] ?? "",
            username: PluginURLConfiguration.credentialIdentifier(in: values) ?? "",
            password: values["password"] ?? "", authMode: values["authMode"] ?? "none")
    }

    private static func fromDataModel(_ model: SuwayomiPluginModel) throws -> SuwayomiPlugin {
        try SuwayomiPlugin(
            id: model.id, baseUrl: model.baseUrl, name: model.name, username: model.username,
            password: model.password, authMode: model.authMode)
    }

    override class func loadPlugins() -> [Plugin] {
        guard let db = DbService.shared.appDb else { return [] }

        do {
            return try db.read { db in
                try SuwayomiPluginModel.fetchAll(db)
                    .compactMap { model in
                        do { return try fromDataModel(model) } catch {
                            Logger.suwayomiPlugin.error(
                                "Failed to load Suwayomi plugin: \(model.id)", error: error)

                            return nil
                        }
                    }
            }
        } catch {
            Logger.suwayomiPlugin.error("Failed to load Suwayomi plugins", error: error)
            return []
        }
    }

    override class func loadStoredURL(_ id: String, in db: Database) throws -> String? {
        guard let model = try SuwayomiPluginModel.fetchOne(db, key: id) else { return nil }

        return try fromDataModel(model).encodeURL()
    }

    nonisolated override class func loadStoredDatetime(_ id: String, in db: Database) throws
        -> Date?
    { try SuwayomiPluginModel.fetchDatetime(id: id, in: db) }

    override class func deleteStoredPlugin(_ id: String, in db: Database) throws {
        _ = try SuwayomiPluginModel.filter(Column("id") == id).deleteAll(db)
    }

    override func savePlugin(db: Database? = nil, datetime: Date? = nil) throws {
        if let db {
            try savePlugin(in: db, datetime: datetime)
        } else {
            guard let dbPool = DbService.shared.appDb else {
                throw MankaiErrorCode.pluginSuwayomiDatabaseNotAvailable.makeError()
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
            throw MankaiErrorCode.pluginSuwayomiDatabaseNotAvailable.makeError()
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
        let mangas = try await session.mangaList(page: 1, query: query, statuses: [])
        var seen = Set<String>()
        return mangas.map(\.title).filter { seen.insert($0).inserted }
    }

    override func getList(page: UInt, filters: [FilterValue]) async throws -> [Manga] {
        let statusValue = filters["status"]?.stringValue
        return
            try await session.mangaList(
                page: page, query: nil, statuses: statuses(for: statusValue)
            )
            .map(manga)
    }

    override func search(_ query: String, page: UInt, filters: [FilterValue]) async throws
        -> [Manga]
    {
        let statusValue = filters["status"]?.stringValue
        let isAuthor = filters["isAuthor"]?.boolValue ?? false
        return
            try await session.mangaList(
                page: page, query: query, statuses: statuses(for: statusValue), isAuthor: isAuthor
            )
            .map(manga)
    }

    override func getMangas(_ ids: [String]) async throws -> [Manga] {
        try await session.mangas(ids: ids).map(manga)
    }

    override func getDetailedManga(_ id: String) async throws -> DetailedManga {
        let details = try await session.detailedManga(id: id)
        let series = details.manga
        let chapters = details.chapters.sorted {
            ($0.sourceOrder ?? $0.id) < ($1.sourceOrder ?? $1.id)
        }

        var result = DetailedManga()
        result.id = String(series.id)
        result.title = series.title
        result.cover = cover(series.id)
        result.status = status(series.status)
        result.latestChapter = series.latestChapter.map(chapter) ?? chapters.last.map(chapter)
        result.description = series.description
        result.externalLink = series.realUrl.flatMap {
            URL.normalizedHTTPURL($0, allowsQuery: true)?.absoluteString
        }
        result.updatedAt = series.lastFetchedAt.flatMap {
            $0.value > 0 ? Date(timeIntervalSince1970: $0.value) : nil
        }
        result.authors = authors(series)
        var seenGenres = Set<String>()
        result.genres = (series.genre ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seenGenres.insert($0).inserted }
        result.chapters = [
            ChapterGroup(title: String(localized: "series"), chapters: chapters.map(chapter))
        ]
        return result
    }

    override func getChapter(manga: DetailedManga, chapter: Chapter) async throws -> [ChapterImage]
    {
        let urls = try await session.pages(mangaId: manga.id, chapterId: chapter.id)
        return urls.map { ChapterImage(url: $0) }
    }

    override func getImage(_ image: ChapterImage) async throws -> Data {
        guard let url = URL.normalizedHTTPURL(image.url, allowsQuery: true) else {
            throw MankaiErrorCode.pluginSuwayomiInvalidUrl.makeError()
        }
        return try await session.image(url: url)
    }

    // MARK: - Metadata Mapping

    private func cover(_ id: Int) -> String {
        session.configuration.url(path: ["api", "v1", "manga", String(id), "thumbnail"])
            .absoluteString
    }

    private func authors(_ series: SuwayomiManga) -> [String] {
        var seen = Set<String>()
        return [series.author, series.artist].compactMap { $0 }
            .flatMap { $0.components(separatedBy: ",") }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    private func manga(_ series: SuwayomiManga) -> Manga {
        Manga(
            id: String(series.id), title: series.title, cover: cover(series.id),
            status: status(series.status), latestChapter: series.latestChapter.map(chapter),
            authors: authors(series), meta: nil)
    }

    private func chapter(_ chapter: SuwayomiChapter) -> Chapter {
        Chapter(id: String(chapter.id), title: chapter.name)
    }

    private func statuses(for status: String?) -> [String] {
        switch status { case "onGoing": ["ONGOING", "ON_HIATUS"] case "completed":
            ["COMPLETED", "PUBLISHING_FINISHED", "CANCELLED"]
            default: []
        }
    }

    private func status(_ value: String?) -> Status? {
        switch value?.uppercased() { case "UNKNOWN": .unknown case "ONGOING", "ON_HIATUS": .onGoing
            case "COMPLETED", "PUBLISHING_FINISHED", "CANCELLED": .completed
            default: nil
        }
    }
}
