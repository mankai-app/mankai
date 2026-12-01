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
}

struct MainScreen: View {
    private enum Tab: Hashable { case home, library, files, settings }

    @State private var selectedTab: Tab = .home
    @State private var mangaDetailsRoute: MangaDetailsRoute?
    @State private var tabBarHideRequests: Set<UUID> = []
    @State private var showingFileImporter = false
    @State private var filesDestination: FilesTab.Destination?
    @State private var sourceImportRequest: SourceImportRequest?
    @State private var lastCheckedPasteboardChangeCount: Int?

    @AppStorage(SettingsKey.checkClipboard.rawValue) private var checkClipboard: Bool =
        SettingsDefaults.checkClipboard

    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TabView(selection: $selectedTab) {
            Group {
                HomeTab(mangaDetailsRoute: $mangaDetailsRoute).tag(Tab.home)
                    .tabItem { Label("home", systemImage: "house") }
                LibraryTab().tag(Tab.library)
                    .tabItem { Label("library", systemImage: "books.vertical.fill") }
                FilesTab(requestedDestination: $filesDestination) { showingFileImporter = true }
                    .tag(Tab.files).tabItem { Label("files", systemImage: "folder.fill") }
                SettingsTab().tag(Tab.settings)
                    .tabItem { Label("settings", systemImage: "gearshape") }
            }
            .toolbar(tabBarHideRequests.isEmpty ? .automatic : .hidden, for: .tabBar)
        }
        .environment(\.openFilesDestination, openFilesDestination)
        .environment(\.setTabBarHidden, setTabBarHidden)
        .overlay(alignment: .bottom) { NotificationContainerView() }
        .fileImporter(
            isPresented: $showingFileImporter, allowedContentTypes: supportedContentTypes,
            allowsMultipleSelection: true
        ) { result in
            switch result { case .success(let urls): importFiles(urls) case .failure(let error):
                showImportError(error)
            }
        }
        .sheet(item: $sourceImportRequest) { request in AddSourcesModal(sources: request.sources) }
        .onOpenURL { url in
            Logger.ui.info("Received URL: \(url)")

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
                openFilesDestination(.folder(shareID: plugin.id, entry: plugin.importsEntity))
            } catch { showImportError(error) }
        }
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

    private func showImportError(_ error: Error) {
        Logger.ui.error("Failed to import files", error: error)
        NotificationService.shared.showError(
            "\(String(localized: "failedToImport")): \(error.localizedDescription)")
    }

    private func openManga(from url: URL) {
        let queryItems = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []

        func identifier(named name: String) -> String? {
            let matches = queryItems.filter { $0.name == name }
            guard matches.count == 1, let value = matches.first?.value,
                !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else { return nil }
            return value
        }

        guard let pluginId = identifier(named: "pluginId"),
            let mangaId = identifier(named: "mangaId")
        else {
            Logger.ui.warning("Manga link must contain one pluginId and one mangaId")
            NotificationService.shared.showError(String(localized: "failedToLoadMangaDetails"))
            return
        }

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
            MangaSnapshotService.shared.get(mangaId: mangaId, pluginId: pluginId)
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
                default: Logger.ui.warning("Unsupported host: \(host)")
            }
        }

        handleAddPluginsURLs(sourceURLs)
    }

    private func handleAddPluginsURLs(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        guard let request = SourceImportRequest(urls: urls) else {
            Logger.ui.warning("No source import URLs found")
            return
        }
        sourceImportRequest = request
    }
}
