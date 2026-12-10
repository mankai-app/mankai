//
//  SmbBrowsablePluginSetupView.swift
//  mankai
//
//  Created by Travis XU on 10/12/2026.
//

import SwiftSMB
import SwiftUI

struct SmbBrowsablePluginSetupView: View {
    @Binding var isProcessing: Bool
    let onAdd: @MainActor (BrowsablePlugin) -> Void
    let onError: @MainActor (Error, LocalizedStringKey) -> Void

    @State private var name = ""
    @State private var host = ""
    @State private var port = "445"
    @State private var username = ""
    @State private var password = ""
    @State private var shares: [SMB.Share] = []
    @State private var selectedShare: SMB.Share?
    @State private var showingShareSelection = false

    private var canSubmit: Bool {
        !host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !port.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        BrowsablePluginSetupForm(
            title: "smb", name: $name, isProcessing: $isProcessing, canSubmit: canSubmit,
            actionTitle: "selectShare", errorTitle: "failedToDiscoverSmbShares",
            submit: discoverShares, onError: onError
        ) {
            Section {
                TextField("host", text: $host).textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                TextField("port", text: $port).keyboardType(.numberPad)

                PluginPasswordFields(username: $username, password: $password)
            } header: {
                Text("smbSettings")
            } footer: {
                Text("smbSettingsFooter")
            }
        }
        .navigationDestination(isPresented: $showingShareSelection) { shareSelection }
    }

    private var shareSelection: some View {
        List {
            if shares.isEmpty {
                ContentUnavailableView(
                    "noSmbShares", systemImage: "externaldrive.badge.xmark",
                    description: Text("noSmbSharesDescription"))
            } else {
                Section {
                    ForEach(shares, id: \.name) { share in
                        Button {
                            selectedShare = share
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Label(share.name, systemImage: "externaldrive.fill")
                                    if let remark = share.remark, !remark.isEmpty {
                                        Text(remark).font(.caption).foregroundStyle(.secondary)
                                            .lineLimit(2)
                                    }
                                }
                                Spacer()
                                if selectedShare == share {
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
        .navigationTitle("selectShare").navigationBarTitleDisplayMode(.inline)

        .modifier(
            BrowsablePluginSetupAction(
                isProcessing: $isProcessing, canSubmit: selectedShare != nil,
                submit: submitSelection, onError: onError))
    }

    private var parsedPort: Int? {
        guard let portValue = Int(port.trimmingCharacters(in: .whitespacesAndNewlines)),
            (1...65535).contains(portValue)
        else { return nil }
        return portValue
    }

    private func discoverShares() async throws {
        guard let portValue = parsedPort else {
            throw MankaiErrorCode.browseSmbInvalidConnectionConfiguration.makeError()
        }

        let discoveredShares = try await SmbSession.discoverShares(
            host: host, port: portValue, username: username, password: password)
        try Task.checkCancellation()

        shares = discoveredShares
        if discoveredShares.count == 1, let share = discoveredShares.first {
            selectedShare = share
            do { try await addShare(share, port: portValue) } catch {
                if !Task.isCancelled { onError(error, "failedToAddFiles") }
            }
        } else {
            selectedShare = nil
            showingShareSelection = true
        }
    }

    private func submitSelection() async throws {
        guard let selectedShare, let portValue = parsedPort else { return }
        try await addShare(selectedShare, port: portValue)
    }

    private func addShare(_ selectedShare: SMB.Share, port: Int) async throws {
        let configuration = try SmbConnectionConfiguration(
            host: host, port: port, share: selectedShare.name, username: username,
            password: password)
        let session = SmbSession(configuration: configuration)
        let share = try await SmbBrowsablePlugin(session: session, name: name)
        try Task.checkCancellation()
        onAdd(share)
    }
}
