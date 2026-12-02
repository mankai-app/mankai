//
//  HttpPlugin.swift
//  mankai
//
//  Created by Travis XU on 30/1/2026.
//

import Foundation
import GRDB
import SwiftUI

class HttpPlugin: Plugin, Configurable {
    override class var syncType: String? { "http" }

    override class var typeName: String? { String(localized: "mankaiCompatible") }

    override class var defaultIcon: PluginIcon { .asset("SakuraIconPreview") }

    override class var defaultColor: Color { .clear }

    override class func addSourceView(onAdd: @escaping @MainActor (Plugin) -> Void) -> AnyView {
        AnyView(HttpPluginSetupView(onAdd: onAdd))
    }

    override class var typeCapabilities: [PluginTypeCapability] {
        [.urlDecoding, .cache, .download]
    }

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

    override var homePage: String? { localization?.homePage ?? _homePage }

    override var availableGenres: [SourceGenre] {
        return SourceGenre.options(
            builtIn: _availableGenres,
            custom: localization?.availableCustomGenres ?? _availableCustomGenres)
    }

    override var availableSorts: [SourceSort] {
        SourceSort.options(custom: localization?.availableCustomSorts ?? _availableCustomSorts)
    }

    override var cooldown: Cooldown? { _cooldown }

    override var capabilities: [PluginCapability] {
        _capabilities.filter {
            $0 != .sync && $0 != .urlEncoding
                && (!(self is EditableHttpPlugin)
                    || ($0 != .listByCustomGenre && $0 != .searchByCustomGenre))
        } + [.sync] + (encodedURL != nil ? [.urlEncoding] : [])
    }

    var configs: [Config] {
        [
            Config(key: "username", name: "username", type: .text, defaultValue: ""),
            Config(key: "password", name: "password", type: .password, defaultValue: "")
        ]
    }

    lazy var _configValues: [String: ConfigValue] = {
        var configValues: [String: ConfigValue] = [:]
        for config in configs {
            configValues[config.key] = ConfigValue(key: config.key, value: config.defaultValue)
        }
        return configValues
    }()

    var configValues: [ConfigValue] { Array(_configValues.values) }

    private var _authenticationEnabled: Bool
    var authenticationEnabled: Bool { _authenticationEnabled }

    private var baseUrl: String
    private var encodedURL: String? { configuredURL(baseUrl, values: configValues) }

    override func encodeURL() -> String { encodedURL! }
    lazy var authManager: AuthManager = .init(id: id)
    private var isMetaUpdated: Bool = false

    private var setupTask: Task<Void, Error>?
    private let setupLock = NSLock()

    // MARK: - Init

    required init(
        id: String, baseUrl: String, authenticationEnabled: Bool, name: String? = nil,
        version: String? = nil, description: String? = nil, authors: [String] = [],
        repository: String? = nil, icon: String? = nil, homePage: String? = nil,
        availableGenres: [Genre] = [], availableCustomGenres: [String] = [],
        availableCustomSorts: [String] = [], cooldown: Cooldown? = nil,
        capabilities: [PluginCapability] = PluginCapability.defaultCapabilities,
        localizations: [String: PluginLocalization]? = nil
    ) {
        Logger.httpPlugin.debug("Initializing HttpPlugin: \(id)")
        _id = id
        self.baseUrl = baseUrl
        if self.baseUrl.hasSuffix("/") { self.baseUrl.removeLast() }
        _authenticationEnabled = authenticationEnabled
        _name = name
        _version = version
        _description = description
        _authors = authors
        _repository = repository
        _icon = icon
        _homePage = homePage
        _availableGenres = availableGenres
        _availableCustomGenres = availableCustomGenres
        _availableCustomSorts = availableCustomSorts
        _cooldown = cooldown
        _capabilities = capabilities
        _localizations = localizations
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

    static func fromJson(baseUrl: String, _ json: [String: Any]) -> HttpPlugin? {
        guard let metadata = try? HttpPluginModel.Metadata.decoded(from: json) else { return nil }

        return fromMetadata(baseUrl: baseUrl, metadata: metadata)
    }

    private static func fromMetadata(baseUrl: String, metadata: HttpPluginModel.Metadata)
        -> HttpPlugin?
    {
        guard let authenticationEnabled = metadata.authenticationEnabled else { return nil }

        if metadata.editorEnabled, !(self is EditableHttpPlugin.Type) {
            return EditableHttpPlugin(
                id: metadata.id, baseUrl: baseUrl, authenticationEnabled: authenticationEnabled,
                name: metadata.name, version: metadata.version, description: metadata.description,
                authors: metadata.authors, repository: metadata.repository, icon: metadata.icon,
                homePage: metadata.homePage, availableGenres: metadata.availableGenres,
                availableCustomSorts: metadata.availableCustomSorts, cooldown: metadata.cooldown,
                capabilities: metadata.capabilities, localizations: metadata.localizations)
        }

        if !metadata.editorEnabled, self is EditableHttpPlugin.Type {
            Logger.httpPlugin.warning(
                "Plugin \(metadata.id) is not editable but EditableHttpPlugin is being used. This may cause issues."
            )
            return nil
        }

        return self.init(
            id: metadata.id, baseUrl: baseUrl, authenticationEnabled: authenticationEnabled,
            name: metadata.name, version: metadata.version, description: metadata.description,
            authors: metadata.authors, repository: metadata.repository, icon: metadata.icon,
            homePage: metadata.homePage, availableGenres: metadata.availableGenres,
            availableCustomGenres: metadata.availableCustomGenres,
            availableCustomSorts: metadata.availableCustomSorts, cooldown: metadata.cooldown,
            capabilities: metadata.capabilities, localizations: metadata.localizations)
    }

    override class func decodeURL(_ url: String, sourceId: String? = nil) async -> Plugin? {
        await fromUrl(url, sourceId: sourceId)
    }

    static func fromUrl(_ urlString: String, sourceId: String? = nil) async -> HttpPlugin? {
        guard let configuration = PluginURLConfiguration(urlString) else { return nil }

        guard let (data, _) = try? await URLSession.shared.data(from: configuration.baseURL),
            let metadata = try? HttpPluginModel.Metadata.decoded(from: data),
            let plugin = fromMetadata(
                baseUrl: configuration.baseURL.absoluteString, metadata: metadata)
        else { return nil }

        let configMap = Dictionary(uniqueKeysWithValues: plugin.configs.map { ($0.key, $0) })
        var matchedConfigValues: [ConfigValue] = []

        for (key, value) in configuration.configValues {
            guard let config = configMap[key] else { continue }

            // Passwords may contain significant leading or trailing whitespace.
            let parsedValue: Any = config.type == .password ? value : config.type.parseValue(value)
            matchedConfigValues.append(ConfigValue(key: key, value: parsedValue))
        }

        if !matchedConfigValues.isEmpty { plugin.setConfigValues(matchedConfigValues) }
        if let sourceId { plugin._id = sourceId }

        return plugin
    }

    static func fromDataModel(_ httpPluginModel: HttpPluginModel) -> HttpPlugin? {
        let plugin = fromMetadata(baseUrl: httpPluginModel.baseUrl, metadata: httpPluginModel.meta)
        plugin?._id = httpPluginModel.id

        plugin?.setConfigValues(httpPluginModel.configValues)

        return plugin
    }

    override class func loadStoredURL(_ id: String, in db: Database) throws -> String? {
        guard let row = try HttpPluginModel.filter(key: id).asRequest(of: Row.self).fetchOne(db),
            let model = try? HttpPluginModel(row: row)
        else { return nil }
        return fromDataModel(model)?.encodedURL
    }

    override class func deleteStoredPlugin(_ id: String, in db: Database) throws {
        _ = try HttpPluginModel.filter(Column("id") == id).deleteAll(db)
    }

    override class func loadPlugins() -> [Plugin] {
        Logger.httpPlugin.debug("Loading HTTP plugins")
        guard let dbPool = DbService.shared.appDb else {
            Logger.httpPlugin.error("Database not available")
            return []
        }

        var results: [HttpPlugin] = []

        do {
            try dbPool.read { db in
                let httpPluginModels = try HttpPluginModel.all().asRequest(of: Row.self)
                    .fetchAll(db).compactMap { try? HttpPluginModel(row: $0) }

                for httpPluginModel in httpPluginModels {
                    if let httpPlugin = HttpPlugin.fromDataModel(httpPluginModel) {
                        results.append(httpPlugin)
                    }
                }
            }
        } catch { Logger.httpPlugin.error("Failed to load plugins from GRDB", error: error) }

        Task { for plugin in results { await plugin.checkForUpdates() } }
        return results
    }

    // MARK: - Private Methods

    func setup() async throws { try await getOrCreateSetupTask().value }

    private func getOrCreateSetupTask() -> Task<Void, Error> {
        setupLock.lock()
        defer { setupLock.unlock() }

        if let existingTask = setupTask { return existingTask }

        let newTask = Task {
            defer { setupTask = nil }
            try await performSetup()
        }
        setupTask = newTask
        return newTask
    }

    private func performSetup() async throws {
        // update meta
        if !isMetaUpdated {
            let metaUrl = URL(string: baseUrl)
            guard let metaUrl = metaUrl else {
                throw MankaiErrorCode.pluginHttpInvalidUrl.makeError()
            }
            let (metaData, _) = try await URLSession.shared.data(from: metaUrl)
            guard let metadata = try? HttpPluginModel.Metadata.decoded(from: metaData) else {
                return
            }

            _name = metadata.name
            _version = metadata.version
            _description = metadata.description
            _authors = metadata.authors
            _repository = metadata.repository
            _icon = metadata.icon
            _homePage = metadata.homePage
            _availableGenres = metadata.availableGenres
            _availableCustomGenres = metadata.availableCustomGenres
            _availableCustomSorts = metadata.availableCustomSorts
            _authenticationEnabled = metadata.authenticationEnabled ?? false
            _capabilities = metadata.capabilities
            _localizations = metadata.localizations

            try PluginService.shared.savePlugin(self)
            isMetaUpdated = true
        }

        if authManager.serverUrl != baseUrl { authManager.serverUrl = baseUrl }

        guard authenticationEnabled else { return }

        let username = _configValues["username"]?.value as? String
        let password = _configValues["password"]?.value as? String

        guard let username = username, let password = password else {
            Logger.httpPlugin.error("Username or password not set")
            throw MankaiErrorCode.pluginHttpInvalidCredentials.makeError()
        }

        if authManager.username != username || !authManager.isPasswordSame(password: password) {
            try await authManager.login(username: username, password: password)
        }
    }

    // MARK: - Methods

    override func savePlugin(db: Database? = nil) throws {
        Logger.httpPlugin.debug("Saving plugin: \(id)")
        if let db {
            try makeModel().save(db)
            return
        }
        guard let dbPool = DbService.shared.appDb else {
            throw MankaiErrorCode.pluginHttpDatabaseNotAvailable.makeError()
        }

        let model = makeModel()
        try dbPool.write { db in try model.save(db) }
    }

    private func makeModel() -> HttpPluginModel {
        let editorEnabled = self is EditableHttpPlugin
        let metadata = HttpPluginModel.Metadata(
            id: id, name: _name, version: version, description: _description, authors: _authors,
            repository: _repository, icon: _icon, homePage: _homePage,
            availableGenres: _availableGenres,
            availableCustomGenres: editorEnabled ? [] : _availableCustomGenres,
            availableCustomSorts: _availableCustomSorts,
            authenticationEnabled: authenticationEnabled, editorEnabled: editorEnabled,
            configs: configs, cooldown: cooldown,
            capabilities: _capabilities.filter { $0 != .sync && $0 != .urlEncoding },
            localizations: _localizations)
        return HttpPluginModel(
            id: id, baseUrl: baseUrl, meta: metadata, configValues: Array(_configValues.values))
    }

    override func deletePlugin() throws {
        Logger.httpPlugin.debug("Deleting plugin: \(id)")
        guard let dbPool = DbService.shared.appDb else {
            throw MankaiErrorCode.pluginHttpDatabaseNotAvailable.makeError()
        }

        let sourceId = id
        try dbPool.write { db in try Self.deleteStoredPlugin(sourceId, in: db) }
    }

    override func isOnline() async throws -> Bool {
        try await setup()
        do {
            let (_, response) = try await authManager.get(path: "/")
            return response.statusCode == 200
        } catch { return false }
    }

    override func getSuggestions(_ query: String) async throws -> [String] {
        try await setup()
        let (data, _) = try await authManager.get(path: "/suggestion", query: ["query": query])
        return try [String].decoded(from: data)
    }

    override func search(
        _ query: String, page: UInt, genre: SourceGenre, status: SourceStatusFilter?,
        isAuthor: Bool, sortBy: SourceSort
    ) async throws -> [Manga] {
        try await setup()
        var parameters = ["query": query, "page": String(page), "isAuthor": String(isAuthor)]
        parameters["genre"] = genre.value
        parameters["status"] = status.map { String($0.rawValue) }
        parameters["customGenre"] = genre.customValue
        parameters["sortBy"] = sortBy.value
        parameters["customSort"] = sortBy.customValue
        let (data, _) = try await authManager.get(path: "/search", query: parameters)
        return try [Manga].decoded(from: data)
    }

    override func getList(
        page: UInt, genre: SourceGenre, status: SourceStatusFilter?, sortBy: SourceSort
    ) async throws -> [Manga] {
        try await setup()
        var parameters = ["page": String(page)]
        parameters["genre"] = genre.value
        parameters["status"] = status.map { String($0.rawValue) }
        parameters["customGenre"] = genre.customValue
        parameters["sortBy"] = sortBy.value
        parameters["customSort"] = sortBy.customValue
        let (data, _) = try await authManager.get(path: "/manga", query: parameters)
        return try [Manga].decoded(from: data)
    }

    override func getMangas(_ ids: [String]) async throws -> [Manga] {
        try await getMangaBatch(path: "/manga", items: ids)
    }

    override func getMangaUpdates(_ mangas: [MangaUpdateRequest]) async throws -> [Manga] {
        guard supports(.mangaUpdates) else { return try await super.getMangaUpdates(mangas) }

        return try await getMangaBatch(path: "/manga/updates", items: mangas)
    }

    private func getMangaBatch<Item: Encodable>(path: String, items: [Item]) async throws -> [Manga]
    {
        try await setup()
        var mangas: [Manga] = []
        try await authManager.postSplittingOn413(
            path: path, items: items, encode: { try $0.encodedData() }
        ) { data in mangas += try [Manga].decoded(from: data) }
        return mangas
    }

    override func getDetailedManga(_ id: String) async throws -> DetailedManga {
        try await setup()
        let (data, _) = try await authManager.get(path: "/manga/\(id)")
        var manga = try DetailedManga.decoded(from: data)
        if self is EditableHttpPlugin { manga.customGenres = [] }
        return manga
    }

    override func getChapter(manga: DetailedManga, chapter: Chapter) async throws -> [String] {
        try await setup()
        let (data, _) = try await authManager.get(path: "/manga/\(manga.id)/chapter/\(chapter.id)")
        return try [String].decoded(from: data)
    }

    override func getImage(_ url: String) async throws -> Data {
        try await setup()

        var path = url
        if path.lowercased().hasPrefix("http") {
            if path.hasPrefix(baseUrl) {
                path = String(path.dropFirst(baseUrl.count))
            } else {
                guard let imageURL = URL(string: url) else {
                    throw MankaiErrorCode.pluginHttpInvalidUrl.makeError()
                }

                let (data, response) = try await URLSession.shared.data(from: imageURL)
                if let response = response as? HTTPURLResponse,
                    !(200...299).contains(response.statusCode)
                {
                    throw MankaiErrorCode.pluginImageRequestFailed.makeError(
                        additionalUserInfo: MankaiErrorUserInfoKey.httpResponseInfo(response))
                }

                return data
            }
        }

        // Ensure path starts with / if baseUrl doesn't end with /
        if !baseUrl.hasSuffix("/") && !path.hasPrefix("/") { path = "/" + path }

        let (data, _) = try await authManager.get(path: path)
        return data
    }

    func checkForUpdates() async {
        guard let version = version else { return }

        Logger.httpPlugin.info("Checking for updates for plugin: \(id)")

        guard let newPlugin = await HttpPlugin.fromUrl(baseUrl), let newVersion = newPlugin.version
        else {
            Logger.httpPlugin.error("Failed to fetch update for plugin: \(id)")
            return
        }

        if newVersion != version {
            Logger.httpPlugin.info(
                "Updating plugin: \(id) from version \(version) to \(newVersion)")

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
                _cooldown = newPlugin._cooldown
                _capabilities = newPlugin._capabilities
                _localizations = newPlugin._localizations
                _authenticationEnabled = newPlugin._authenticationEnabled

                try PluginService.shared.savePlugin(self)
                Logger.httpPlugin.info("Plugin updated successfully: \(id)")
            } catch {
                Logger.httpPlugin.error("Failed to save updated plugin: \(id)", error: error)
            }
        } else {
            Logger.httpPlugin.info("Plugin is up to date: \(id)")
        }
    }
}

private struct HttpPluginSetupView: View {
    let onAdd: @MainActor (Plugin) -> Void

    @State private var urlInput = ""
    @State private var username = ""
    @State private var password = ""

    var body: some View {
        PluginSetupForm(
            title: "mankaiCompatible", canSubmit: PluginURLConfiguration(urlInput) != nil,
            submit: addPlugin
        ) {
            Section("mankaiCompatibleServerSettings") {
                TextField("serverUrl", text: $urlInput).keyboardType(.URL)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            }

            Section("credentials") {
                PluginPasswordFields(username: $username, password: $password)
            }
        }
        .onChange(of: urlInput) {
            guard let configuration = PluginURLConfiguration(urlInput) else { return }
            if let username = configuration.configValues["username"] { self.username = username }
            if let password = configuration.configValues["password"] { self.password = password }
        }
    }

    private func addPlugin() async throws {
        let credentials = ["username": username, "password": password]
        guard let url = PluginURLConfiguration(urlInput)?.url(overriding: credentials),
            let plugin = await HttpPlugin.decodeURL(url.absoluteString)
        else {
            throw MankaiErrorCode.browseInvalidPlugin.makeError(
                messageOverride: String(localized: "failedToParseSource"))
        }

        try Task.checkCancellation()
        onAdd(plugin)
    }
}
