//
//  PluginSignIn.swift
//  mankai
//
//  Created by Travis XU on 10/12/2026.
//

import Foundation
import SwiftUI

enum PluginSignInPrompt {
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

enum SignInNotificationState {
    case idle
    case visible(UUID)
    case suppressed
}

@MainActor protocol PluginSignIn: AnyObject {
    var authentication: AuthSettings? { get }
    var configuredIdentifier: String { get }
    var configuredPassword: String { get }
    var browserLoginURL: URL? { get }
    var signInNotificationState: SignInNotificationState { get set }

    func restoreAuthentication() async
    func loggedIn() async throws -> Bool
    func login(identifier: String, password: String, save: () throws -> Void) async throws
    func makeBrowserLogin(save: @escaping @MainActor () throws -> Void) throws -> BrowserLogin
    func logout(save: () throws -> Void) async throws
}

extension PluginSignIn {
    var signInPrompt: PluginSignInPrompt? {
        guard let authentication else { return nil }
        if authentication.method.usesBrowser { return .browser(url: browserLoginURL) }
        return .password(useEmail: authentication.useEmail == true)
    }

    func restoreAuthentication() async {}
}

extension PluginSignIn where Self: Plugin {
    func showSignInNotification() {
        guard case .idle = signInNotificationState, !Task.isCancelled, authentication != nil,
            let installed = PluginService.shared.getPlugin(id)?.interactiveSignIn as? Self,
            installed === self
        else { return }

        let notificationID = NotificationService.shared.showWarning(
            String(format: String(localized: "sourceSignInRequiredFormat"), name ?? id),
            actions: [
                .init(label: String(localized: "signIn")) { [weak self] environment, dismiss in
                    dismiss()
                    self?.presentSignIn(in: environment)
                }
            ], onManualDismiss: { [weak self] in self?.signInNotificationState = .suppressed },
            onAutomaticDismiss: { [weak self] in self?.signInNotificationState = .idle })
        signInNotificationState = .visible(notificationID)
    }

    func clearSignInNotification() {
        let previousState = signInNotificationState
        signInNotificationState = .idle
        if case .visible(let notificationID) = previousState {
            NotificationService.shared.dismiss(notificationID)
        }
    }

    private func presentSignIn(in environment: EnvironmentValues) {
        let sourceID = id
        guard let plugin = PluginService.shared.getPlugin(sourceID),
            let source = plugin.interactiveSignIn, source === self, let prompt = signInPrompt
        else { return }

        switch prompt { case .password: environment.openSettingsDestination(.source(sourceID))
            case .browser:
                do {
                    let login = try makeBrowserLogin {
                        guard PluginService.shared.getPlugin(sourceID) === plugin else {
                            throw MankaiErrorCode.browseInvalidPlugin.makeError()
                        }
                        try PluginService.shared.savePlugin(plugin)
                        (plugin as? PluginWrapper)?.clearMemoryCache()
                    }
                    environment.presentWebLogin(.init(login: login))
                } catch { NotificationService.shared.showError(error.localizedDescription) }
        }
    }
}
