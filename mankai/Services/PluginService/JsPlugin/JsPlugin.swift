//
//  JsPlugin.swift
//  mankai
//
//  Created by Travis XU on 21/6/2025.
//

import Foundation
import GRDB
import SwiftUI

enum ScriptType: String {
    case isOnline
    case loginBasic
    case loginWeb
    case isLoggedIn
    case logout
    case getSuggestion
    case search
    case getList
    case getMangas
    case getMangaUpdates
    case getDetailedManga
    case getChapter
    case getImage
}

final class JsPlugin: Plugin, Configurable, PluginLoginSource {
    override class var syncType: String? { "js" }

    override class var typeName: String? { String(localized: "js") }

    override class var defaultIcon: PluginIcon { .text("JS") }

    override class var defaultColor: Color {
        Color(.sRGB, red: 0xEF / 255.0, green: 0xD8 / 255.0, blue: 0x1C / 255.0)
    }

    override class func addSourceView(onAdd: @escaping @MainActor (Plugin) -> Void) -> AnyView {
        AnyView(JsPluginSetupView(onAdd: onAdd))
    }

    override class var typeCapabilities: [PluginTypeCapability] {
        [.urlDecoding, .cache, .download]
    }

    // MARK: - Metadata

    private var _id: String
    private var _name: String?
    private var _version: String?
    private var _description: String?
    private var _authors: [String]
    private var _repository: String?
    private var _icon: String?
    private var _homePage: String?
    private var _availableGenres: [Genre]
    private var _availableCustomGenres: [String]
    private var _availableCustomSorts: [String]
    private var _configs: [Config]
    private var _cooldown: Cooldown?
    private var _capabilities: [PluginCapability]
    private var _localizations: [String: PluginLocalization]?

    private var localization: PluginLocalization? {
        _localizations?.localization(for: Bundle.main.preferredLocalizations.first)
    }

    override var id: String { _id }

    override var name: String? { localization?.name ?? _name }

    override var version: String? { _version }

    override var description: String? { localization?.description ?? _description }

    override var authors: [String] { localization?.authors ?? _authors }

    override var repository: String? { localization?.repository ?? _repository }

    override var icon: String? { localization?.icon ?? _icon }

    override var color: Color { Self.defaultColor }

    override var homePage: String? { localization?.homePage ?? _homePage }

    override var availableGenres: [SourceGenre] {
        SourceGenre.options(
            builtIn: _availableGenres,
            custom: localization?.availableCustomGenres ?? _availableCustomGenres)
    }

    override var availableSorts: [SourceSort] {
        SourceSort.options(custom: localization?.availableCustomSorts ?? _availableCustomSorts)
    }

    var configs: [Config] { _configs.localized(with: localization?.configs) }

    lazy var _configValues: [String: ConfigValue] = {
        var configValues: [String: ConfigValue] = [:]
        for config in configs {
            configValues[config.key] = ConfigValue(key: config.key, value: config.defaultValue)
        }
        return configValues
    }()

    var configValues: [ConfigValue] { Array(_configValues.values) }

    override var cooldown: Cooldown? { _cooldown }

    override var capabilities: [PluginCapability] {
        _capabilities.filter { $0 != .sync && $0 != .urlEncoding } + [.sync]
            + (encodedURL != nil ? [.urlEncoding] : [])
    }

    private var _getImageHeaders: [String: String]?
    private var _updatesUrl: String?
    var updatesUrl: String? { _updatesUrl }
    private var sourceURL: String?
    private var encodedURL: String? {
        (sourceURL ?? updatesUrl).flatMap { configuredURL($0, values: configValues) }
    }

    override func encodeURL() -> String { encodedURL! }

    // MARK: - Authentication

    private(set) var authentication: AuthSettings?

    var configuredIdentifier: String { "" }
    var configuredPassword: String { "" }

    var webLoginURL: URL? {
        guard authentication?.method == .web, let endpoint = authentication?.url else { return nil }

        return URL.normalizedHTTPURL(endpoint, allowsQuery: true, allowsFragment: true)
    }

    // MARK: - Methods Scripts

    private var _scripts: [ScriptType: String]
    private var _funcName: [ScriptType: String] = [:]
    private var _scriptsNoExport: [ScriptType: String] = [:]

    // MARK: - Init

    private init?(
        id: String, name: String? = nil, version: String? = nil, description: String? = nil,
        authors: [String] = [], repository: String? = nil, icon: String? = nil,
        homePage: String? = nil, updatesUrl: String? = nil, availableGenres: [Genre] = [],
        availableCustomGenres: [String] = [], availableCustomSorts: [String] = [],
        scripts: [ScriptType: String] = [:], authentication: AuthSettings?, configs: [Config] = [],
        getImageHeaders: [String: String]? = nil, cooldown: Cooldown? = nil,
        capabilities: [PluginCapability] = PluginCapability.defaultCapabilities,
        localizations: [String: PluginLocalization]? = nil
    ) {
        Logger.jsPlugin.debug("Initializing JsPlugin: \(id)")
        _id = id
        _name = name
        _version = version
        _description = description
        _authors = authors
        _repository = repository
        _icon = icon
        _homePage = homePage
        _updatesUrl = updatesUrl
        _availableGenres = availableGenres
        _availableCustomGenres = availableCustomGenres
        _availableCustomSorts = availableCustomSorts
        _configs = configs
        _getImageHeaders = getImageHeaders
        _cooldown = cooldown
        _capabilities = capabilities
        _localizations = localizations
        self.authentication = authentication

        _scripts = scripts
        super.init()

        for (scriptType, script) in scripts {
            guard
                let regex = try? NSRegularExpression(
                    pattern: #"export\s*\{\s*([\w$]+)\s+as\s+default\s*\}\s*;?"#, options: []),
                let match = regex.firstMatch(
                    in: script, options: [], range: NSRange(location: 0, length: script.utf16.count)
                ), let funcRange = Range(match.range(at: 1), in: script)
            else {
                Logger.jsPlugin.error("Invalid script format for \(scriptType.rawValue)")
                return nil
            }

            let funcName = String(script[funcRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanedScript = regex.stringByReplacingMatches(
                in: script, options: [], range: NSRange(location: 0, length: script.utf16.count),
                withTemplate: "")

            _funcName[scriptType] = funcName
            _scriptsNoExport[scriptType] = cleanedScript
        }
    }

    private func setConfigValues(_ configValues: [ConfigValue]) {
        for configValue in configValues { _configValues[configValue.key] = configValue }
    }

    func getConfig(_ key: String) -> Any { _configValues[key]!.value }

    func setConfig(key: String, value: Any) throws {
        _configValues[key] = ConfigValue(key: key, value: value)
        objectWillChange.send()
    }

    func resetConfigs() throws {
        _configValues = [:]
        for config in configs {
            _configValues[config.key] = ConfigValue(key: config.key, value: config.defaultValue)
        }
        objectWillChange.send()
    }

    static func fromJson(_ json: [String: Any]) -> JsPlugin? {
        guard let metadata = try? JsPluginModel.Metadata.decoded(from: json) else { return nil }

        return fromMetadata(metadata)
    }

    private static func fromMetadata(_ metadata: JsPluginModel.Metadata) -> JsPlugin? {
        let scripts = metadata.scripts.reduce(into: [ScriptType: String]()) { result, entry in
            if let scriptType = ScriptType(rawValue: entry.key) { result[scriptType] = entry.value }
        }

        return JsPlugin(
            id: metadata.id, name: metadata.name, version: metadata.version,
            description: metadata.description, authors: metadata.authors,
            repository: metadata.repository, icon: metadata.icon, homePage: metadata.homePage,
            updatesUrl: metadata.updatesUrl, availableGenres: metadata.availableGenres,
            availableCustomGenres: metadata.availableCustomGenres,
            availableCustomSorts: metadata.availableCustomSorts, scripts: scripts,
            authentication: metadata.authentication, configs: metadata.configs,
            getImageHeaders: metadata.getImageHeaders, cooldown: metadata.cooldown,
            capabilities: metadata.capabilities, localizations: metadata.localizations)
    }

    override class func decodeURL(_ url: String, sourceId: String? = nil) async -> Plugin? {
        await fromUrl(url, sourceId: sourceId)
    }

    static func fromUrl(_ urlString: String, sourceId: String? = nil) async -> JsPlugin? {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed) else { return nil }

        guard let (data, _) = try? await URLSession.shared.data(from: url) else { return nil }

        guard let metadata = try? JsPluginModel.Metadata.decoded(from: data),
            let plugin = fromMetadata(metadata)
        else { return nil }

        let configMap = Dictionary(uniqueKeysWithValues: plugin.configs.map { ($0.key, $0) })
        let queryItems = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []

        var matchedConfigValues: [ConfigValue] = []
        for item in queryItems {
            guard let config = configMap[item.name] else { continue }
            let parsedValue = config.type.parseValue(item.value ?? "")
            matchedConfigValues.append(ConfigValue(key: item.name, value: parsedValue))
        }

        if !matchedConfigValues.isEmpty { plugin.setConfigValues(matchedConfigValues) }

        plugin.sourceURL = trimmed
        if let sourceId { plugin._id = sourceId }

        return plugin
    }

    static func fromDataModel(_ jsPluginModel: JsPluginModel) -> JsPlugin? {
        let plugin = fromMetadata(jsPluginModel.meta)
        plugin?.sourceURL = jsPluginModel.sourceURL
        plugin?._id = jsPluginModel.id

        plugin?.setConfigValues(jsPluginModel.configValues)

        return plugin
    }

    override class func loadStoredURL(_ id: String, in db: Database) throws -> String? {
        guard let row = try JsPluginModel.filter(key: id).asRequest(of: Row.self).fetchOne(db),
            let model = try? JsPluginModel(row: row)
        else { return nil }
        return fromDataModel(model)?.encodedURL
    }

    override class func deleteStoredPlugin(_ id: String, in db: Database) throws {
        _ = try JsPluginModel.filter(Column("id") == id).deleteAll(db)
    }

    override class func loadPlugins() -> [Plugin] {
        Logger.jsPlugin.debug("Loading JS plugins")
        guard let dbPool = DbService.shared.appDb else {
            Logger.jsPlugin.error("Database not available")
            return []
        }

        var results: [JsPlugin] = []

        do {
            try dbPool.read { db in
                let jsPluginModels = try JsPluginModel.all().asRequest(of: Row.self).fetchAll(db)
                    .compactMap { try? JsPluginModel(row: $0) }

                for jsPluginModel in jsPluginModels {
                    if let jsPlugin = JsPlugin.fromDataModel(jsPluginModel) {
                        results.append(jsPlugin)
                    }
                }
            }
        } catch { Logger.jsPlugin.error("Failed to load plugins from GRDB", error: error) }

        Task { for plugin in results { await plugin.checkForUpdates() } }
        return results
    }

    // MARK: - Methods

    override func savePlugin(db: Database? = nil) throws {
        Logger.jsPlugin.debug("Saving plugin: \(id)")
        if let db {
            try makeModel().save(db)
            return
        }
        guard let dbPool = DbService.shared.appDb else {
            throw MankaiErrorCode.pluginJavascriptDatabaseNotAvailable.makeError()
        }

        let model = makeModel()
        try dbPool.write { db in try model.save(db) }
    }

    private func makeModel() -> JsPluginModel {
        let scriptsDict = _scripts.reduce(into: [String: String]()) { dict, pair in
            dict[pair.key.rawValue] = pair.value
        }

        let metadata = JsPluginModel.Metadata(
            id: id, name: _name, version: version, description: _description, authors: _authors,
            repository: _repository, icon: _icon, homePage: _homePage, updatesUrl: updatesUrl,
            availableGenres: _availableGenres, availableCustomGenres: _availableCustomGenres,
            availableCustomSorts: _availableCustomSorts, authentication: authentication,
            scripts: scriptsDict, configs: _configs, getImageHeaders: _getImageHeaders,
            cooldown: cooldown,
            capabilities: _capabilities.filter { $0 != .sync && $0 != .urlEncoding },
            localizations: _localizations)
        return JsPluginModel(
            id: id, meta: metadata, configValues: Array(_configValues.values), sourceURL: sourceURL)
    }

    override func deletePlugin() throws {
        Logger.jsPlugin.debug("Deleting plugin: \(id)")
        guard let dbPool = DbService.shared.appDb else {
            throw MankaiErrorCode.pluginJavascriptDatabaseNotAvailable.makeError()
        }

        let sourceId = id
        try dbPool.write { db in try Self.deleteStoredPlugin(sourceId, in: db) }
    }

    override func authenticationView(save: @escaping @MainActor () throws -> Void) -> AnyView? {
        guard authentication != nil else { return nil }

        return AnyView(PluginLoginView(plugin: self, onAuthenticated: save))
    }

    func loggedIn() async throws -> Bool {
        Logger.jsPlugin.debug("Checking isLoggedIn for plugin: \(id)")
        guard authentication != nil else { return false }
        guard _scripts[.isLoggedIn] != nil else {
            throw MankaiErrorCode.authInvalidResponse.makeError()
        }

        let script = "\(_scriptsNoExport[.isLoggedIn]!) return await \(_funcName[.isLoggedIn]!)();"
        let result = try await JsRuntime.shared.execute(script, plugin: self)

        try Task.checkCancellation()
        guard let isLoggedIn = result as? Bool else {
            throw MankaiErrorCode.authInvalidResponse.makeError()
        }

        return isLoggedIn
    }

    func login(identifier: String, password: String, save: () throws -> Void) async throws {
        Logger.jsPlugin.debug("Checking basic login for plugin: \(id)")
        guard authentication?.method == .basic else { throw CancellationError() }
        guard _scripts[.loginBasic] != nil else {
            throw MankaiErrorCode.authInvalidResponse.makeError()
        }

        let identifier = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        let argumentList = javascriptArguments([
            JsRuntime.javascriptStringLiteral(identifier),
            JsRuntime.javascriptStringLiteral(password)
        ])
        let script =
            "\(_scriptsNoExport[.loginBasic]!) return await \(_funcName[.loginBasic]!)(\(argumentList));"
        let result = try await JsRuntime.shared.execute(script, plugin: self)

        try Task.checkCancellation()
        guard let accepted = result as? Bool else {
            throw MankaiErrorCode.authInvalidResponse.makeError()
        }
        guard accepted else { throw MankaiErrorCode.authInvalidCredentials.makeError() }

        try save()
    }

    func webLogin(save: @escaping @MainActor () throws -> Void) throws -> WebLoginPage.Login {
        guard let url = webLoginURL else { throw MankaiErrorCode.authInvalidUrl.makeError() }

        guard let source = _scriptsNoExport[.loginWeb], let function = _funcName[.loginWeb] else {
            throw MankaiErrorCode.authInvalidResponse.makeError()
        }

        let homeURL = _homePage.flatMap {
            URL.normalizedHTTPURL($0, allowsQuery: true, allowsFragment: true)
        }
        let callbackURLs = [url] + (homeURL.map { [$0] } ?? [])

        return WebLoginPage.Login(url: url) { cookies in
            Logger.jsPlugin.debug("Checking web login for plugin: \(self.id)")

            let values = cookies.compactMap { cookie -> [String: Any]? in
                // Keep cookies from unrelated sign-in providers in the browser.
                guard
                    callbackURLs.contains(where: { endpoint in
                        guard let host = endpoint.host?.lowercased(),
                            !cookie.isSecure || endpoint.scheme == "https"
                        else { return false }

                        let domain = cookie.domain.lowercased()
                        return domain.hasPrefix(".")
                            ? host == String(domain.dropFirst()) || host.hasSuffix(domain)
                            : host == domain
                    }), cookie.expiresDate.map({ $0 > Date() }) ?? true
                else { return nil }

                var value: [String: Any] = [
                    "name": cookie.name, "value": cookie.value, "domain": cookie.domain,
                    "path": cookie.path, "secure": cookie.isSecure, "httpOnly": cookie.isHTTPOnly
                ]
                if let expires = cookie.expiresDate {
                    value["expires"] = expires.timeIntervalSince1970
                }
                return value
            }

            let cookiesJson = try JSONSerialization.data(withJSONObject: values)
            let cookiesString = String(data: cookiesJson, encoding: .utf8) ?? "[]"
            let script = "\(source) return await \(function)(\(cookiesString));"
            let result = try await JsRuntime.shared.execute(script, plugin: self)

            try Task.checkCancellation()
            guard let accepted = result as? Bool else {
                throw MankaiErrorCode.authInvalidResponse.makeError()
            }
            guard accepted else { return false }

            try save()
            return true
        }
    }

    func logout(save: () throws -> Void) async throws {
        Logger.jsPlugin.debug("Logging out of plugin: \(id)")
        guard authentication != nil, _scripts[.logout] != nil else {
            throw MankaiErrorCode.authInvalidResponse.makeError()
        }

        let script = "\(_scriptsNoExport[.logout]!) await \(_funcName[.logout]!)();"
        _ = try await JsRuntime.shared.execute(script, plugin: self)

        try Task.checkCancellation()

        guard try await loggedIn() == false else {
            throw MankaiErrorCode.authInvalidResponse.makeError()
        }

        try save()
    }

    override func isOnline() async throws -> Bool {
        Logger.jsPlugin.debug("Checking isOnline for plugin: \(id)")
        if _scripts[.isOnline] == nil { fatalError("Script for isOnline is not defined") }

        let script = "\(_scriptsNoExport[.isOnline]!) return await \(_funcName[.isOnline]!)();"
        let result = try await JsRuntime.shared.execute(script, plugin: self)

        guard let isOnline = result as? Bool else {
            throw MankaiErrorCode.pluginJavascriptInvalidResultFormatForIsOnline.makeError()
        }

        return isOnline
    }

    override func getSuggestions(_ query: String) async throws -> [String] {
        Logger.jsPlugin.debug("Getting suggestions for query: \(query) (plugin: \(id))")

        if _scripts[.getSuggestion] == nil { fatalError("Script for getSuggestion is not defined") }

        let script =
            "\(_scriptsNoExport[.getSuggestion]!) return await \(_funcName[.getSuggestion]!)(\(JsRuntime.javascriptStringLiteral(query)));"
        let result = try await JsRuntime.shared.execute(script, plugin: self)

        guard let suggestions = result as? [String] else {
            throw MankaiErrorCode.pluginJavascriptInvalidResultFormatForSuggestions.makeError()
        }

        return suggestions
    }

    override func search(
        _ query: String, page: UInt, genre: SourceGenre, status: SourceStatusFilter?,
        isAuthor: Bool, sortBy: SourceSort
    ) async throws -> [Manga] {
        Logger.jsPlugin.debug(
            "Searching for: \(query), page: \(page), genre: \(genre.customValue ?? genre.value ?? "-"), status: \(status?.mangaStatus.localizedName ?? "-"), isAuthor: \(isAuthor) (plugin: \(id))"
        )

        if _scripts[.search] == nil { fatalError("Script for search is not defined") }

        let argumentList = javascriptArguments([
            JsRuntime.javascriptStringLiteral(query), String(page),
            genre.value.map { JsRuntime.javascriptStringLiteral($0) },
            status.map { String($0.rawValue) }, String(isAuthor),
            genre.customValue.map { JsRuntime.javascriptStringLiteral($0) },
            sortBy.value.map { JsRuntime.javascriptStringLiteral($0) },
            sortBy.customValue.map { JsRuntime.javascriptStringLiteral($0) }
        ])
        let script =
            "\(_scriptsNoExport[.search]!) return await \(_funcName[.search]!)(\(argumentList));"
        let result = try await JsRuntime.shared.execute(script, plugin: self)

        guard let mangas = result as? [Any] else {
            throw MankaiErrorCode.pluginJavascriptInvalidResultFormatForMangas.makeError()
        }

        return mangas.compactMap { Manga(from: $0) }
    }

    override func getList(
        page: UInt, genre: SourceGenre, status: SourceStatusFilter?, sortBy: SourceSort
    ) async throws -> [Manga] {
        Logger.jsPlugin.debug(
            "Getting list, page: \(page), genre: \(genre.customValue ?? genre.value ?? "-"), status: \(status?.mangaStatus.localizedName ?? "-") (plugin: \(id))"
        )

        if _scripts[.getList] == nil { fatalError("Script for getList is not defined") }

        let argumentList = javascriptArguments([
            String(page), genre.value.map { JsRuntime.javascriptStringLiteral($0) },
            status.map { String($0.rawValue) },
            genre.customValue.map { JsRuntime.javascriptStringLiteral($0) },
            sortBy.value.map { JsRuntime.javascriptStringLiteral($0) },
            sortBy.customValue.map { JsRuntime.javascriptStringLiteral($0) }
        ])
        let script =
            "\(_scriptsNoExport[.getList]!) return await \(_funcName[.getList]!)(\(argumentList));"
        let result = try await JsRuntime.shared.execute(script, plugin: self)

        guard let mangas = result as? [Any] else {
            throw MankaiErrorCode.pluginJavascriptInvalidResultFormatForMangas.makeError()
        }

        return mangas.compactMap { Manga(from: $0) }
    }

    private func javascriptArguments(_ arguments: [String?]) -> String {
        guard let lastArgument = arguments.lastIndex(where: { $0 != nil }) else { return "" }
        // Preserve positional slots only when a later argument is present.
        return arguments[...lastArgument].map { $0 ?? "null" }.joined(separator: ",")
    }

    override func getMangas(_ ids: [String]) async throws -> [Manga] {
        Logger.jsPlugin.debug("Getting \(ids.count) mangas (plugin: \(id))")
        if _scripts[.getMangas] == nil { fatalError("Script for getMangas is not defined") }

        let idsJson = try ids.encodedData()
        let idsString = String(data: idsJson, encoding: .utf8) ?? "[]"

        let script =
            "\(_scriptsNoExport[.getMangas]!) return await \(_funcName[.getMangas]!)(\(idsString));"
        let result = try await JsRuntime.shared.execute(script, plugin: self)

        guard let mangas = result as? [Any] else {
            throw MankaiErrorCode.pluginJavascriptInvalidResultFormatForMangas.makeError()
        }

        return mangas.compactMap { Manga(from: $0) }
    }

    override func getMangaUpdates(_ mangas: [MangaUpdateRequest]) async throws -> [Manga] {
        Logger.jsPlugin.debug("Checking updates for \(mangas.count) mangas (plugin: \(id))")
        guard supports(.mangaUpdates) else { return try await super.getMangaUpdates(mangas) }

        if _scripts[.getMangaUpdates] == nil {
            fatalError("Script for getMangaUpdates is not defined")
        }

        let mangasJson = try mangas.encodedData()
        let mangasString = String(data: mangasJson, encoding: .utf8) ?? "[]"
        let script =
            "\(_scriptsNoExport[.getMangaUpdates]!) return await \(_funcName[.getMangaUpdates]!)(\(mangasString));"
        let result = try await JsRuntime.shared.execute(script, plugin: self)

        guard let updates = result as? [Any] else {
            throw MankaiErrorCode.pluginJavascriptInvalidResultFormatForMangas.makeError()
        }

        return updates.compactMap { Manga(from: $0) }
    }

    override func getDetailedManga(_ id: String) async throws -> DetailedManga {
        Logger.jsPlugin.debug("Getting detailed manga: \(id) (plugin: \(self.id))")

        if _scripts[.getDetailedManga] == nil {
            fatalError("Script for getDetailedManga is not defined")
        }

        let script =
            "\(_scriptsNoExport[.getDetailedManga]!) return await \(_funcName[.getDetailedManga]!)(\(JsRuntime.javascriptStringLiteral(id)));"
        let result = try await JsRuntime.shared.execute(script, plugin: self)

        guard let detailedMangaJson = result as? [String: Any],
            let detailedMangaResult = try? DetailedManga.decoded(from: detailedMangaJson)
        else {
            throw MankaiErrorCode.pluginJavascriptInvalidResultFormatForDetailedManga.makeError()
        }

        return detailedMangaResult
    }

    override func getChapter(manga: DetailedManga, chapter: Chapter) async throws -> [String] {
        Logger.jsPlugin.debug("Getting chapter: \(chapter.id) (plugin: \(id))")

        if _scripts[.getChapter] == nil { fatalError("Script for getChapter is not defined") }

        let mangaJson = try manga.encodedData()
        let chapterJson = try chapter.encodedData()

        guard let mangaString = String(data: mangaJson, encoding: .utf8),
            let chapterString = String(data: chapterJson, encoding: .utf8)
        else { throw MankaiErrorCode.pluginJavascriptInvalidMangaOrChapterFormat.makeError() }

        let script =
            "\(_scriptsNoExport[.getChapter]!) return await \(_funcName[.getChapter]!)(\(mangaString),\(chapterString));"
        let result = try await JsRuntime.shared.execute(script, plugin: self)

        guard let images = result as? [String] else {
            throw MankaiErrorCode.pluginJavascriptInvalidResultFormatForImages.makeError()
        }

        return images
    }

    override func getImage(_ url: String) async throws -> Data {
        Logger.jsPlugin.debug("Getting image: \(url) (plugin: \(id))")

        if let headers = _getImageHeaders {
            return try await requestImage(url: url, headers: headers)
        }

        if _scripts[.getImage] == nil { fatalError("Script for getImage is not defined") }

        let script =
            "\(_scriptsNoExport[.getImage]!) return await \(_funcName[.getImage]!)(\(JsRuntime.javascriptStringLiteral(url)));"
        let result = try await JsRuntime.shared.execute(script, plugin: self)

        if let imageBase64Encoded = result as? String {
            guard let imageData = Data(base64Encoded: imageBase64Encoded) else {
                throw MankaiErrorCode.pluginJavascriptInvalidBase64StringForImage.makeError()
            }

            return imageData
        }

        guard let proxyRequest = result as? [String: Any],
            let proxyUrl = proxyRequest["url"] as? String,
            let headers = proxyRequest["headers"] as? [String: String]
        else { throw MankaiErrorCode.pluginJavascriptInvalidResultFormatForImage.makeError() }

        return try await requestImage(url: proxyUrl, headers: headers)
    }

    private func requestImage(url: String, headers: [String: String]) async throws -> Data {
        guard let url = URL(string: url) else {
            throw MankaiErrorCode.pluginJavascriptInvalidUrl.makeError()
        }

        var request = URLRequest(url: url)
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }

        let (data, response) = try await URLSession.shared.data(for: request)
        if let response = response as? HTTPURLResponse, !(200...299).contains(response.statusCode) {
            throw MankaiErrorCode.pluginImageRequestFailed.makeError(
                additionalUserInfo: MankaiErrorUserInfoKey.httpResponseInfo(response))
        }

        return data
    }

    func checkForUpdates() async {
        guard let updatesUrl = updatesUrl else { return }

        Logger.jsPlugin.info("Checking for updates for plugin: \(id)")

        guard let newPlugin = await JsPlugin.fromUrl(updatesUrl) else {
            Logger.jsPlugin.error("Failed to fetch update for plugin: \(id)")
            return
        }

        if newPlugin.version != version {
            Logger.jsPlugin.info(
                "Updating plugin: \(id) from version \(version ?? "nil") to \(newPlugin.version ?? "nil")"
            )

            do {
                _name = newPlugin._name
                _version = newPlugin._version
                _description = newPlugin._description
                _authors = newPlugin._authors
                _repository = newPlugin._repository
                _icon = newPlugin._icon
                _homePage = newPlugin._homePage
                _availableGenres = newPlugin._availableGenres
                _availableCustomGenres = newPlugin._availableCustomGenres
                _availableCustomSorts = newPlugin._availableCustomSorts
                _configs = newPlugin._configs
                _cooldown = newPlugin._cooldown
                _capabilities = newPlugin._capabilities
                _localizations = newPlugin._localizations
                if authentication != newPlugin.authentication { objectWillChange.send() }
                authentication = newPlugin.authentication

                _updatesUrl = newPlugin._updatesUrl
                _getImageHeaders = newPlugin._getImageHeaders

                _scripts = newPlugin._scripts
                _funcName = newPlugin._funcName
                _scriptsNoExport = newPlugin._scriptsNoExport

                try PluginService.shared.savePlugin(self)
                Logger.jsPlugin.info("Plugin updated successfully: \(id)")
            } catch { Logger.jsPlugin.error("Failed to save updated plugin: \(id)", error: error) }
        } else {
            Logger.jsPlugin.info("Plugin is up to date: \(id)")
        }
    }
}

private struct JsPluginSetupView: View {
    let onAdd: @MainActor (Plugin) -> Void

    @State private var useJson = false
    @State private var jsonInput = ""
    @State private var urlInput = ""

    var body: some View {
        AuthenticatingPluginSetupForm(
            title: "js", canSubmit: useJson ? !jsonInput.isEmpty : !urlInput.isEmpty,
            load: loadPlugin, onAdd: onAdd
        ) {
            Section("jsPluginSettings") {
                Toggle("useJson", isOn: $useJson)
                if useJson {
                    TextField("json", text: $jsonInput).textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } else {
                    TextField("pluginLink", text: $urlInput).keyboardType(.URL)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                }
            }
        }
    }

    private func loadPlugin() async throws -> any Plugin & PluginLoginSource {
        let plugin: JsPlugin?
        if useJson {
            plugin = jsonInput.data(using: .utf8)
                .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
                .flatMap { JsPlugin.fromJson($0) }
        } else {
            plugin = await JsPlugin.fromUrl(urlInput)
        }

        try Task.checkCancellation()
        guard let plugin else {
            throw MankaiErrorCode.browseInvalidPlugin.makeError(
                messageOverride: String(localized: "failedToParseSource"))
        }
        return plugin
    }
}
