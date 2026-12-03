//
//  PluginAuthenticationForm.swift
//  mankai
//
//  Created by Travis XU on 2/12/2026.
//

import SwiftUI

protocol PluginAuthenticationCredentials: Sendable {
    mutating func autofill(from values: [String: String])
}

struct PluginAuthenticationForm<Credentials: PluginAuthenticationCredentials, Fields: View>: View {
    struct Setup {
        let title: LocalizedStringKey
        let serverSection: LocalizedStringKey
        let serverHint: LocalizedStringKey
    }

    @State private var credentials: Credentials
    @State private var serverURL = ""
    @State private var name = ""

    private let setup: Setup?
    private let credentialHint: @MainActor (Credentials) -> LocalizedStringKey?
    private let submit: @MainActor (String, String, Credentials) async throws -> Void
    private let fields: @MainActor (Binding<Credentials>) -> Fields

    init(
        credentials: Credentials, setup: Setup? = nil,
        credentialHint: @escaping @MainActor (Credentials) -> LocalizedStringKey? = { _ in nil },
        submit: @escaping @MainActor (String, String, Credentials) async throws -> Void,
        @ViewBuilder fields: @escaping @MainActor (Binding<Credentials>) -> Fields
    ) {
        _credentials = State(initialValue: credentials)
        self.setup = setup
        self.credentialHint = credentialHint
        self.submit = submit
        self.fields = fields
    }

    private var serverConfiguration: PluginURLConfiguration? { PluginURLConfiguration(serverURL) }

    var body: some View {
        let footer = credentialHint(credentials)

        PluginSetupForm(
            title: setup?.title ?? "credentials", actionTitle: setup == nil ? "save" : "add",
            errorTitle: setup == nil ? "failedToSaveAuthentication" : "failedToAddSource",
            canSubmit: setup == nil || serverConfiguration != nil, isInline: setup == nil,
            footer: footer, submit: submitForm
        ) {
            if let setup {
                Section("displayName") { TextField("default", text: $name) }

                Section {
                    TextField("serverUrl", text: $serverURL).keyboardType(.URL)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                } header: {
                    Text(setup.serverSection)
                } footer: {
                    Text(setup.serverHint)
                }

                Section {
                    fields($credentials)
                } header: {
                    Text("credentials")
                } footer: {
                    if let footer { Text(footer) }
                }
            } else {
                fields($credentials)
            }
        }
        .onChange(of: serverURL) {
            guard let configuration = serverConfiguration, !configuration.configValues.isEmpty
            else { return }
            if let name = configuration.configValues["name"] { self.name = name }
            credentials.autofill(from: configuration.configValues)
            serverURL = configuration.baseURL.absoluteString
        }
    }

    private func submitForm() async throws {
        let server = serverConfiguration?.baseURL.absoluteString ?? ""
        try await submit(server, name, credentials)
    }
}

struct PluginAPIKeyCredentials: PluginAuthenticationCredentials {
    var authMode: PluginAPIKeyAuthMode = .password
    var username = ""
    var password = ""
    var apiKey = ""

    var selectedCredentials: Self {
        switch authMode { case .password: Self(username: username, password: password) case .apiKey:
            Self(authMode: .apiKey, apiKey: apiKey)
        }
    }

    mutating func autofill(from values: [String: String]) {
        guard
            values["username"] != nil || values["password"] != nil || values["apiKey"] != nil
                || values["authMode"] != nil
        else { return }

        username = values["username"] ?? ""
        password = values["password"] ?? ""
        apiKey = values["apiKey"] ?? ""
        authMode =
            values["authMode"].flatMap(PluginAPIKeyAuthMode.init(rawValue:))
            ?? .init(apiKey: apiKey)
    }
}

struct PluginPasswordFields: View {
    @Binding var username: String
    @Binding var password: String
    var useEmail = false

    var body: some View {
        TextField(LocalizedStringKey(useEmail ? "email" : "username"), text: $username)
            .textContentType(useEmail ? .emailAddress : .username)
            .keyboardType(useEmail ? .emailAddress : .default).textInputAutocapitalization(.never)
            .autocorrectionDisabled()

        SecureField("password", text: $password).textContentType(.password)
    }
}

struct PluginAPIKeyFields: View {
    @Binding var credentials: PluginAPIKeyCredentials

    var body: some View {
        Picker("authenticationMode", selection: $credentials.authMode) {
            Text("usernameAndPassword").tag(PluginAPIKeyAuthMode.password)
            Text("apiKey").tag(PluginAPIKeyAuthMode.apiKey)
        }

        switch credentials.authMode { case .password:
            PluginPasswordFields(username: $credentials.username, password: $credentials.password)

            case .apiKey:
                SecureField("apiKey", text: $credentials.apiKey).textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
        }
    }
}
