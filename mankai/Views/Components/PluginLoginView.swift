//
//  PluginLoginView.swift
//  mankai
//
//  Created by Travis XU on 3/12/2026.
//

import SwiftUI

struct PluginLoginView<Source: Plugin & PluginSignIn>: View {
    @ObservedObject var plugin: Source
    @Environment(\.presentWebLogin) private var presentWebLogin

    let save: @MainActor () throws -> Void

    @State private var identifier: String
    @State private var password: String
    @State private var loginStatus: Bool?

    init(plugin: Source, save: @escaping @MainActor () throws -> Void) {
        self.plugin = plugin
        self.save = save

        _identifier = State(initialValue: plugin.configuredIdentifier)
        _password = State(initialValue: plugin.configuredPassword)
    }

    private var canLogIn: Bool {
        plugin.signInPrompt?.canSubmit(identifier: identifier, password: password) == true
    }

    var body: some View {
        let showsSession = loginStatus == true
        let isCheckingStatus = loginStatus == nil

        PluginSetupForm(
            title: "credentials", actionTitle: showsSession ? "signOut" : "signIn",
            actionRole: showsSession ? .destructive : nil, errorTitle: "failedToSaveAuthentication",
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

            if !showsSession && !isCheckingStatus {
                PluginLoginFields(
                    prompt: plugin.signInPrompt, identifier: $identifier, password: $password)
            }
        }
        .task {
            await plugin.restoreAuthentication()
            guard !Task.isCancelled else { return }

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
        if plugin.authentication?.method == .web {
            Text("sessionCookie")
        } else if !plugin.configuredIdentifier.isEmpty {
            LabeledContent(LocalizedStringKey(plugin.authentication?.identifierKey ?? "username")) {
                Text(verbatim: plugin.configuredIdentifier).lineLimit(1).truncationMode(.middle)
            }
        }
    }

    private func logout() async throws {
        try await plugin.logout(save: save)
        loginStatus = false
        identifier = ""
        password = ""
    }

    private func login() async throws {
        try await plugin.submitLogin(
            identifier: identifier, password: password, save: save,
            presentWebLogin: presentWebLogin,
            onAuthenticated: {
                loginStatus = true
                password = ""
            })
    }
}

struct PluginLoginFields: View {
    let prompt: PluginSignInPrompt?
    @Binding var identifier: String
    @Binding var password: String

    var body: some View {
        switch prompt { case .password(let useEmail):
            PluginPasswordFields(username: $identifier, password: $password, useEmail: useEmail)
            case .browser(let url):
                if let host = url?.host { LabeledContent("serverUrl") { Text(verbatim: host) } }
            case nil: EmptyView()
        }
    }
}

extension PluginSignIn {
    func submitLogin(
        identifier: String, password: String, save: @escaping @MainActor () throws -> Void,
        presentWebLogin: @MainActor (WebLoginPage.Request) -> Void,
        onAuthenticated: @escaping @MainActor () -> Void,
        onFailure: (@MainActor (Error) -> Void)? = nil
    ) async throws {
        switch signInPrompt { case .password:
            try await login(identifier: identifier, password: password, save: save)
            try Task.checkCancellation()
            onAuthenticated()
            case .browser:
                let login = try makeBrowserLogin(save: save)
                presentWebLogin(
                    .init(login: login, onAuthenticated: onAuthenticated, onFailure: onFailure))
            case nil: throw CancellationError()
        }
    }
}
