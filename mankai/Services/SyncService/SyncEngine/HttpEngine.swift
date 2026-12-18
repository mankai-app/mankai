//
//  HttpEngine.swift
//  mankai
//
//  Created by Travis XU on 4/8/2025.
//

import Foundation

final class HttpEngine: MutationSyncEngine {
    static let shared = HttpEngine()

    private lazy var authManager: AuthManager = {
        let id = "HttpEngine"
        let defaults = UserDefaults.standard
        let manager = AuthManager(
            serverURL: defaults.string(forKey: "\(id).serverUrl"),
            session: JWTAuthSession(defaults: defaults, id: id)
        ) { [weak self] session, serverURL in
            JWTAuthSession.save(session as? JWTAuthSession, to: defaults, id: id)
            defaults.set(serverURL, forKey: "\(id).serverUrl")
            self?.objectWillChange.send()
        }
        manager.postLogin = { Task { try? await SyncService.shared.onEngineChange() } }
        return manager
    }()

    override private init() {
        Logger.httpEngine.debug("Initializing HttpEngine")
        super.init()
    }

    override var id: String { "HttpEngine" }
    override var name: String { String(localized: "customServer") }
    override var active: Bool { authManager.loggedIn }
    var username: String? { (authManager.session as? JWTAuthSession)?.credentials.identifier }

    var serverUrl: String? {
        get { authManager.serverUrl }
        set {
            let url = newValue?.trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard url != authManager.serverUrl else { return }
            Logger.httpEngine.debug("HTTP sync server changed, resetting authentication")
            logout()
            authManager.serverUrl = url
        }
    }

    private var cursorKey: String { "\(id).cursor.\(serverUrl ?? "")\n\(username ?? "")" }

    func login(username: String, password: String) async throws {
        SyncService.shared.cancelSync()

        try await JWTAuthSession.signIn(
            .init(identifier: username, password: password), using: authManager)
    }

    func logout() {
        SyncService.shared.cancelSync()
        authManager.clearAuthentication()
    }

    override func onSelected() async throws {
        Logger.httpEngine.debug("Resetting HTTP sync cursor")
        UserDefaults.standard.removeObject(forKey: cursorKey)
    }

    override func fetchMangaSnapshots(keys: [SyncMutation.MangaKey]) async throws -> [MangaSnapshot]
    {
        var snapshots: [MangaSnapshot] = []
        try await authManager.requestSplittingOn413(
            path: "/snapshot", items: keys, encode: { try JSONEncoder().encode($0) },
            onResponse: { data in
                snapshots += try JSONDecoder().decode([MangaSnapshot].self, from: data)
            })
        return snapshots
    }

    override func updateMangaSnapshots(_ snapshots: [MangaSnapshot]) async throws {
        try await authManager.requestSplittingOn413(
            method: "PUT", path: "/snapshot", items: snapshots,
            encode: { try JSONEncoder().encode($0) }, onResponse: { _ in })
    }

    override func sync() async throws {
        guard active else {
            Logger.httpEngine.warning("Cannot start HTTP sync without authentication")
            throw MankaiErrorCode.authMissingCredentialsOrServerUrl.makeError()
        }

        try await syncMutations(
            cursorKey: cursorKey,
            send: { request in
                let body = try JSONEncoder().encode(request)
                let (data, _) = try await self.authManager.post(path: "/sync", body: body)
                return data
            },
            isInvalidCursor: { error in
                (error as NSError).userInfo[MankaiErrorUserInfoKey.httpStatusCode] as? Int == 400
            }, isContentTooLarge: AuthManager.isContentTooLarge)
    }
}
