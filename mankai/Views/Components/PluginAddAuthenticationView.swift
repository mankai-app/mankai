//
//  PluginAddAuthenticationView.swift
//  mankai
//
//  Created by Travis XU on 4/12/2026.
//

import SwiftUI

struct AuthenticatingPluginSetupForm<Fields: View>: View {
    let title: LocalizedStringKey
    let canSubmit: Bool
    let load: @MainActor () async throws -> any Plugin & PluginLoginSource
    let onAdd: @MainActor (Plugin) -> Void
    @ViewBuilder let fields: () -> Fields

    @State private var authentication: AddedSourceAuthentication?

    var body: some View {
        PluginSetupForm(title: title, canSubmit: canSubmit, submit: addPlugin, fields: fields)
            .pluginAddAuthentication($authentication, onAdd: onAdd)
    }

    private func addPlugin() async throws {
        let plugin = try await load()
        if let source = try AddedSourceAuthentication.add(plugin) {
            authentication = source
        } else {
            onAdd(plugin)
        }
    }
}

extension View {
    func pluginAddAuthentication(
        _ authentication: Binding<AddedSourceAuthentication?>,
        onAdd: @escaping @MainActor (Plugin) -> Void
    ) -> some View {
        navigationDestination(item: authentication) { source in
            PluginAddAuthenticationView(source: source) { keep in
                authentication.wrappedValue = nil
                if keep, source.isInstalled { onAdd(source.installed) }
            }
            .id(source)
        }
    }
}

struct AddedSourceAuthentication: Hashable {
    let id: String
    let plugin: any PluginLoginSource
    let name: String
    let installed: Plugin

    @MainActor static func add(_ plugin: Plugin) throws -> Self? {
        guard let source = plugin as? any PluginLoginSource, source.authentication != nil,
            PluginService.shared.getPlugin(plugin.id) == nil
        else { return nil }

        let installed = try PluginService.shared.addPlugin(plugin)
        return Self(
            id: plugin.id, plugin: source, name: plugin.name ?? plugin.id, installed: installed)
    }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.installed === rhs.installed }

    func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(installed)) }

    @MainActor var isInstalled: Bool { PluginService.shared.getPlugin(id) === installed }

    @MainActor func save() throws {
        guard isInstalled else { throw MankaiErrorCode.browseInvalidPlugin.makeError() }

        try PluginService.shared.savePlugin(installed)
    }

    @MainActor func remove() throws { if isInstalled { try PluginService.shared.removePlugin(id) } }
}

private struct PluginAddAuthenticationView: View {
    let source: AddedSourceAuthentication
    let onComplete: @MainActor (Bool) -> Void

    @State private var identifier: String
    @State private var password: String
    @State private var didStart = false
    @State private var isAttemptingLogin = false
    @State private var failure: String?
    @State private var removalError: String?
    @State private var webLogin: WebLoginPage.Login?
    @State private var webLoginError: String?

    init(source: AddedSourceAuthentication, onComplete: @escaping @MainActor (Bool) -> Void) {
        self.source = source
        self.onComplete = onComplete
        _identifier = State(initialValue: source.plugin.configuredIdentifier)
        _password = State(initialValue: source.plugin.configuredPassword)
    }

    private var plugin: any PluginLoginSource { source.plugin }

    private var isWeb: Bool { plugin.authentication?.method == .web }

    private var canLogIn: Bool {
        !isAttemptingLogin
            && (isWeb
                || (!identifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    && !password.isEmpty))
    }

    var body: some View {
        PluginSetupForm(
            title: "signIn", actionTitle: "signIn", canSubmit: canLogIn,
            isSubmitting: isAttemptingLogin, submit: attemptLogin
        ) {
            Section {
                if isWeb {
                    if let host = plugin.webLoginURL?.host {
                        LabeledContent("serverUrl") { Text(verbatim: host) }
                    }
                } else {
                    PluginPasswordFields(
                        username: $identifier, password: $password,
                        useEmail: plugin.authentication?.useEmail == true)
                }
            } header: {
                Text(source.name)
            }
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("cancel", action: cancelAddingSource).disabled(isAttemptingLogin)
            }
        }
        .navigationBarBackButtonHidden().interactiveDismissDisabled()
        .sheet(item: $webLogin, onDismiss: handleWebLoginDismissal) { login in
            NavigationStack {
                WebLoginPage(
                    login: login, onFailure: { closeWebLogin(error: $0.localizedDescription) },
                    onCancel: { closeWebLogin(error: String(localized: "webSignInCancelled")) }
                ) { closeWebLogin(error: nil) }
            }
            .interactiveDismissDisabled()
        }
        .alert(
            "signInFailed",
            isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })
        ) {
            Button("tryAgain") { if isWeb { Task { await attemptLogin() } } }
            Button("addWithoutSigningIn", role: .destructive) { onComplete(true) }
            Button("dontAdd", role: .cancel) { cancelAddingSource() }
        } message: {
            if let failure { Text(failure) }
        }
        .alert(
            "failedToRemoveSource",
            isPresented: Binding(
                get: { removalError != nil }, set: { if !$0 { removalError = nil } })
        ) {
            Button("retry") { cancelAddingSource() }
            Button("ok", role: .cancel) {}
        } message: {
            if let removalError { Text(removalError) }
        }
        .task {
            guard !didStart else { return }
            didStart = true
            if canLogIn { await attemptLogin() }
        }
    }

    private func attemptLogin() async {
        guard canLogIn else { return }
        isAttemptingLogin = true
        defer { isAttemptingLogin = false }

        do {
            guard source.isInstalled else { throw MankaiErrorCode.browseInvalidPlugin.makeError() }

            if isWeb {
                webLogin = try plugin.webLogin { [source, error = $webLoginError] in
                    guard error.wrappedValue == nil else { throw CancellationError() }
                    try source.save()
                }
            } else {
                try await plugin.login(
                    identifier: identifier, password: password, save: source.save)
                try Task.checkCancellation()
                onComplete(true)
            }
        } catch { if !Task.isCancelled { failure = error.localizedDescription } }
    }

    private func closeWebLogin(error: String?) {
        guard webLogin != nil else { return }
        webLoginError = error
        webLogin = nil
    }

    private func handleWebLoginDismissal() {
        if let webLoginError {
            self.webLoginError = nil
            failure = webLoginError
        } else {
            onComplete(true)
        }
    }

    private func cancelAddingSource() {
        do {
            try source.remove()
            onComplete(false)
        } catch { removalError = error.localizedDescription }
    }
}
