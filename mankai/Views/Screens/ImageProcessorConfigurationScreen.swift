//
//  ImageProcessorConfigurationScreen.swift
//  mankai
//
//  Created by Travis XU on 26/9/2026.
//

import SwiftUI

struct ImageProcessorConfigurationScreen: View {
    @Environment(\.dismiss) private var dismiss
    let id: String
    @ObservedObject private var service = ImageProcessingService.shared
    @State private var showResetConfirmation = false
    @State private var showRemoveConfirmation = false

    private var model: ImageProcessorInstance? { service.processors.first(where: { $0.id == id }) }

    var body: some View {
        Form {
            if let model {
                if model.type == RemoteImageProcessor.type,
                    let processor = service.processor(id: id, as: RemoteImageProcessor.self)
                {
                    Section("info") {
                        LabeledContent("id") { Text(processor.remoteID) }
                        LabeledContent("server") {
                            Text(processor.serverURL).lineLimit(1).truncationMode(.middle)
                        }
                        if let version = processor.version {
                            LabeledContent("version") { Text(version) }
                        }
                        if !processor.authors.isEmpty {
                            LabeledContent("authors") {
                                Text(processor.authors.joined(separator: ", "))
                            }
                        }
                        if let repository = processor.repository {
                            LabeledContent("repository") { Text(repository) }
                        }
                    }

                    if processor.authenticationEnabled {
                        RemoteImageProcessorCredentialsSection(processor: processor)
                            .id(ObjectIdentifier(processor))
                    }
                }

                if let configurable = model.processor as? any Configurable & ObservableObject {
                    configView(for: configurable)
                }

                ProcessorPreviewSection(instance: model).id(ObjectIdentifier(model.processor))

                Section("actions") {
                    if let configurable = model.processor as? any Configurable,
                        !configurable.configs.isEmpty
                    {
                        Button("resetConfigs", role: .destructive) { showResetConfirmation = true }
                            .confirmationDialog(
                                "resetConfigs", isPresented: $showResetConfirmation,
                                titleVisibility: .visible
                            ) {
                                Button("reset", role: .destructive) {
                                    do { try configurable.resetConfigs() } catch {
                                        service.errorMessage = error.localizedDescription
                                    }
                                }
                                Button("cancel", role: .cancel) {}
                            } message: {
                                Text("resetConfigsConfirmation")
                            }
                    }

                    Button("remove", role: .destructive) { showRemoveConfirmation = true }
                        .confirmationDialog(
                            "remove", isPresented: $showRemoveConfirmation,
                            titleVisibility: .visible
                        ) {
                            Button("remove", role: .destructive) {
                                service.remove(ids: [id])
                                if !service.processors.contains(where: { $0.id == id }) {
                                    dismiss()
                                }
                            }
                            Button("cancel", role: .cancel) {}
                        } message: {
                            Text("removeImageProcessorsConfirmation")
                        }
                }
            } else {
                ContentUnavailableView("imageProcessorRemoved", systemImage: "slider.horizontal.3")
            }
        }
        .navigationTitle(model?.title ?? "").navigationBarTitleDisplayMode(.inline)
        .alert(
            "error",
            isPresented: Binding(
                get: { service.errorMessage != nil }, set: { if !$0 { service.errorMessage = nil } }
            )
        ) {
            Button("ok", role: .cancel) { service.errorMessage = nil }
        } message: {
            Text(service.errorMessage ?? "")
        }
    }

    private func configView<ConfigurableObject: Configurable & ObservableObject>(
        for configurable: ConfigurableObject
    ) -> AnyView { AnyView(ConfigView(configurable: configurable)) }
}

private struct RemoteImageProcessorCredentialsSection: View {
    @ObservedObject var processor: RemoteImageProcessor
    @State private var username = ""
    @State private var password = ""
    @State private var submission: Task<Void, Never>?
    @State private var errorMessage: String?

    private var trimmedUsername: String { username.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSignIn: Bool { !trimmedUsername.isEmpty && !password.isEmpty }

    var body: some View {
        let signedInUsername = processor.username
        let showsSession = signedInUsername != nil
        let actionTitle: LocalizedStringKey = showsSession ? "signOut" : "signIn"

        Section("credentials") {
            VStack(alignment: .leading, spacing: 4) {
                LabeledContent("authenticationStatus") {
                    StatusDot(
                        isActive: showsSession, activeLabel: "signedIn", inactiveLabel: "signedOut")
                }

                if let signedInUsername {
                    LabeledContent("username") {
                        Text(verbatim: signedInUsername).lineLimit(1).truncationMode(.middle)
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
            }

            if !showsSession {
                Group {
                    TextField("username", text: $username).textContentType(.username)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("password", text: $password).textContentType(.password)
                }
                .disabled(submission != nil)
            }

            Button(role: showsSession ? .destructive : nil, action: submitForm) {
                if submission != nil { ProgressView() } else { Text(actionTitle) }
            }
            .disabled(submission != nil || (!showsSession && !canSignIn))
        }
        .onDisappear {
            submission?.cancel()
            password = ""
        }
        .alert(
            "failedToSaveAuthentication",
            isPresented: Binding(
                get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
        ) {
            Button("ok", role: .cancel) {}
        } message: {
            if let errorMessage { Text(errorMessage) }
        }
    }

    private func submitForm() {
        let signingOut = processor.username != nil
        guard submission == nil, signingOut || canSignIn else { return }
        let username = trimmedUsername
        let password = password

        submission = Task {
            defer { submission = nil }

            do {
                try Task.checkCancellation()
                if signingOut {
                    processor.logout()
                    self.username = ""
                } else {
                    try await processor.login(username: username, password: password)
                }
                self.password = ""
            } catch { if !Task.isCancelled { errorMessage = error.localizedDescription } }
        }
    }
}

private struct ProcessorPreviewSection: View {
    @StateObject private var service: ImageProcessingService
    @State private var signedInUsername: String?
    private let remoteProcessor: RemoteImageProcessor?

    init(instance: ImageProcessorInstance) {
        var previewInstance = instance
        previewInstance.isEnabled = true
        _service = StateObject(wrappedValue: ImageProcessingService(processors: [previewInstance]))
        let remoteProcessor = instance.processor as? RemoteImageProcessor
        self.remoteProcessor = remoteProcessor
        _signedInUsername = State(initialValue: remoteProcessor?.username)
    }

    var body: some View {
        Section("imageProcessorPreview") {
            ImageProcessingPreview(service: service).id(signedInUsername)
        }
        .onReceive(service.previewChanges) { _ in signedInUsername = remoteProcessor?.username }
    }
}
