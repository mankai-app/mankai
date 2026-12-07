//
//  PluginLoginView.swift
//  mankai
//
//  Created by Travis XU on 3/12/2026.
//

import SwiftUI

@MainActor protocol PluginLoginSource {
    var authentication: AuthSettings? { get }
    var configuredIdentifier: String { get }
    var configuredPassword: String { get }
    var webLoginURL: URL? { get }

    func loggedIn() async throws -> Bool
    func login(identifier: String, password: String, save: () throws -> Void) async throws
    func webLogin(save: @escaping @MainActor () throws -> Void) throws -> WebLoginPage.Login
    func logout(save: () throws -> Void) async throws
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

struct PluginLoginView<Source: Plugin & PluginLoginSource>: View {
    @ObservedObject var plugin: Source
    @Environment(\.presentWebLogin) private var presentWebLogin

    let onAuthenticated: @MainActor () throws -> Void

    @State private var identifier: String
    @State private var password: String
    @State private var loginStatus: Bool?

    init(plugin: Source, onAuthenticated: @escaping @MainActor () throws -> Void) {
        self.plugin = plugin
        self.onAuthenticated = onAuthenticated

        _identifier = State(initialValue: plugin.configuredIdentifier)
        _password = State(initialValue: plugin.configuredPassword)
    }

    private var isWeb: Bool { plugin.authentication?.method == .web }

    private var canLogIn: Bool {
        isWeb
            || (plugin.authentication != nil
                && !identifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !password.isEmpty)
    }

    var body: some View {
        let showsSession = loginStatus == true
        let isCheckingStatus = loginStatus == nil

        PluginSetupForm(
            title: "credentials", actionTitle: showsSession ? "signOut" : "signIn",
            errorTitle: "failedToSaveAuthentication",
            canSubmit: !isCheckingStatus && (showsSession || canLogIn), isInline: true,
            submit: { if showsSession { try await logout() } else { try await login() } }
        ) {
            VStack(alignment: .leading, spacing: 4) {
                LabeledContent("authenticationStatus") {
                    if isCheckingStatus {
                        ProgressView().controlSize(.small)
                    } else {
                        StatusDot(
                            isActive: showsSession, activeLabel: "signedIn",
                            inactiveLabel: "signedOut")
                    }
                }

                if showsSession { authenticationHint.font(.caption).foregroundStyle(.secondary) }
            }

            if !showsSession && !isCheckingStatus { credentialRows }
        }
        .task {
            let status = try? await plugin.loggedIn()
            guard !Task.isCancelled else { return }
            loginStatus = status ?? false

            for await _ in plugin.objectWillChange.values {
                let status = try? await plugin.loggedIn()
                guard !Task.isCancelled else { return }
                if let status { loginStatus = status }
            }
        }
    }

    @ViewBuilder private var authenticationHint: some View {
        if isWeb {
            Text("sessionCookie")
        } else if !plugin.configuredIdentifier.isEmpty {
            LabeledContent(LocalizedStringKey(plugin.authentication?.identifierKey ?? "username")) {
                Text(verbatim: plugin.configuredIdentifier).lineLimit(1).truncationMode(.middle)
            }
        }
    }

    @ViewBuilder private var credentialRows: some View {
        if isWeb {
            if let host = plugin.webLoginURL?.host {
                LabeledContent("serverUrl") { Text(verbatim: host) }
            }
        } else {
            PluginPasswordFields(
                username: $identifier, password: $password,
                useEmail: plugin.authentication?.useEmail == true)
        }
    }

    private func logout() async throws {
        try await plugin.logout(save: onAuthenticated)
        loginStatus = false
        identifier = ""
        password = ""
    }

    private func login() async throws {
        if isWeb {
            let login = try plugin.webLogin(save: onAuthenticated)
            presentWebLogin(.init(login: login, onAuthenticated: { loginStatus = true }))
        } else {
            try await plugin.login(
                identifier: identifier, password: password, save: onAuthenticated)
            loginStatus = true
            password = ""
        }
    }
}
