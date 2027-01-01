//
//  KavitaPlugin.swift
//  mankai
//
//  Created by Travis XU on 9/10/2026.
//

import Foundation
import GRDB
import SwiftUI

final class KavitaPlugin: Plugin, Configurable, PluginCredentialConfigurable {
    private var model: KavitaPluginModel
    private var session: KavitaSession

    override class var syncType: String? { "kavita" }

    override class var typeName: String? { String(localized: "kavita") }

    override class var defaultIcon: PluginIcon { .asset("KavitaIcon") }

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

    override var searchFilters: [Filter] { statusFilters }

    override var id: String { model.id }

    override var name: String? {
        let name = model.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "Kavita (\(session.configuration.baseURL.host ?? ""))" : name
    }

    override var description: String? { String(localized: "kavitaSourceDescription") }

    init(
        id: String? = nil, baseUrl: String, name: String = "", username: String = "",
        password: String = "", apiKey: String = "", authMode: PasswordOrAPIKeyCredentials.Mode
    ) throws {
        let configuration = try KavitaConnectionConfiguration(
            baseUrl: baseUrl, username: username, password: password, apiKey: apiKey,
            authMode: authMode)

        model = KavitaPluginModel(
            id: id ?? configuration.baseURL.stablePluginID(prefix: "kavita"),
            baseUrl: configuration.baseURL.absoluteString, name: name, username: username,
            password: password, apiKey: apiKey, authMode: authMode.rawValue, datetime: Date())
        session = KavitaSession(configuration: configuration)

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
        let configuration = try KavitaConnectionConfiguration(
            baseUrl: model.baseUrl, username: credentials.username, password: credentials.password,
            apiKey: credentials.apiKey, authMode: credentials.authMode)
        let candidate = KavitaSession(configuration: configuration)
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

        return try? KavitaPlugin(
            id: sourceId, baseUrl: configuration.baseURL.absoluteString, name: values["name"] ?? "",
            username: credentials.username, password: credentials.password,
            apiKey: credentials.apiKey, authMode: credentials.authMode)
    }

    private static func fromDataModel(_ model: KavitaPluginModel) throws -> KavitaPlugin {
        guard let authMode = PasswordOrAPIKeyCredentials.Mode(rawValue: model.authMode) else {
            throw MankaiErrorCode.pluginKavitaInvalidCredentials.makeError()
        }

        return try KavitaPlugin(
            id: model.id, baseUrl: model.baseUrl, name: model.name, username: model.username,
            password: model.password, apiKey: model.apiKey, authMode: authMode)
    }

    override class func loadPlugins() -> [Plugin] {
        guard let db = DbService.shared.appDb else { return [] }

        do {
            return try db.read { db in
                try KavitaPluginModel.fetchAll(db)
                    .compactMap { model in
                        do { return try fromDataModel(model) } catch {
                            Logger.kavitaPlugin.error(
                                "Failed to load Kavita plugin: \(model.id)", error: error)

                            return nil
                        }
                    }
            }
        } catch {
            Logger.kavitaPlugin.error("Failed to load Kavita plugins", error: error)
            return []
        }
    }

    override class func loadStoredURL(_ id: String, in db: Database) throws -> String? {
        guard let model = try KavitaPluginModel.fetchOne(db, key: id) else { return nil }

        return try fromDataModel(model).encodeURL()
    }

    nonisolated override class func loadStoredDatetime(_ id: String, in db: Database) throws
        -> Date?
    { try KavitaPluginModel.fetchDatetime(id: id, in: db) }

    override class func deleteStoredPlugin(_ id: String, in db: Database) throws {
        _ = try KavitaPluginModel.filter(Column("id") == id).deleteAll(db)
    }

    override func savePlugin(db: Database? = nil, datetime: Date? = nil) throws {
        if let db {
            try savePlugin(in: db, datetime: datetime)
        } else {
            guard let dbPool = DbService.shared.appDb else {
                throw MankaiErrorCode.pluginKavitaDatabaseNotAvailable.makeError()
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
            throw MankaiErrorCode.pluginKavitaDatabaseNotAvailable.makeError()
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
        let series = try await session.seriesList(
            page: page, query: nil, statuses: statuses(for: statusValue))
        return try series.map { try manga($0, status: mangaStatus(for: statusValue)) }
    }

    override func search(_ query: String, page: UInt, filters: [FilterValue]) async throws
        -> [Manga]
    {
        let statusValue = filters["status"]?.stringValue
        let series = try await session.seriesList(
            page: page, query: query, statuses: statuses(for: statusValue))
        return try series.map { try manga($0, status: mangaStatus(for: statusValue)) }
    }

    override func getMangas(_ ids: [String]) async throws -> [Manga] {
        var mangas: [Manga] = []
        for id in ids {
            try Task.checkCancellation()
            do {
                let session = session
                async let seriesRequest = session.series(id: id)
                async let metadataRequest = session.metadata(seriesId: id)
                async let volumesRequest = session.volumes(seriesId: id)
                let (series, metadata, volumes) = try await (
                    seriesRequest, metadataRequest, volumesRequest
                )
                guard isReadable(series.format) else { continue }
                mangas.append(
                    try manga(
                        series, status: status(metadata.publicationStatus),
                        authors: authors(metadata), latestChapter: latestChapter(volumes)))
            } catch let error
                where (error as NSError).userInfo[MankaiErrorUserInfoKey.httpStatusCode] as? Int
                == 404
            {
                // Removed or inaccessible series should not prevent other titles from updating.
                continue
            }
        }
        return mangas
    }

    override func getDetailedManga(_ id: String) async throws -> DetailedManga {
        let session = session
        async let seriesRequest = session.series(id: id)
        async let metadataRequest = session.metadata(seriesId: id)
        async let volumesRequest = session.volumes(seriesId: id)
        let (series, metadata, volumes) = try await (seriesRequest, metadataRequest, volumesRequest)
        guard isReadable(series.format) else {
            throw MankaiErrorCode.pluginKavitaInvalidResponse.makeError()
        }

        var result = DetailedManga()
        result.id = String(series.id)
        result.title = title(series)
        result.cover = try cover(series.id)
        result.status = status(metadata.publicationStatus)
        result.latestChapter = latestChapter(volumes)
        result.description = metadata.summary
        result.externalLink = try session.configuration
            .url(path: ["library", String(series.libraryId), "series", String(series.id)])
            .absoluteString
        result.updatedAt = date(series.lastChapterAddedUtc ?? series.lastChapterAdded)
        result.authors = authors(metadata)
        var genres = Set<String>()
        result.genres = (metadata.genres ?? []).compactMap(\.title)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && genres.insert($0).inserted }
        result.chapters = chapterGroups(volumes)
        return result
    }

    override func getChapter(manga: DetailedManga, chapter: Chapter) async throws -> [ChapterImage]
    {
        let session = session
        let info = try await session.chapterInfo(chapterId: chapter.id)
        guard String(info.seriesId) == manga.id, isReadable(info.seriesFormat), info.pages > 0
        else { throw MankaiErrorCode.pluginKavitaInvalidResponse.makeError() }
        // Kavita page indexes are zero-based.
        return try (0..<info.pages)
            .map { page in
                let url = try session.configuration.url(
                    path: ["api", "Reader", "image"],
                    query: [
                        URLQueryItem(name: "chapterId", value: chapter.id),
                        URLQueryItem(name: "page", value: String(page)),
                        URLQueryItem(name: "extractPdf", value: "true")
                    ])
                return ChapterImage(url: url.absoluteString)
            }
    }

    override func getImage(_ image: ChapterImage) async throws -> Data {
        guard let url = URL.normalizedHTTPURL(image.url, allowsQuery: true) else {
            throw MankaiErrorCode.pluginKavitaInvalidUrl.makeError()
        }
        return try await session.image(url: url)
    }

    // MARK: - Metadata Mapping

    private func isReadable(_ format: Int) -> Bool { [0, 1, 4].contains(format) }

    private func title(_ series: KavitaSeries) -> String {
        [series.localizedName, series.name].compactMap { $0 }.first { !$0.isEmpty }
            ?? String(series.id)
    }

    private func cover(_ id: Int) throws -> String {
        try session.configuration
            .url(
                path: ["api", "Image", "series-cover"],
                query: [URLQueryItem(name: "seriesId", value: String(id))]
            )
            .absoluteString
    }

    private func authors(_ metadata: KavitaSeriesMetadata) -> [String] {
        var authors = Set<String>()
        return (metadata.writers ?? []).compactMap(\.name)
            .filter { !$0.isEmpty && authors.insert($0).inserted }
    }

    private func manga(
        _ series: KavitaSeries, status: Status? = nil, authors: [String]? = nil,
        latestChapter: Chapter? = nil
    ) throws -> Manga {
        Manga(
            id: String(series.id), title: title(series), cover: try cover(series.id),
            status: status, latestChapter: latestChapter, authors: authors, meta: nil)
    }

    private func chapter(_ chapter: KavitaChapter) -> Chapter {
        let title = [chapter.titleName, chapter.title, chapter.range, chapter.number]
            .compactMap { $0 }.first { !$0.isEmpty }
        return Chapter(id: String(chapter.id), title: title ?? String(chapter.id))
    }

    private func orderedVolumes(_ volumes: [KavitaVolume]) -> [KavitaVolume] {
        volumes.sorted {
            $0.sortNumber == $1.sortNumber ? $0.id < $1.id : $0.sortNumber < $1.sortNumber
        }
    }

    private func orderedChapters(_ chapters: [KavitaChapter]) -> [KavitaChapter] {
        chapters.filter { $0.pages > 0 }
            .sorted {
                $0.sortNumber == $1.sortNumber ? $0.id < $1.id : $0.sortNumber < $1.sortNumber
            }
    }

    private func latestChapter(_ volumes: [KavitaVolume]) -> Chapter? {
        let chapters = orderedVolumes(volumes).flatMap { orderedChapters($0.chapters ?? []) }
        return (chapters.last { !$0.isSpecial } ?? chapters.last).map(chapter)
    }

    private func chapterGroups(_ volumes: [KavitaVolume]) -> ChapterGroups {
        var groups: ChapterGroups = []
        var specials: [KavitaChapter] = []
        var seen = Set<Int>()
        for volume in orderedVolumes(volumes) {
            let chapters = orderedChapters(volume.chapters ?? [])
                .filter { seen.insert($0.id).inserted }
            specials += chapters.filter(\.isSpecial)
            let regular = chapters.filter { !$0.isSpecial }
            guard !regular.isEmpty else { continue }
            let title =
                volume.sortNumber == 0
                ? String(localized: "series")
                : "\(String(localized: "volume")) \(volume.name ?? String(volume.sortNumber))"
            groups.append(
                ChapterGroup(id: String(volume.id), title: title, chapters: regular.map(chapter)))
        }
        if !specials.isEmpty {
            groups.append(
                ChapterGroup(
                    id: "specials", title: String(localized: "extra"),
                    chapters: orderedChapters(specials).map(chapter)))
        }
        return groups
    }

    private func statuses(for status: String?) -> [Int] {
        switch status { case "onGoing": [0, 1] case "completed": [2, 3, 4] default: []
        }
    }

    private func mangaStatus(for status: String?) -> Status? {
        switch status { case "onGoing": .onGoing case "completed": .completed default: nil
        }
    }

    private func status(_ value: Int?) -> Status? {
        switch value { case 0, 1: .onGoing case 2, 3, 4: .completed default: nil
        }
    }

    private func date(_ value: String?) -> Date? {
        guard let value else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        // Kavita also returns UTC dates without a timezone suffix on older versions.
        let normalized =
            value.range(of: #"([zZ]|[+-]\d{2}:\d{2})$"#, options: .regularExpression) == nil
            ? value + "Z" : value
        if let date = formatter.date(from: normalized) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: normalized)
    }
}
