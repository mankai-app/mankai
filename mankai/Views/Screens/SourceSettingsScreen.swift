//
//  SourceSettingsScreen.swift
//  mankai
//
//  Created by Travis XU on 21/6/2025.
//

import SwiftUI

struct SourceSettingsScreen: View {
    @State private var showModal = false
    @State private var showingRemoveConfirmation = false
    @State private var pluginIdsToRemove: [String] = []
    @State private var errorMessage: String?
    @ObservedObject var pluginService: PluginService = .shared

    private var sortedPlugins: [Plugin] {
        pluginService.plugins.sorted { plugin1, plugin2 in
            let isPlugin1AppFs = plugin1 is AppDirPlugin
            let isPlugin2AppFs = plugin2 is AppDirPlugin

            if isPlugin1AppFs, !isPlugin2AppFs {
                return true
            } else if !isPlugin1AppFs, isPlugin2AppFs {
                return false
            } else {
                return plugin1.name ?? plugin1.id < plugin2.name ?? plugin2.id
            }
        }
    }

    var body: some View {
        List {
            SettingsHeaderView(
                image: Image(systemName: "square.stack.3d.up.fill"), color: .red,
                title: String(localized: "sources"),
                description: String(localized: "sourcesDescription"))

            Section {
                NavigationLink(value: SettingsTab.Destination.sourceVerification) {
                    Label("sourceVerification", systemImage: "checkmark.shield.fill")
                }
            }

            ForEach(sortedPlugins) { plugin in
                NavigationLink(value: SettingsTab.Destination.source(plugin.id)) {
                    PluginListItemView(plugin: plugin)
                }
                .deleteDisabled(plugin is AppDirPlugin)
                .accessibilityIdentifier(AccessibilityID.Sources.item(plugin.id))
            }
            .onDelete { offsets in
                let plugins = sortedPlugins
                pluginIdsToRemove = offsets.compactMap { index in
                    let plugin = plugins[index]
                    return plugin is AppDirPlugin ? nil : plugin.id
                }
                showingRemoveConfirmation = !pluginIdsToRemove.isEmpty
            }
        }
        .toolbar {
            if sortedPlugins.contains(where: { !($0 is AppDirPlugin) }) {
                ToolbarItem(placement: .topBarTrailing) { EditButton() }
            }
            ToolbarItem(placement: .primaryAction) {
                Button(action: { showModal = true }) {
                    ToolbarIcon(systemName: "plus", legacySystemName: "plus.circle")
                }
                .accessibilityIdentifier(AccessibilityID.Sources.addButton)
            }
        }
        .navigationTitle("sources").navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showModal) { AddSourceModal() }
        .confirmationDialog(
            "removeSource", isPresented: $showingRemoveConfirmation, titleVisibility: .visible
        ) {
            Button("remove", role: .destructive) {
                let ids = pluginIdsToRemove
                pluginIdsToRemove = []
                for id in ids {
                    do { try pluginService.removePlugin(id) } catch {
                        errorMessage = error.localizedDescription
                        break
                    }
                }
            }
            Button("cancel", role: .cancel) { pluginIdsToRemove = [] }
        } message: {
            if pluginIdsToRemove.count == 1 {
                Text("removeSourceConfirmation")
            } else {
                Text("removeSourcesConfirmation")
            }
        }
        .alert(
            "failedToRemoveSource",
            isPresented: Binding(
                get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
        ) {
            Button("ok", role: .cancel) { errorMessage = nil }
        } message: {
            if let errorMessage { Text(errorMessage) }
        }
    }
}
