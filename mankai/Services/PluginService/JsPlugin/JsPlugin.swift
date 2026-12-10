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
    case loginOAuth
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

    private let _id: String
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

    var browserLoginURL: URL? {
        guard let authentication, authentication.method.usesBrowser else { return nil }
        if authentication.method == .oauth { return try? authentication.oauthConfiguration().url }
        guard let endpoint = authentication.url else { return nil }

        return URL.normalizedHTTPURL(endpoint, allowsQuery: true, allowsFragment: true)
    }

    // MARK: - Methods Scripts

    private var _scripts: [ScriptType: String]
    private var runtime: JsRuntime?

    private func getRuntime() -> JsRuntime {
        if let runtime { return runtime }
        let runtime = JsRuntime(pluginID: id, scripts: _scripts, configs: configValues)
        self.runtime = runtime
        return runtime
    }

    private func execute(_ script: ScriptType, _ arguments: [Any?] = []) async throws -> Any? {
        do {
            return try await getRuntime()
                .execute(script, arguments: arguments, configs: configValues)
        } catch  where MankaiErrorCode.authSignInRequired.matches(error) {
            switch script { case .isLoggedIn, .loginBasic, .loginWeb, .loginOAuth, .logout: break
                default: showSignInNotification()
            }
            throw error
        }
    }

    // MARK: - Init

    private init(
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

    private static func fromMetadata(_ metadata: JsPluginModel.Metadata, sourceId: String? = nil)
        -> JsPlugin?
    {
        if let authentication = metadata.authentication, authentication.method == .oauth,
            (try? authentication.oauthConfiguration()) == nil
        {
            return nil
        }

        let scripts = metadata.scripts.reduce(into: [ScriptType: String]()) { result, entry in
            if let scriptType = ScriptType(rawValue: entry.key) { result[scriptType] = entry.value }
        }

        return JsPlugin(
            id: sourceId ?? metadata.id, name: metadata.name, version: metadata.version,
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
            let plugin = fromMetadata(metadata, sourceId: sourceId)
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

        return plugin
    }

    private static func fromDataModel(_ jsPluginModel: JsPluginModel) -> JsPlugin? {
        guard let plugin = fromMetadata(jsPluginModel.meta, sourceId: jsPluginModel.id) else {
            return nil
        }
        plugin.sourceURL = jsPluginModel.sourceURL
        plugin.setConfigValues(jsPluginModel.configValues)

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

                results = jsPluginModels.compactMap { JsPlugin.fromDataModel($0) }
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

        return AnyView(PluginLoginView(plugin: self, save: save))
    }

    func loggedIn() async throws -> Bool {
        Logger.jsPlugin.debug("Checking isLoggedIn for plugin: \(id)")
        guard authentication != nil else { return false }
        guard _scripts[.isLoggedIn] != nil else {
            throw MankaiErrorCode.authInvalidResponse.makeError()
        }

        let result = try await execute(.isLoggedIn)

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
        let result = try await execute(.loginBasic, [identifier, password])

        try Task.checkCancellation()
        guard let accepted = result as? Bool else {
            throw MankaiErrorCode.authInvalidResponse.makeError()
        }
        guard accepted else { throw MankaiErrorCode.authInvalidCredentials.makeError() }

        try save()
        NotificationService.shared.sourceDidSignIn(id)
    }

    func makeBrowserLogin(save: @escaping @MainActor () throws -> Void) throws -> BrowserLogin {
        guard let authentication else { throw MankaiErrorCode.authInvalidUrl.makeError() }
        if authentication.method == .oauth { return try oauthLogin(authentication, save: save) }
        return try cookieLogin(save: save)
    }

    private func cookieLogin(save: @escaping @MainActor () throws -> Void) throws -> BrowserLogin {
        guard let url = browserLoginURL else { throw MankaiErrorCode.authInvalidUrl.makeError() }

        guard _scripts[.loginWeb] != nil else {
            throw MankaiErrorCode.authInvalidResponse.makeError()
        }

        let homeURL = _homePage.flatMap {
            URL.normalizedHTTPURL($0, allowsQuery: true, allowsFragment: true)
        }
        let login = CookieLogin(url: url, homeURL: homeURL)

        return BrowserLogin(cookie: login, sourceName: name ?? id) { cookies in
            Logger.jsPlugin.debug("Checking web login for plugin: \(self.id)")

            let values = cookies.map { cookie -> [String: Any] in
                var value: [String: Any] = [
                    "name": cookie.name, "value": cookie.value, "domain": cookie.domain,
                    "path": cookie.path, "secure": cookie.isSecure, "httpOnly": cookie.isHTTPOnly
                ]
                if let expires = cookie.expiresDate {
                    value["expires"] = expires.timeIntervalSince1970
                }
                return value
            }

            let result = try await self.execute(.loginWeb, [values])

            try Task.checkCancellation()
            guard let accepted = result as? Bool else {
                throw MankaiErrorCode.authInvalidResponse.makeError()
            }
            guard accepted else { return false }

            try save()
            NotificationService.shared.sourceDidSignIn(self.id)
            self.objectWillChange.send()

            return true
        }
    }

    private func oauthLogin(_ settings: AuthSettings, save: @escaping @MainActor () throws -> Void)
        throws -> BrowserLogin
    {
        guard _scripts[.loginOAuth] != nil else {
            throw MankaiErrorCode.authInvalidResponse.makeError()
        }

        let oauth = try OAuthLogin(configuration: settings.oauthConfiguration())
        return BrowserLogin(oauth: oauth, sourceName: name ?? id) { result in
            guard self.authentication == settings else { throw CancellationError() }
            let accepted = try await self.execute(
                .loginOAuth, [result.callbackURL.absoluteString, result.token])

            try Task.checkCancellation()
            guard self.authentication == settings else { throw CancellationError() }
            guard let accepted = accepted as? Bool else {
                throw MankaiErrorCode.authInvalidResponse.makeError()
            }
            guard accepted else { throw MankaiErrorCode.authInvalidCredentials.makeError() }

            try save()
            NotificationService.shared.sourceDidSignIn(self.id)
            self.objectWillChange.send()
        }
    }

    func logout(save: () throws -> Void) async throws {
        Logger.jsPlugin.debug("Logging out of plugin: \(id)")
        guard authentication != nil, _scripts[.logout] != nil else {
            throw MankaiErrorCode.authInvalidResponse.makeError()
        }

        _ = try await execute(.logout)

        try Task.checkCancellation()

        guard try await loggedIn() == false else {
            throw MankaiErrorCode.authInvalidResponse.makeError()
        }

        try save()
    }

    override func isOnline() async throws -> Bool {
        Logger.jsPlugin.debug("Checking isOnline for plugin: \(id)")
        let result = try await execute(.isOnline)

        guard let isOnline = result as? Bool else {
            throw MankaiErrorCode.pluginJavascriptInvalidResultFormatForIsOnline.makeError()
        }

        return isOnline
    }

    override func getSuggestions(_ query: String) async throws -> [String] {
        Logger.jsPlugin.debug("Getting suggestions for query: \(query) (plugin: \(id))")

        let result = try await execute(.getSuggestion, [query])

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

        let result = try await execute(
            .search,
            [
                query, page, genre.value, status?.rawValue, isAuthor, genre.customValue,
                sortBy.value, sortBy.customValue
            ])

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

        let result = try await execute(
            .getList,
            [
                page, genre.value, status?.rawValue, genre.customValue, sortBy.value,
                sortBy.customValue
            ])

        guard let mangas = result as? [Any] else {
            throw MankaiErrorCode.pluginJavascriptInvalidResultFormatForMangas.makeError()
        }

        return mangas.compactMap { Manga(from: $0) }
    }

    override func getMangas(_ ids: [String]) async throws -> [Manga] {
        Logger.jsPlugin.debug("Getting \(ids.count) mangas (plugin: \(id))")
        let result = try await execute(.getMangas, [ids])

        guard let mangas = result as? [Any] else {
            throw MankaiErrorCode.pluginJavascriptInvalidResultFormatForMangas.makeError()
        }

        return mangas.compactMap { Manga(from: $0) }
    }

    override func getMangaUpdates(_ mangas: [MangaUpdateRequest]) async throws -> [Manga] {
        Logger.jsPlugin.debug("Checking updates for \(mangas.count) mangas (plugin: \(id))")
        guard supports(.mangaUpdates) else { return try await super.getMangaUpdates(mangas) }

        let requests = try JSONSerialization.jsonObject(with: mangas.encodedData())
        let result = try await execute(.getMangaUpdates, [requests])

        guard let updates = result as? [Any] else {
            throw MankaiErrorCode.pluginJavascriptInvalidResultFormatForMangas.makeError()
        }

        return updates.compactMap { Manga(from: $0) }
    }

    override func getDetailedManga(_ id: String) async throws -> DetailedManga {
        Logger.jsPlugin.debug("Getting detailed manga: \(id) (plugin: \(self.id))")

        let result = try await execute(.getDetailedManga, [id])

        guard let detailedMangaJson = result as? [String: Any],
            let detailedMangaResult = try? DetailedManga.decoded(from: detailedMangaJson)
        else {
            throw MankaiErrorCode.pluginJavascriptInvalidResultFormatForDetailedManga.makeError()
        }

        return detailedMangaResult
    }

    override func getChapter(manga: DetailedManga, chapter: Chapter) async throws -> [String] {
        Logger.jsPlugin.debug("Getting chapter: \(chapter.id) (plugin: \(id))")

        let mangaValue = try JSONSerialization.jsonObject(with: manga.encodedData())
        let chapterValue = try JSONSerialization.jsonObject(with: chapter.encodedData())
        let result = try await execute(.getChapter, [mangaValue, chapterValue])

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

        let result = try await execute(.getImage, [url])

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

        let (data, response) = try await getRuntime().data(for: request)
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
                runtime?.updateScripts(_scripts, configs: configValues)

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
