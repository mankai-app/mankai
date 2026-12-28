//
//  WiFiUploadModal.swift
//  mankai
//
//  Created by Travis XU on 20/12/2026.
//

import SwiftUI
import UIKit

@MainActor struct WiFiUploadModal: View {
    private static let username = "mankai"

    let onImported: @MainActor @Sendable () -> Void

    @ObservedObject private var server = HTTPServerService.shared
    @Environment(\.dismiss) private var dismiss
    @State private var previousIdleTimerDisabled: Bool?
    @State private var requiresAuthentication = true
    @State private var password = String(Int.random(in: 10_000...99_999))
    @State private var startError: String?

    var body: some View {
        let status = serverStatus

        NavigationStack {
            Form {
                Section {
                    LabeledContent("status") { StatusDot(color: status.color, label: status.label) }
                        .accessibilityIdentifier(AccessibilityID.WiFiUpload.status)
                    if server.state == .running, let uploadAddress = server.uploadAddress {
                        LabeledContent("serverUrl") {
                            Text(verbatim: uploadAddress).monospaced().textSelection(.enabled)
                        }
                    }
                } header: {
                    Text("httpServer")
                } footer: {
                    if server.state == .running {
                        if server.uploadAddress == nil {
                            Text("wifiUploadNoAddress")
                        } else {
                            Text("wifiUploadOpenBrowser")
                        }
                    }
                }

                Section {
                    Toggle("wifiUploadRequireAuthentication", isOn: $requiresAuthentication)
                    if requiresAuthentication {
                        LabeledContent("username") {
                            Text(verbatim: Self.username).monospaced().textSelection(.enabled)
                        }
                        LabeledContent("password") {
                            Text(verbatim: password).monospacedDigit().textSelection(.enabled)
                        }
                    }
                }

                Section {
                    LabeledContent("wifiUploadBooksImported") {
                        Text(server.successfulUploads, format: .number).monospacedDigit()
                    }
                }
            }
            .navigationTitle("wifiUpload").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("close") { dismiss() }
                        .accessibilityIdentifier(AccessibilityID.WiFiUpload.closeButton)
                }
            }
        }
        .alert(
            "error",
            isPresented: Binding(get: { startError != nil }, set: { if !$0 { startError = nil } }),
            presenting: startError
        ) { _ in
            Button("ok", role: .cancel) {}
        } message: { message in
            Text(verbatim: message)
        }
        .onAppear {
            if previousIdleTimerDisabled == nil {
                previousIdleTimerDisabled = UIApplication.shared.isIdleTimerDisabled
            }
            UIApplication.shared.isIdleTimerDisabled = true
            configureServer()
        }
        .onChange(of: requiresAuthentication) { _, _ in configureServer() }
        .onChange(of: server.startError) { _, error in if let error { startError = error } }
        .onDisappear {
            server.stop()
            if let previousIdleTimerDisabled {
                UIApplication.shared.isIdleTimerDisabled = previousIdleTimerDisabled
                self.previousIdleTimerDisabled = nil
            }
        }
    }

    private var serverStatus: (color: Color, label: LocalizedStringKey) {
        switch server.state { case .stopped: (.red, "wifiUploadServerStopped") case .starting:
            (.orange, "wifiUploadServerStarting")
            case .running: (.green, "wifiUploadServerRunning")
            case .stopping: (.orange, "wifiUploadServerStopping")
            case .retrying: (.orange, "wifiUploadServerRetrying")
        }
    }

    private func configureServer() {
        startError = nil
        let credentials = requiresAuthentication ? (Self.username, password) : nil
        do {
            try server.start(credentials: credentials) { [onImported] succeeded, _ in
                if succeeded > 0 { onImported() }
            }
        } catch {
            server.stop()
            startError = error.localizedDescription
        }
    }
}
