//
//  HttpPlugin.swift
//  mankai
//
//  Created by Travis XU on 30/1/2026.
//

import Foundation
import GRDB
import SwiftUI

class HttpPlugin: Plugin {
    private enum SavedSession: Equatable {
        private static let jwtKey = "jwtTokens"
        private static let cookieKey = "webCookie"

        case jwt(JWTAuthSession.Tokens)
        case cookie(CookieAuthSession.Cookie)

        @MainActor init?(_ session: (any AuthSession)?) {
            if let session = session as? JWTAuthSession {
                self = .jwt(session.tokens)
            } else if let session = session as? CookieAuthSession {
                self = .cookie(session.cookie)
            } else {
                return nil
            }
        }

        init?(in values: [ConfigValue], method: AuthSettings.Method?) {
            switch method { case .basic:
                guard
                    let tokens = Self.decode(
                        JWTAuthSession.Tokens.self, key: Self.jwtKey, in: values)
                else { return nil }
                self = .jwt(tokens)
                case .web:
                    guard
                        let cookie = Self.decode(
                            CookieAuthSession.Cookie.self, key: Self.cookieKey, in: values)
                    else { return nil }
                    self = .cookie(cookie)
                case nil: return nil
            }
        }

        private static func decode<Value: Decodable>(
            _ type: Value.Type, key: String, in values: [ConfigValue]
        ) -> Value? {
            guard let value = values.first(where: { $0.key == key })?.value as? String else {
                return nil
            }
            return try? JSONDecoder().decode(type, from: Data(value.utf8))
        }

        func configValue() throws -> ConfigValue {
            let key: String
            let data: Data
            switch self { case .jwt(let tokens):
                key = Self.jwtKey
                data = try JSONEncoder().encode(tokens)
                case .cookie(let cookie):
                    key = Self.cookieKey
                    data = try JSONEncoder().encode(cookie)
            }
            return ConfigValue(key: key, value: String(decoding: data, as: UTF8.self))
        }

        static func isSessionValue(_ value: ConfigValue) -> Bool {
            value.key == jwtKey || value.key == cookieKey
        }
    }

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

    private var basicCredentialKeys: [String] {
        guard let authentication, authentication.method == .basic else { return [] }

        return [authentication.identifierKey, "password"]
    }

    private var configValues: [ConfigValue] = []
    private var persistedSession: SavedSession?
    private(set) var authentication: AuthSettings?

    private var baseUrl: String
    private var encodedURL: String? { configuredURL(baseUrl, values: configValues) }

    override func encodeURL() -> String { encodedURL! }

    lazy var authManager: AuthManager = AuthManager(serverURL: baseUrl, session: restoreSession()) {
        [weak self] session, _ in
        guard let self else { return }
        self.persistSession(session)
        self.objectWillChange.send()
    }

    private var isMetaUpdated: Bool = false

    private var setupTask: Task<Void, Error>?
    private let setupLock = NSLock()

    // MARK: - Init

    required init(
        id: String, baseUrl: String, authentication: AuthSettings?, name: String? = nil,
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
        self.authentication = authentication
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

    static func fromJson(baseUrl: String, _ json: [String: Any]) -> HttpPlugin? {
        guard let metadata = try? HttpPluginModel.Metadata.decoded(from: json) else { return nil }

        return fromMetadata(baseUrl: baseUrl, metadata: metadata)
    }

    private static func fromMetadata(baseUrl: String, metadata: HttpPluginModel.Metadata)
        -> HttpPlugin?
    {
        if let authentication = metadata.authentication,
            (try? authentication.loginURL(serverURL: baseUrl)) == nil
        {
            return nil
        }

        if metadata.editorEnabled, !(self is EditableHttpPlugin.Type) {
            return EditableHttpPlugin(
                id: metadata.id, baseUrl: baseUrl, authentication: metadata.authentication,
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
            id: metadata.id, baseUrl: baseUrl, authentication: metadata.authentication,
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

        plugin.configValues = plugin.basicCredentialKeys.compactMap { key in
            guard let value = configuration.configValues[key] else { return nil }

            let credential = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return ConfigValue(key: key, value: credential)
        }

        if let sourceId { plugin._id = sourceId }

        return plugin
    }

    static func fromDataModel(_ httpPluginModel: HttpPluginModel) -> HttpPlugin? {
        guard
            let plugin = fromMetadata(
                baseUrl: httpPluginModel.baseUrl, metadata: httpPluginModel.meta)
        else { return nil }

        plugin._id = httpPluginModel.id
        let keys = plugin.basicCredentialKeys
        plugin.configValues = httpPluginModel.configValues.filter { keys.contains($0.key) }

        plugin.persistedSession = SavedSession(
            in: httpPluginModel.configValues, method: plugin.authentication?.method)

        return plugin
    }

    private func restoreSession() -> (any AuthSession)? {
        switch persistedSession { case .jwt(let tokens):
            guard let credentials = configuredCredentials, !credentials.identifier.isEmpty,
                !credentials.password.isEmpty
            else { return nil }
            return JWTAuthSession(credentials: credentials, tokens: tokens)
            case .cookie(let cookie):
                return try? CookieAuthSession(cookie: cookie, login: webLogin())
            case nil: return nil
        }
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
        persistSession(authManager.session)

        // update meta
        if !isMetaUpdated {
            let metaUrl = URL(string: baseUrl)
            guard let metaUrl = metaUrl else {
                throw MankaiErrorCode.pluginHttpInvalidUrl.makeError()
            }
            let (metaData, _) = try await URLSession.shared.data(from: metaUrl)
            let metadata = try HttpPluginModel.Metadata.decoded(from: metaData)
            _ = try metadata.authentication?.loginURL(serverURL: baseUrl)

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
            updateAuthentication(metadata.authentication)
            _capabilities = metadata.capabilities
            _localizations = metadata.localizations

            try PluginService.shared.savePlugin(self)
            isMetaUpdated = true
        }

        guard let authentication else { return }

        switch authentication.method { case .basic:
            guard let credentials = configuredCredentials else { return }
            if (authManager.session as? JWTAuthSession)?.credentials != credentials {
                try await JWTAuthSession.signIn(credentials, using: authManager)
            }
            case .web:
                guard (authManager.session as? CookieAuthSession)?.isValid == true else {
                    throw MankaiErrorCode.authWebLoginRequired.makeError()
                }
        }
    }

    private func updateAuthentication(_ settings: AuthSettings?) {
        guard settings != authentication else { return }

        authentication = settings
        persistedSession = nil

        let keys = basicCredentialKeys
        configValues.removeAll { !keys.contains($0.key) }

        authManager.clearAuthentication()
    }

    private func persistSession(_ session: (any AuthSession)?) {
        let snapshot = SavedSession(session)
        guard snapshot != persistedSession else { return }

        do {
            guard let dbPool = DbService.shared.appDb else {
                throw MankaiErrorCode.pluginHttpDatabaseNotAvailable.makeError()
            }

            let configValue = try snapshot?.configValue()
            let keys = basicCredentialKeys
            let didSave = try dbPool.write { db in
                // A replaced source may have its own credentials or a newer session.
                guard var model = try HttpPluginModel.fetchOne(db, key: id),
                    model.baseUrl == baseUrl, model.meta.authentication == authentication,
                    SavedSession(in: model.configValues, method: authentication?.method)
                        == persistedSession
                else { return false }

                let storedCredentials = model.configValues.filter { keys.contains($0.key) }
                guard configuredURL(baseUrl, values: storedCredentials) == encodedURL else {
                    return false
                }

                model.configValues.removeAll(where: SavedSession.isSessionValue)
                if let configValue { model.configValues.append(configValue) }
                try model.update(db, columns: ["configValues"])
                return true
            }
            if didSave { persistedSession = snapshot }
        } catch {
            Logger.httpPlugin.error(
                "Failed to persist authentication for plugin: \(id)", error: error)
        }
    }

    fileprivate var configuredIdentifier: String {
        configValues.first { $0.key == authentication?.identifierKey }?.value as? String ?? ""
    }

    fileprivate var configuredPassword: String {
        configValues.first { $0.key == "password" }?.value as? String ?? ""
    }

    private var configuredCredentials: JWTAuthSession.Credentials? {
        guard let authentication, authentication.method == .basic else { return nil }
        return .init(
            identifier: configuredIdentifier, password: configuredPassword, settings: authentication
        )
    }

    fileprivate var hasSavedAuthentication: Bool {
        persistedSession != nil || (!configuredIdentifier.isEmpty && !configuredPassword.isEmpty)
    }

    fileprivate var loggedIn: Bool {
        if authentication?.method == .web {
            return (authManager.session as? CookieAuthSession)?.isValid == true
        }
        return authManager.loggedIn
    }

    fileprivate func login(identifier: String, password: String, save: () throws -> Void)
        async throws
    {
        guard let authentication, authentication.method == .basic else { throw CancellationError() }

        let credentials = JWTAuthSession.Credentials(
            identifier: identifier.trimmingCharacters(in: .whitespacesAndNewlines),
            password: password, settings: authentication)

        let version = authManager.sessionVersion
        let session = try await JWTAuthSession.signIn(credentials, serverURL: baseUrl)
        guard authManager.sessionVersion == version else { throw CancellationError() }

        try saveAuthentication(
            session,
            configValues: [
                ConfigValue(key: authentication.identifierKey, value: credentials.identifier),
                ConfigValue(key: "password", value: password)
            ], save: save)
    }

    fileprivate func webLogin() throws -> CookieAuthSession.Login {
        guard let authentication, authentication.method == .web else { throw CancellationError() }

        return try CookieAuthSession.Login(settings: authentication, serverURL: baseUrl)
    }

    fileprivate func login(
        cookie: CookieAuthSession.Cookie, for login: CookieAuthSession.Login,
        save: () throws -> Void
    ) throws {
        let current = try webLogin()

        guard login.url == current.url, login.cookieKey == current.cookieKey else {
            throw MankaiErrorCode.authWebLoginRequired.makeError()
        }

        let session = try CookieAuthSession(cookie: cookie, login: current)
        try saveAuthentication(session, configValues: configValues, save: save)
    }

    fileprivate func logout(save: () throws -> Void) throws {
        try saveAuthentication(nil, configValues: [], save: save)
    }

    private func saveAuthentication(
        _ session: (any AuthSession)?, configValues: [ConfigValue], save: () throws -> Void
    ) throws {
        let manager = authManager
        let previousValues = self.configValues
        let previousSession = persistedSession
        self.configValues = configValues
        persistedSession = SavedSession(session)

        do { try save() } catch {
            self.configValues = previousValues
            persistedSession = previousSession
            session?.cancel()
            throw error
        }

        if let session {
            manager.setSession(session)
        } else {
            setupTask?.cancel()
            manager.clearAuthentication()
        }
    }

    override func authenticationView(save: @escaping @MainActor () throws -> Void) -> AnyView? {
        guard authentication != nil else { return nil }

        return AnyView(HttpPluginLoginView(plugin: self, onAuthenticated: save))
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

        let model = try makeModel()
        try dbPool.write { db in try model.save(db) }
    }

    private func makeModel() throws -> HttpPluginModel {
        let editorEnabled = self is EditableHttpPlugin
        let metadata = HttpPluginModel.Metadata(
            id: id, name: _name, version: version, description: _description, authors: _authors,
            repository: _repository, icon: _icon, homePage: _homePage,
            availableGenres: _availableGenres,
            availableCustomGenres: editorEnabled ? [] : _availableCustomGenres,
            availableCustomSorts: _availableCustomSorts, authentication: authentication,
            editorEnabled: editorEnabled, cooldown: cooldown,
            capabilities: _capabilities.filter { $0 != .sync && $0 != .urlEncoding },
            localizations: _localizations)

        var storedConfigValues = configValues

        if let value = try persistedSession?.configValue() { storedConfigValues.append(value) }

        return HttpPluginModel(
            id: id, baseUrl: baseUrl, meta: metadata, configValues: storedConfigValues)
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
                updateAuthentication(newPlugin.authentication)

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
    @State private var pendingPlugin: HttpPlugin?
    @State private var showLogin = false

    var body: some View {
        PluginSetupForm(
            title: "mankaiCompatible", actionTitle: "continue",
            canSubmit: PluginURLConfiguration(urlInput) != nil, submit: loadPlugin
        ) {
            Section("mankaiCompatibleServerSettings") {
                TextField("serverUrl", text: $urlInput).keyboardType(.URL)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            }
        }
        .navigationDestination(isPresented: $showLogin) {
            if let pendingPlugin {
                HttpPluginLoginView(plugin: pendingPlugin, isAdding: true) { onAdd(pendingPlugin) }
                    .id(ObjectIdentifier(pendingPlugin))
            }
        }
    }

    private func loadPlugin() async throws {
        guard let plugin = await HttpPlugin.fromUrl(urlInput) else {
            throw MankaiErrorCode.browseInvalidPlugin.makeError(
                messageOverride: String(localized: "failedToParseSource"))
        }

        try Task.checkCancellation()

        if plugin.authentication != nil {
            pendingPlugin = plugin
            showLogin = true
        } else {
            onAdd(plugin)
        }
    }
}

private struct HttpPluginLoginView: View {
    @ObservedObject var plugin: HttpPlugin

    var isAdding = false
    let onAuthenticated: @MainActor () throws -> Void

    @State private var identifier: String
    @State private var password: String
    @State private var webLogin: CookieAuthSession.Login?
    @State private var didOpenWebLogin = false
    @State private var isRestoringSession = false

    init(
        plugin: HttpPlugin, isAdding: Bool = false,
        onAuthenticated: @escaping @MainActor () throws -> Void
    ) {
        self.plugin = plugin
        self.isAdding = isAdding
        self.onAuthenticated = onAuthenticated

        _identifier = State(initialValue: plugin.configuredIdentifier)
        _password = State(initialValue: plugin.configuredPassword)
    }

    private var isWeb: Bool { plugin.authentication?.method == .web }

    private var canLogIn: Bool {
        guard !isRestoringSession else { return false }

        return isWeb
            || (plugin.authentication != nil
                && !identifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !password.isEmpty)
    }

    var body: some View {
        let showsSession = !isAdding && plugin.loggedIn

        PluginSetupForm(
            title: "credentials",
            actionTitle: showsSession ? "logout" : (isAdding && !isWeb ? "add" : "login"),
            errorTitle: isAdding ? "failedToAddSource" : "failedToSaveAuthentication",
            canSubmit: showsSession || canLogIn, isInline: !isAdding,
            submit: { if showsSession { try logout() } else { try await login() } }
        ) {
            if isAdding {
                Section("credentials") { credentialRows }
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    LabeledContent("authenticationStatus") {
                        if isRestoringSession && !showsSession {
                            ProgressView().controlSize(.small)
                        } else {
                            StatusDot(
                                isActive: showsSession, activeLabel: "loggedIn",
                                inactiveLabel: "loggedOut")
                        }
                    }

                    if showsSession {
                        authenticationHint.font(.caption).foregroundStyle(.secondary)
                    }
                }

                if !showsSession && !isRestoringSession { credentialRows }
            }
        }
        .task {
            if isAdding {
                guard isWeb, !didOpenWebLogin else { return }

                didOpenWebLogin = true
                webLogin = try? plugin.webLogin()
            } else if !plugin.loggedIn, plugin.hasSavedAuthentication {
                isRestoringSession = true
                defer { isRestoringSession = false }

                try? await plugin.setup()
            }
        }
        .sheet(item: $webLogin) { login in
            WebLoginPage(login: login) { cookie in
                try plugin.login(cookie: cookie, for: login, save: onAuthenticated)
                webLogin = nil
            }
        }
    }

    @ViewBuilder private var authenticationHint: some View {
        if isWeb {
            Text("sessionCookie")
        } else {
            LabeledContent(LocalizedStringKey(plugin.authentication?.identifierKey ?? "username")) {
                Text(verbatim: plugin.configuredIdentifier).lineLimit(1).truncationMode(.middle)
            }
        }
    }

    @ViewBuilder private var credentialRows: some View {
        if isWeb {
            if let endpoint = try? plugin.webLogin().url, let host = endpoint.host {
                LabeledContent("serverUrl") { Text(verbatim: host) }
            }
        } else {
            PluginPasswordFields(
                username: $identifier, password: $password,
                useEmail: plugin.authentication?.useEmail == true)
        }
    }

    private func logout() throws {
        try plugin.logout(save: onAuthenticated)
        identifier = ""
        password = ""
    }

    private func login() async throws {
        if isWeb {
            webLogin = try plugin.webLogin()
        } else {
            try await plugin.login(
                identifier: identifier, password: password, save: onAuthenticated)
        }
    }
}
