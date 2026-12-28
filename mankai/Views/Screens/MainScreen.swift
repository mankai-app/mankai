//
//  MainScreen.swift
//  mankai
//
//  Created by Travis XU on 20/6/2025.
//

import SwiftUI
import UIKit
import UniformTypeIdentifiers

private struct OpenFilesDestinationKey: EnvironmentKey {
    static let defaultValue: @MainActor (FilesTab.Destination) -> Void = { _ in }
}

private struct OpenMankaiLinksKey: EnvironmentKey {
    static let defaultValue: @MainActor ([URL]) -> Void = { _ in }
}

private struct OpenSettingsDestinationKey: EnvironmentKey {
    static let defaultValue: @MainActor (SettingsTab.Destination) -> Void = { _ in }
}

private struct PresentSelectCollectionKey: EnvironmentKey {
    static let defaultValue: @MainActor (SelectCollectionModal.Request) -> Void = { _ in }
}

private struct PresentWebLoginKey: EnvironmentKey {
    static let defaultValue: @MainActor (WebLoginPage.Request) -> Void = { _ in }
}

private struct SetTabBarHiddenKey: EnvironmentKey {
    static let defaultValue: @MainActor (Bool, UUID) -> Void = { _, _ in }
}

extension EnvironmentValues {
    var setTabBarHidden: @MainActor (Bool, UUID) -> Void {
        get { self[SetTabBarHiddenKey.self] }
        set { self[SetTabBarHiddenKey.self] = newValue }
    }

    var openFilesDestination: @MainActor (FilesTab.Destination) -> Void {
        get { self[OpenFilesDestinationKey.self] }
        set { self[OpenFilesDestinationKey.self] = newValue }
    }

    var openMankaiLinks: @MainActor ([URL]) -> Void {
        get { self[OpenMankaiLinksKey.self] }
        set { self[OpenMankaiLinksKey.self] = newValue }
    }

    var openSettingsDestination: @MainActor (SettingsTab.Destination) -> Void {
        get { self[OpenSettingsDestinationKey.self] }
        set { self[OpenSettingsDestinationKey.self] = newValue }
    }

    var presentSelectCollection: @MainActor (SelectCollectionModal.Request) -> Void {
        get { self[PresentSelectCollectionKey.self] }
        set { self[PresentSelectCollectionKey.self] = newValue }
    }

    var presentWebLogin: @MainActor (WebLoginPage.Request) -> Void {
        get { self[PresentWebLoginKey.self] }
        set { self[PresentWebLoginKey.self] = newValue }
    }
}

struct MainScreen: View {
    private enum Tab: Hashable { case home, browse, files, settings }

    @State private var selectedTab: Tab = .home
    @State private var mangaDetailsRoute: MangaDetailsRoute?
    @State private var tabBarHideRequests: Set<UUID> = []
    @State private var showingFileImporter = false
    @State private var showingURLImporter = false
    @State private var filesDestination: FilesTab.Destination?
    @State private var sourceImportRequest: SourceImportRequest?
    @State private var syncSetupRequest: SyncSetupRequest?
    @State private var isApplyingSyncSetup = false
    @State private var settingsDestination: SettingsTab.Destination?
    @State private var selectCollectionRequest: SelectCollectionModal.Request?
    @State private var webLogin: WebLoginPage.Request?
    @State private var lastCheckedPasteboardChangeCount: Int?

    @AppStorage(SettingsKey.checkClipboard.rawValue) private var checkClipboard: Bool =
        SettingsDefaults.checkClipboard

    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let replacesExistingSettings =
            syncSetupRequest != nil && SyncService.shared.hasExistingSettings
        let syncSetupTitle: LocalizedStringKey =
            replacesExistingSettings ? "replaceSyncSettings" : "applySyncSettings"

        TabView(selection: $selectedTab) {
            Group {
                HomeTab(mangaDetailsRoute: $mangaDetailsRoute).tag(Tab.home)
                    .tabItem {
                        Label("home", systemImage: "house")
                            .accessibilityIdentifier(AccessibilityID.Tab.home)
                    }
                BrowseTab().tag(Tab.browse)
                    .tabItem {
                        Label("browse", systemImage: "books.vertical.fill")
                            .accessibilityIdentifier(AccessibilityID.Tab.browse)
                    }
                FilesTab(
                    requestedDestination: $filesDestination,
                    onImport: { showingFileImporter = true },
                    onImportURL: { showingURLImporter = true }, onWiFiImported: openImports
                )
                .tag(Tab.files)
                .tabItem {
                    Label("files", systemImage: "folder.fill")
                        .accessibilityIdentifier(AccessibilityID.Tab.files)
                }
                SettingsTab(requestedDestination: $settingsDestination).tag(Tab.settings)
                    .tabItem {
                        Label("settings", systemImage: "gearshape")
                            .accessibilityIdentifier(AccessibilityID.Tab.settings)
                    }
            }
            .toolbar(tabBarHideRequests.isEmpty ? .automatic : .hidden, for: .tabBar)
        }
        .environment(\.openFilesDestination, openFilesDestination)
        .environment(\.openMankaiLinks, handleMankaiURLs)
        .environment(\.setTabBarHidden, setTabBarHidden)
        .overlay(alignment: .bottom) { NotificationContainerView() }
        .environment(\.openSettingsDestination, openSettingsDestination)
        .environment(\.presentSelectCollection) { selectCollectionRequest = $0 }
        .webLoginSheet($webLogin)
        .fileImporter(
            isPresented: $showingFileImporter, allowedContentTypes: supportedContentTypes,
            allowsMultipleSelection: true
        ) { result in
            switch result { case .success(let urls): importFiles(urls) case .failure(let error):
                showImportError(error)
            }
        }
        .sheet(isPresented: $showingURLImporter) { ImportURLModal(onImported: openImports) }
        .sheet(item: $selectCollectionRequest) { request in
            SelectCollectionModal(mangaId: request.mangaId, pluginId: request.pluginId)
        }
        .sheet(item: $sourceImportRequest) { request in AddSourcesModal(sources: request.sources) }
        .alert(
            syncSetupTitle,
            isPresented: Binding(
                get: { syncSetupRequest != nil }, set: { if !$0 { syncSetupRequest = nil } }),
            presenting: syncSetupRequest
        ) { request in
            if replacesExistingSettings {
                Button("replace", role: .destructive) { applySyncSetup(request) }
            } else {
                Button("saveConfigs") { applySyncSetup(request) }
            }
            Button("cancel", role: .cancel) {}
        } message: { request in
            Text(verbatim: "\(request.engine.name)\n\(request.serverURL.absoluteString)")
        }
        .onOpenURL { url in
            Logger.ui.info("Received \(url.scheme ?? "unknown") URL")

            if url.isFileURL {
                importFiles([url])
                return
            }

            handleMankaiURLs([url])
        }
        .onChange(of: scenePhase, initial: true) { _, newPhase in
            guard newPhase == .active else { return }
            guard checkClipboard else { return }

            let pasteboard = UIPasteboard.general
            let changeCount = pasteboard.changeCount

            guard lastCheckedPasteboardChangeCount != changeCount else { return }
            lastCheckedPasteboardChangeCount = changeCount

            var seenURLs = Set<URL>()
            let urls = pasteboard.items
                .flatMap { item in
                    item.values.compactMap { value -> URL? in
                        if let url = value as? URL { return url }

                        guard let value = value as? String else { return nil }
                        let trimmedValue = value.trimmingCharacters(in: .whitespacesAndNewlines)
                        return URL(string: trimmedValue)
                    }
                }
                .filter { url in
                    guard url.scheme?.lowercased() == "mankai" else { return false }
                    return seenURLs.insert(url).inserted
                }

            guard !urls.isEmpty else { return }
            Logger.ui.info("Found \(urls.count) Mankai URL(s) in the pasteboard")
            handleMankaiURLs(urls)
        }
    }

    private var supportedContentTypes: [UTType] {
        AppDirBrowsablePlugin.shared.supportedExtensions.compactMap { ext in
            if ext == "epub" { return .epub }
            return UTType(filenameExtension: ext)
        }
    }

    private func importFiles(_ urls: [URL]) {
        guard !urls.isEmpty else { return }

        Task { @MainActor in
            do {
                let plugin = AppDirBrowsablePlugin.shared
                for url in urls { try await plugin.importFile(from: url) }
                openImports()
            } catch { showImportError(error) }
        }
    }

    private func openImports() {
        let plugin = AppDirBrowsablePlugin.shared
        openFilesDestination(.folder(shareID: plugin.id, entry: plugin.importsEntity))
    }

    private func setTabBarHidden(_ isHidden: Bool, for requestID: UUID) {
        guard isHidden != tabBarHideRequests.contains(requestID) else { return }

        withAnimation {
            if isHidden {
                tabBarHideRequests.insert(requestID)
            } else {
                tabBarHideRequests.remove(requestID)
            }
        }
    }

    private func openFilesDestination(_ destination: FilesTab.Destination) {
        selectedTab = .files
        filesDestination = destination
    }

    private func openSettingsDestination(_ destination: SettingsTab.Destination) {
        settingsDestination = destination
        selectedTab = .settings
    }

    private func showImportError(_ error: Error) {
        Logger.ui.error("Failed to import files", error: error)
        NotificationService.shared.showError(
            "\(String(localized: "failedToImport")): \(error.localizedDescription)")
    }

    private func openManga(from url: URL) {
        guard let queryItems = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
            queryItems.count == 1, let item = queryItems.first, let mangaId = item.value,
            !item.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            !mangaId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            Logger.ui.warning("Manga link must map one plugin ID to one manga ID")
            NotificationService.shared.showError(String(localized: "failedToLoadMangaDetails"))
            return
        }
        let pluginId = item.name

        guard
            let plugin = PluginService.shared.getPlugin(pluginId)
                ?? BrowseService.shared.getPlugin(pluginId)
        else {
            NotificationService.shared.showError(String(localized: "sourceNotFound"))
            return
        }
        guard plugin.supports(.mangaDetails) else {
            NotificationService.shared.showError(String(localized: "failedToLoadMangaDetails"))
            return
        }

        let manga =
            MangaSnapshotService.shared.cachedSnapshot(mangaId: mangaId, pluginId: pluginId)
            ?? Manga(
                id: mangaId, title: nil, cover: nil, status: nil, latestChapter: nil, updates: nil,
                meta: nil)
        selectedTab = .home
        mangaDetailsRoute = MangaDetailsRoute(plugin: plugin, manga: manga)
    }

    private func handleMankaiURLs(_ urls: [URL]) {
        var sourceURLs: [URL] = []

        for url in urls {
            guard url.scheme?.lowercased() == "mankai", let host = url.host?.lowercased() else {
                continue
            }

            switch host { case "add-plugins": sourceURLs.append(url) case "open-manga":
                openManga(from: url)
                case "setup-sync": confirmSyncSetup(from: url)
                default: Logger.ui.warning("Unsupported host: \(host)")
            }
        }

        handleAddPluginsURLs(sourceURLs)
    }

    private func confirmSyncSetup(from url: URL) {
        guard syncSetupRequest == nil, !isApplyingSyncSetup else { return }
        guard let request = SyncSetupRequest(url: url) else {
            NotificationService.shared.showError(String(localized: "invalidSyncSetupLink"))
            return
        }
        syncSetupRequest = request
    }

    private func applySyncSetup(_ request: SyncSetupRequest) {
        isApplyingSyncSetup = true
        Task {
            defer { isApplyingSyncSetup = false }
            do { try await SyncService.shared.applySetup(request) } catch {
                NotificationService.shared.showError(error.localizedDescription)
            }
            openSettingsDestination(.sync(UUID()))
        }
    }

    private func handleAddPluginsURLs(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        guard let request = SourceImportRequest(urls: urls) else {
            Logger.ui.warning("No source import URLs found")
            NotificationService.shared.showError(String(localized: "invalidSourceImportLink"))
            return
        }
        sourceImportRequest = request
    }
}
