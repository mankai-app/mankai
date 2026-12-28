//
//  SourceInfoScreen.swift
//  mankai
//
//  Created by Travis XU on 26/6/2025.
//

import SwiftUI
import WrappingHStack

struct SourceInfoScreen: View {
    @ObservedObject var plugin: Plugin
    @AppStorage(SettingsKey.hideBuiltInPlugins.rawValue) private var hideBuiltInPlugins: Bool =
        SettingsDefaults.hideBuiltInPlugins

    @State private var showErrorAlert = false
    @State private var errorMessage = ""
    @State private var errorTitle = ""

    @State private var hasConfigChanges = false
    @State private var showResetConfirmation = false
    @State private var showRemoveConfirmation = false

    @Environment(\.dismiss) private var dismiss

    private var supportedCapabilities: [PluginCapability] {
        PluginCapability.allCases.filter(plugin.supports)
    }

    private var pluginSyncDisabledReason: LocalizedStringKey {
        if plugin is AppDirPlugin { return "syncSourceBuiltInDescription" }
        if plugin is ReadFsPlugin { return "syncSourceFilesystemDescription" }
        return "syncSourceMissingURLDescription"
    }

    private var mangaSyncDisabledReason: LocalizedStringKey {
        if plugin is AppDirPlugin { return "syncMangaBuiltInDescription" }
        return "syncMangaMissingIDDescription"
    }

    var body: some View {
        Group {
            List {
                Section { PluginInfoView(plugin: plugin) }

                Section("info") {
                    LabeledContent("id") { Text(plugin.id).lineLimit(1).truncationMode(.middle) }

                    PluginStatusRow(plugin: plugin)

                    if !plugin.authors.isEmpty {
                        LabeledContent("authors") { Text(plugin.authors.joined(separator: ", ")) }
                    }

                    if let homePage = plugin.homePage {
                        LabeledContent("homePage") { metadataLink(homePage) }
                    }

                    if let repository = plugin.repository {
                        LabeledContent("repository") { metadataLink(repository) }
                    }

                    let genres = plugin.availableGenres
                    if genres.isEmpty {
                        LabeledContent("availableGenres") { Text("noGenresAvailable").italic() }
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("availableGenres")
                            WrappingHStack(genres, id: \.self, lineSpacing: 8) { genre in
                                genre.label.genreTagStyle()
                            }
                        }
                    }

                    if supportedCapabilities.isEmpty {
                        LabeledContent("capabilities") { Text("none").italic() }
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("capabilities")
                            WrappingHStack(supportedCapabilities, id: \.self, lineSpacing: 8) {
                                capability in
                                Text(LocalizedStringKey(capability.rawValue)).genreTagStyle()
                            }
                        }
                    }
                }

                Section("sync") {
                    VStack(alignment: .leading, spacing: 4) {
                        LabeledContent("syncSourceAcrossDevices") {
                            StatusDot(
                                isActive: plugin.supports(.urlEncoding), activeLabel: "syncEnabled",
                                inactiveLabel: "syncDisabled")
                        }

                        if !plugin.supports(.urlEncoding) {
                            Text(pluginSyncDisabledReason).font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            Text("syncSourceDescription").font(.caption).foregroundStyle(.secondary)
                        }
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        LabeledContent("syncMangaAcrossDevices") {
                            StatusDot(
                                isActive: plugin.supports(.sync), activeLabel: "syncEnabled",
                                inactiveLabel: "syncDisabled")
                        }

                        if !plugin.supports(.sync) {
                            Text(mangaSyncDisabledReason).font(.caption).foregroundStyle(.secondary)
                        } else {
                            Text("syncMangaDescription").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityIdentifier(AccessibilityID.SourceInfo.syncManga)
                }

                if plugin is AppDirPlugin {
                    Section { Toggle("hideBuiltInSources", isOn: $hideBuiltInPlugins) }
                }

                authenticationSection

                if let configurable = plugin as? any Configurable & ObservableObject {
                    configView(for: configurable)
                }

                if !(plugin is AppDirPlugin) {
                    Section("actions") {
                        if let configurable = plugin as? any Configurable,
                            !configurable.configs.isEmpty
                        {
                            Button(
                                "resetConfigs", role: .destructive,
                                action: { showResetConfirmation = true }
                            )
                            .confirmationDialog(
                                "resetConfigs", isPresented: $showResetConfirmation,
                                titleVisibility: .visible
                            ) {
                                Button("reset", role: .destructive) {
                                    do { try configurable.resetConfigs() } catch {
                                        errorTitle = String(localized: "failedToResetConfigs")
                                        errorMessage = error.localizedDescription
                                        showErrorAlert = true
                                    }
                                }
                                Button("cancel", role: .cancel) {}
                            } message: {
                                Text("resetConfigsConfirmation")
                            }
                        }

                        Button(
                            "removeSource", role: .destructive,
                            action: { showRemoveConfirmation = true }
                        )
                        .confirmationDialog(
                            "removeSource", isPresented: $showRemoveConfirmation,
                            titleVisibility: .visible
                        ) {
                            Button("remove", role: .destructive) {
                                do {
                                    try PluginService.shared.removePlugin(plugin.id)
                                    dismiss()
                                } catch {
                                    errorTitle = String(localized: "failedToRemoveSource")
                                    errorMessage = error.localizedDescription
                                    showErrorAlert = true
                                }
                            }
                            Button("cancel", role: .cancel) {}
                        } message: {
                            Text("removeSourceConfirmation")
                        }
                    }
                }
            }
        }
        .onReceive(plugin.objectWillChange) { _ in
            if plugin is any Configurable { hasConfigChanges = true }
        }
        .onDisappear { savePluginIfNeeded() }.navigationTitle(plugin.name ?? plugin.id)
        .alert(errorTitle, isPresented: $showErrorAlert) {
            Button("ok") {}
        } message: {
            Text(errorMessage)
        }
    }

    @ViewBuilder private var authenticationSection: some View {
        if let source = plugin.interactiveSignIn, source.authentication != nil {
            loginView(for: source)
        } else {
            switch plugin.underlyingPlugin { case let source as KomgaPlugin:
                KomgaPluginViews.authentication(for: source, save: saveAuthentication)
                case let source as KavitaPlugin:
                    KavitaPluginViews.authentication(for: source, save: saveAuthentication)
                case let source as SuwayomiPlugin:
                    SuwayomiPluginViews.authentication(for: source, save: saveAuthentication)
                default: EmptyView()
            }
        }
    }

    private func loginView<Source: Plugin & PluginSignIn>(for source: Source) -> AnyView {
        AnyView(PluginLoginView(plugin: source, save: saveAuthentication))
    }

    private func saveAuthentication() throws {
        guard PluginService.shared.getPlugin(plugin.id) === plugin else {
            throw MankaiErrorCode.browseInvalidPlugin.makeError()
        }

        try PluginService.shared.savePlugin(plugin)
        hasConfigChanges = false
    }

    private func savePluginIfNeeded() {
        guard hasConfigChanges, PluginService.shared.getPlugin(plugin.id) === plugin else { return }

        do {
            try PluginService.shared.savePlugin(plugin)
            hasConfigChanges = false
        } catch {
            Logger.pluginService.error(
                "Failed to save plugin configuration: \(plugin.id)", error: error)
            errorTitle = String(localized: "failedToSetConfigValue")
            errorMessage = error.localizedDescription
            showErrorAlert = true
        }
    }

    @ViewBuilder private func metadataLink(_ value: String) -> some View {
        if let url = URL.normalizedHTTPURL(value, allowsQuery: true, allowsFragment: true) {
            Link(value, destination: url).buttonStyle(.plain)
        } else {
            Text(value)
        }
    }

    private func configView<ConfigurableObject: Configurable & ObservableObject>(
        for configurable: ConfigurableObject
    ) -> AnyView {
        AnyView(ConfigView(configurable: configurable, onPageDisappear: savePluginIfNeeded))
    }
}
