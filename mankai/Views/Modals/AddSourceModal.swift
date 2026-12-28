//
//  AddSourceModal.swift
//  mankai
//
//  Created by Travis XU on 22/6/2025.
//

import SwiftUI

struct AddSourceModal: View {
    @Environment(\.dismiss) var dismiss

    @State private var errorMessage: String?
    @State private var duplicatePlugin: Plugin?
    @State private var webLogin: WebLoginPage.Request?

    var body: some View {
        NavigationStack {
            List {
                Section("localSources") {
                    sourceLink(ReadFsPlugin.self, title: "fs") {
                        FolderPluginSetupView(onAdd: addPlugin)
                    }
                }

                Section("remoteSources") {
                    sourceLink(JsPlugin.self, title: "js") { JsPluginSetupView(onAdd: addPlugin) }
                    sourceLink(HttpPlugin.self, title: "mankaiCompatible") {
                        HttpPluginSetupView(onAdd: addPlugin)
                    }
                }

                Section("integrations") {
                    sourceLink(KomgaPlugin.self, title: "komgaServer") {
                        KomgaPluginViews.setup(onAdd: addPlugin)
                    }
                    sourceLink(KavitaPlugin.self, title: "kavitaServer") {
                        KavitaPluginViews.setup(onAdd: addPlugin)
                    }
                    sourceLink(SuwayomiPlugin.self, title: "suwayomiServer") {
                        SuwayomiPluginViews.setup(onAdd: addPlugin)
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline).navigationTitle("addSource")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("cancel") { dismiss() }
                        .accessibilityIdentifier(AccessibilityID.AddSource.cancelButton)
                }
            }
        }
        .webLoginSheet($webLogin)
        .alert(
            "failedToAddSource",
            isPresented: Binding(
                get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
        ) {
            Button("ok", role: .cancel) {}
        } message: {
            if let errorMessage { Text(errorMessage) }
        }
        .alert("duplicateSourceTitle", isPresented: duplicatePluginIsPresented) {
            Button("overwrite", role: .destructive) { overwriteDuplicatePlugin() }
            Button("cancel", role: .cancel) { duplicatePlugin = nil }
        } message: {
            if let duplicatePlugin {
                Text(
                    String(
                        format: String(localized: "duplicateSourceIdMessageFormat"),
                        duplicatePlugin.id))
            }
        }
    }

    private func sourceLink<Destination: View>(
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

    private var duplicatePluginIsPresented: Binding<Bool> {
        Binding(get: { duplicatePlugin != nil }, set: { if !$0 { duplicatePlugin = nil } })
    }

    private func addPlugin(_ plugin: Plugin) {
        do {
            if PluginService.shared.getPlugin(plugin.id) !== plugin {
                try PluginService.shared.addPlugin(plugin)
            }
            dismiss()
        } catch let error where MankaiErrorCode.pluginDuplicateId.matches(error) {
            duplicatePlugin = plugin
        } catch { errorMessage = error.localizedDescription }
    }

    private func overwriteDuplicatePlugin() {
        guard let duplicatePlugin else { return }
        self.duplicatePlugin = nil

        do {
            try PluginService.shared.addPlugin(duplicatePlugin, conflictResolution: .overwrite)
            dismiss()
        } catch { errorMessage = error.localizedDescription }
    }
}
