//
//  FtpBrowsablePluginSetupView.swift
//  mankai
//
//  Created by Travis XU on 10/12/2026.
//

import SwiftUI

struct FtpBrowsablePluginSetupView: View {
    @Binding var isProcessing: Bool
    let onAdd: @MainActor (BrowsablePlugin) -> Void
    let onError: @MainActor (Error, LocalizedStringKey) -> Void

    @State private var name = ""
    @State private var host = ""
    @State private var transferProtocol: FtpTransferProtocol = .ftp
    @State private var port = ""
    @State private var username = ""
    @State private var password = ""

    private var canSubmit: Bool {
        !host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (transferProtocol != .sftp
                || !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    var body: some View {
        BrowsablePluginSetupForm(
            title: "ftp", name: $name, isProcessing: $isProcessing, canSubmit: canSubmit,
            submit: addShare, onError: onError
        ) {
            Section {
                Picker("fileTransferProtocol", selection: $transferProtocol) {
                    ForEach(FtpTransferProtocol.allCases, id: \.self) { mode in
                        switch mode { case .ftp: Text("ftp").tag(mode) case .sftp:
                            Text(verbatim: "SFTP").tag(mode)
                            case .ftpsExplicit: Text("ftpsExplicit").tag(mode)
                            case .ftps: Text("ftpsImplicit").tag(mode)
                        }
                    }
                }

                TextField("host", text: $host).textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                TextField(
                    "port", text: $port,
                    prompt: Text(verbatim: String(transferProtocol.defaultPort))
                )
                .keyboardType(.numberPad)

                PluginPasswordFields(username: $username, password: $password)
            } header: {
                Text("ftpSettings")
            } footer: {
                Text("ftpSettingsFooter")
            }
        }
    }

    private var parsedPort: Int? {
        let port = port.trimmingCharacters(in: .whitespacesAndNewlines)
        if port.isEmpty { return transferProtocol.defaultPort }
        guard let portValue = Int(port), URL.isValidPort(portValue) else { return nil }
        return portValue
    }

    private func addShare() async throws {
        guard let portValue = parsedPort else {
            throw MankaiErrorCode.browseFtpInvalidConnectionConfiguration.makeError()
        }

        let configuration = try FtpConnectionConfiguration(
            transferProtocol: transferProtocol, host: host, port: portValue, username: username,
            password: password)
        let session = FtpSession(configuration: configuration)
        let share = try await FtpBrowsablePlugin(session: session, name: name)
        try Task.checkCancellation()
        onAdd(share)
    }
}
