//
//  AddShareModal.swift
//  mankai
//
//  Created by Travis XU on 4/8/2026.
//

import SwiftUI

struct AddShareModal: View {
    @ObservedObject private var browseService = BrowseService.shared
    @Environment(\.dismiss) private var dismiss

    @State private var isProcessing = false
    @State private var errorTitle: LocalizedStringKey = "failedToAddShare"
    @State private var errorMessage: String?
    @State private var duplicateShare: BrowsablePlugin?

    var body: some View {
        NavigationStack {
            List {
                Section("localShares") {
                    shareTypeLink(FsBrowsablePlugin.self, title: "fs") {
                        FsBrowsablePluginSetupView(
                            isProcessing: $isProcessing, onAdd: addShare, onError: presentError)
                    }
                }

                Section("remoteShares") {
                    shareTypeLink(SmbBrowsablePlugin.self, title: "smb") {
                        SmbBrowsablePluginSetupView(
                            isProcessing: $isProcessing, onAdd: addShare, onError: presentError)
                    }
                    shareTypeLink(FtpBrowsablePlugin.self, title: "ftp") {
                        FtpBrowsablePluginSetupView(
                            isProcessing: $isProcessing, onAdd: addShare, onError: presentError)
                    }
                    shareTypeLink(NfsBrowsablePlugin.self, title: "nfs") {
                        NfsBrowsablePluginSetupView(
                            isProcessing: $isProcessing, onAdd: addShare, onError: presentError)
                    }
                    shareTypeLink(WebDavBrowsablePlugin.self, title: "webdav") {
                        WebDavBrowsablePluginSetupView(
                            isProcessing: $isProcessing, onAdd: addShare, onError: presentError)
                    }
                }

                Section("catalogs") {
                    shareTypeLink(OpdsBrowsablePlugin.self, title: "opds") {
                        OpdsBrowsablePluginSetupView(
                            isProcessing: $isProcessing, onAdd: addShare, onError: presentError)
                    }
                }
            }
            .navigationTitle("addShare").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("cancel") { dismiss() }.disabled(isProcessing)
                        .accessibilityIdentifier(AccessibilityID.AddShare.cancelButton)
                }
            }
        }
        .alert(errorTitle, isPresented: errorIsPresented) {
            Button("ok", role: .cancel) { errorMessage = nil }
        } message: {
            if let errorMessage { Text(errorMessage) }
        }
        .alert("duplicateShareTitle", isPresented: duplicateShareIsPresented) {
            Button("overwrite", role: .destructive) { resolveDuplicateShare(with: .overwrite) }
            Button("addAsLocalShare") { resolveDuplicateShare(with: .makeLocal) }
            Button("cancel", role: .cancel) { duplicateShare = nil }
        } message: {
            if let duplicateShare {
                Text(
                    String(
                        format: String(localized: "duplicateShareIdOptionsMessageFormat"),
                        locale: .current, duplicateShare.id))
            }
        }
    }

    private func shareTypeLink<Destination: View>(
        _ type: Plugin.Type, title: LocalizedStringKey, @ViewBuilder destination: () -> Destination
    ) -> some View {
        NavigationLink {
            destination()
        } label: {
            HStack(spacing: 12) {
                PluginIconView(type: type)
                Text(title)
            }
        }
    }

    private var errorIsPresented: Binding<Bool> {
        Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
    }

    private var duplicateShareIsPresented: Binding<Bool> {
        Binding(get: { duplicateShare != nil }, set: { if !$0 { duplicateShare = nil } })
    }

    private func addShare(_ share: BrowsablePlugin) {
        do {
            try browseService.addPlugin(share)
            dismiss()
        } catch let error where MankaiErrorCode.pluginDuplicateId.matches(error) {
            duplicateShare = share
        } catch { presentError(error) }
    }

    private func resolveDuplicateShare(with conflictResolution: BrowsePluginAddConflictResolution) {
        guard let duplicateShare else { return }
        self.duplicateShare = nil

        do {
            try browseService.addPlugin(duplicateShare, conflictResolution: conflictResolution)
            dismiss()
        } catch { presentError(error) }
    }

    private func presentError(_ error: Error, title: LocalizedStringKey = "failedToAddShare") {
        errorTitle = title
        errorMessage = error.localizedDescription
    }
}
