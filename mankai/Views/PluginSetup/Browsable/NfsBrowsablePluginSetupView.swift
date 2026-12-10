//
//  NfsBrowsablePluginSetupView.swift
//  mankai
//
//  Created by Travis XU on 10/12/2026.
//

import SwiftUI

struct NfsBrowsablePluginSetupView: View {
    @Binding var isProcessing: Bool
    let onAdd: @MainActor (BrowsablePlugin) -> Void
    let onError: @MainActor (Error, LocalizedStringKey) -> Void

    @State private var name = ""
    @State private var host = ""
    @State private var exports: [String] = []
    @State private var selectedExport: String?
    @State private var showingExportSelection = false

    var body: some View {
        BrowsablePluginSetupForm(
            title: "nfs", name: $name, isProcessing: $isProcessing,
            canSubmit: !host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            actionTitle: "selectExport", errorTitle: "failedToDiscoverNfsExports",
            submit: discoverExports, onError: onError
        ) {
            Section("nfsSettings") {
                TextField("host", text: $host).textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
        }
        .navigationDestination(isPresented: $showingExportSelection) { exportSelection }
    }

    private var exportSelection: some View {
        List {
            if exports.isEmpty {
                ContentUnavailableView(
                    "noNfsExports", systemImage: "externaldrive.badge.xmark",
                    description: Text("noNfsExportsDescription"))
            } else {
                Section {
                    ForEach(exports, id: \.self) { export in
                        Button {
                            selectedExport = export
                        } label: {
                            HStack {
                                Label(export, systemImage: "externaldrive.fill")
                                Spacer()
                                if selectedExport == export {
                                    Image(systemName: "checkmark").foregroundStyle(.tint)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    Spacer(minLength: 0)
                }
            }
        }
        .navigationTitle("selectExport").navigationBarTitleDisplayMode(.inline)

        .modifier(
            BrowsablePluginSetupAction(
                isProcessing: $isProcessing, canSubmit: selectedExport != nil,
                submit: submitSelection, onError: onError))
    }

    private func discoverExports() async throws {
        let discoveredExports = try await NfsSession.discoverExports(host: host)
        try Task.checkCancellation()

        exports = discoveredExports
        if discoveredExports.count == 1, let export = discoveredExports.first {
            selectedExport = export
            do { try await addShare(export) } catch {
                if !Task.isCancelled { onError(error, "failedToAddFiles") }
            }
        } else {
            selectedExport = nil
            showingExportSelection = true
        }
    }

    private func submitSelection() async throws {
        guard let selectedExport else { return }
        try await addShare(selectedExport)
    }

    private func addShare(_ export: String) async throws {
        let configuration = try NfsConnectionConfiguration(host: host, export: export)
        let session = NfsSession(configuration: configuration)
        let share = try await NfsBrowsablePlugin(session: session, name: name)
        try Task.checkCancellation()
        onAdd(share)
    }
}
