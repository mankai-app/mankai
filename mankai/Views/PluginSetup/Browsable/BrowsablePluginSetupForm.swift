//
//  BrowsablePluginSetupForm.swift
//  mankai
//
//  Created by Travis XU on 10/12/2026.
//

import SwiftUI

struct BrowsablePluginSetupForm<Fields: View>: View {
    let title: LocalizedStringKey
    @Binding var name: String
    @Binding var isProcessing: Bool
    let canSubmit: Bool
    var nameHint: LocalizedStringKey = "shareIdSyncHint"
    var actionTitle: LocalizedStringKey = "add"
    var errorTitle: LocalizedStringKey = "failedToAddFiles"
    let submit: @MainActor () async throws -> Void
    let onError: @MainActor (Error, LocalizedStringKey) -> Void
    @ViewBuilder let fields: () -> Fields

    var body: some View {
        Form {
            Section {
                TextField("default", text: $name)
            } header: {
                Text("displayName")
            } footer: {
                Text(nameHint)
            }

            fields()
        }
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        .modifier(
            BrowsablePluginSetupAction(
                isProcessing: $isProcessing, canSubmit: canSubmit, title: actionTitle,
                errorTitle: errorTitle, submit: submit, onError: onError))
    }
}

struct BrowsablePluginSetupAction: ViewModifier {
    @Binding var isProcessing: Bool
    let canSubmit: Bool
    var title: LocalizedStringKey = "add"
    var errorTitle: LocalizedStringKey = "failedToAddFiles"
    let submit: @MainActor () async throws -> Void
    let onError: @MainActor (Error, LocalizedStringKey) -> Void

    @State private var submission: Task<Void, Never>?

    func body(content: Content) -> some View {
        content.disabled(isProcessing).navigationBarBackButtonHidden(isProcessing)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(action: submitForm) {
                        if isProcessing { ProgressView() } else { Text(title) }
                    }
                    .disabled(!canSubmit || isProcessing)
                }
            }
            .onDisappear { submission?.cancel() }
    }

    private func submitForm() {
        guard canSubmit, !isProcessing else { return }

        isProcessing = true
        submission = Task { @MainActor in
            defer {
                submission = nil
                isProcessing = false
            }

            do {
                try Task.checkCancellation()
                try await submit()
            } catch { if !Task.isCancelled { onError(error, errorTitle) } }
        }
    }
}
