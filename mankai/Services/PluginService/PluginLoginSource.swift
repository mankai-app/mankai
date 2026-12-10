//
//  PluginLoginSource.swift
//  mankai
//
//  Created by Travis XU on 10/12/2026.
//

import Foundation

enum PluginSignInMethod {
    case password(useEmail: Bool)
    case browser(url: URL?)

    func canSubmit(identifier: String, password: String) -> Bool {
        switch self { case .password:
            return !identifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !password.isEmpty
            case .browser: return true
        }
    }
}

@MainActor protocol PluginLoginSource {
    var authentication: AuthSettings? { get }
    var configuredIdentifier: String { get }
    var configuredPassword: String { get }
    var browserLoginURL: URL? { get }

    func restoreAuthentication() async
    func loggedIn() async throws -> Bool
    func login(identifier: String, password: String, save: () throws -> Void) async throws
    func makeBrowserLogin(save: @escaping @MainActor () throws -> Void) throws -> BrowserLogin
    func logout(save: () throws -> Void) async throws
}

extension PluginLoginSource {
    var signInMethod: PluginSignInMethod? {
        guard let authentication else { return nil }
        if authentication.method.usesBrowser { return .browser(url: browserLoginURL) }
        return .password(useEmail: authentication.useEmail == true)
    }

    func restoreAuthentication() async {}
}

extension PluginLoginSource where Self: Plugin {
    func showSignInNotification() {
        guard !Task.isCancelled, authentication != nil,
            let installed = PluginService.shared.getPlugin(id)?.loginSource as? Self,
            installed === self
        else { return }

        NotificationService.shared.showSourceSignIn(id: id, name: name ?? id)
    }
}
