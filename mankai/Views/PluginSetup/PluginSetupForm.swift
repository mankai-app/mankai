//
//  PluginSetupForm.swift
//  mankai
//
//  Created by Travis XU on 2/12/2026.
//

import SwiftUI

struct PluginSetupForm<Fields: View>: View {
    private let title: LocalizedStringKey
    private let actionTitle: LocalizedStringKey
    private let actionRole: ButtonRole?
    private let errorTitle: LocalizedStringKey
    private let canSubmit: Bool
    private let isSubmitting: Bool
    private let isInline: Bool
    private let footer: LocalizedStringKey?
    private let submit: @MainActor () async throws -> Void
    private let fields: Fields

    @State private var submission: Task<Void, Never>?
    @State private var errorMessage: String?

    init(
        title: LocalizedStringKey, actionTitle: LocalizedStringKey = "add",
        actionRole: ButtonRole? = nil, errorTitle: LocalizedStringKey = "failedToAddSource",
        canSubmit: Bool, isSubmitting: Bool = false, isInline: Bool = false,
        footer: LocalizedStringKey? = nil, submit: @escaping @MainActor () async throws -> Void,
        @ViewBuilder fields: () -> Fields
    ) {
        self.title = title
        self.actionTitle = actionTitle
        self.actionRole = actionRole
        self.errorTitle = errorTitle
        self.canSubmit = canSubmit
        self.isSubmitting = isSubmitting
        self.isInline = isInline
        self.footer = footer
        self.submit = submit
        self.fields = fields()
    }

    private var isBusy: Bool { isSubmitting || submission != nil }

    var body: some View {
        Group {
            if isInline {
                Section {
                    fields.disabled(isBusy)
                    submitButton
                } header: {
                    Text(title)
                } footer: {
                    if let footer { Text(footer) }
                }
            } else {
                Form { fields }.disabled(isBusy).navigationTitle(title)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { submitButton } }
                    .onDisappear { submission?.cancel() }
            }
        }
        .alert(
            errorTitle,
            isPresented: Binding(
                get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
        ) {
            Button("ok", role: .cancel) {}
        } message: {
            if let errorMessage { Text(errorMessage) }
        }
    }

    private var submitButton: some View {
        Button(role: actionRole, action: submitForm) {
            if isBusy { ProgressView() } else { Text(actionTitle) }
        }
        .disabled(!canSubmit || isBusy)
    }

    private func submitForm() {
        guard canSubmit, !isBusy else { return }

        submission = Task {
            defer { submission = nil }

            do {
                try Task.checkCancellation()
                try await submit()
            } catch { if !Task.isCancelled { errorMessage = error.localizedDescription } }
        }
    }
}
