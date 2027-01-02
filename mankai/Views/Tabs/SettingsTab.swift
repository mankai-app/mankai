//
//  SettingsTab.swift
//  mankai
//
//  Created by Travis XU on 21/6/2025.
//

import SwiftUI

struct SettingsTab: View {
    enum Destination: Hashable {
        case sync(UUID? = nil)
        case sources
        case source(String)
        case sourceVerification
    }

    @Binding var requestedDestination: Destination?
    @Environment(\.openMankaiLinks) private var openMankaiLinks
    @AppStorage(SettingsKey.showDebugScreen.rawValue) private var showDebugScreen: Bool =
        SettingsDefaults.showDebugScreen
    @AppStorage(SettingsKey.incognitoMode.rawValue) private var incognitoMode: Bool =
        SettingsDefaults.incognitoMode

    @State private var path: [Destination] = []
    @State private var showQRCodeScanner = false
    @State private var scannedLinks: [URL] = []

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    NavigationLink(destination: GeneralSettingsScreen()) {
                        Label("general", systemImage: "gear")
                            .labelStyle(ColorfulIconLabelStyle(color: .gray))
                    }

                    NavigationLink(destination: AppearanceSettingsScreen()) {
                        Label("appearance", systemImage: "paintpalette.fill")
                            .labelStyle(ColorfulIconLabelStyle(color: .pink))
                    }

                    NavigationLink(destination: ReaderSettingsScreen()) {
                        Label("reader", systemImage: "book.pages.fill")
                            .labelStyle(ColorfulIconLabelStyle(color: .orange))
                    }

                    NavigationLink(destination: ImageProcessorSettingsScreen()) {
                        Label(
                            "imageProcessing",
                            systemImage: ImageProcessorSettingsScreen.systemImageName
                        )
                        .labelStyle(ColorfulIconLabelStyle(color: .purple))
                    }
                    .accessibilityIdentifier(AccessibilityID.Settings.imageProcessing)
                }

                Section("libraryAndData") {
                    NavigationLink(value: Destination.sources) {
                        Label("sources", systemImage: "square.stack.3d.up.fill")
                            .labelStyle(ColorfulIconLabelStyle(color: .red))
                    }
                    .accessibilityIdentifier(AccessibilityID.Settings.sources)

                    NavigationLink(destination: ShareSettingsScreen()) {
                        Label("shares", systemImage: "folder.fill")
                            .labelStyle(ColorfulIconLabelStyle(color: .blue))
                    }

                    NavigationLink(value: Destination.sync()) {
                        Label("sync", systemImage: "arrow.triangle.2.circlepath")
                            .labelStyle(ColorfulIconLabelStyle(color: .blue))
                    }
                    .accessibilityIdentifier(AccessibilityID.Settings.sync)
                }

                Section {
                    NavigationLink(destination: HistoryScreen()) {
                        Label("history", systemImage: "clock.arrow.circlepath")
                            .labelStyle(ColorfulIconLabelStyle(color: .indigo))
                    }
                    .accessibilityIdentifier(AccessibilityID.Settings.history)

                    NavigationLink(destination: ReadingTimeScreen()) {
                        Label("readingTime", systemImage: "hourglass")
                            .labelStyle(ColorfulIconLabelStyle(color: .orange))
                    }
                    .accessibilityIdentifier(AccessibilityID.Settings.readingTime)

                    Toggle(isOn: $incognitoMode) {
                        Label("incognitoMode", systemImage: "eye.slash.fill")
                            .labelStyle(ColorfulIconLabelStyle(color: .gray))
                    }
                    .accessibilityIdentifier(AccessibilityID.Settings.incognitoMode)
                } header: {
                    Text("activity")
                } footer: {
                    Text("incognitoModeDescription")
                }

                if showDebugScreen {
                    Section("developer") {
                        NavigationLink(destination: DebugScreen()) {
                            Label("debug", systemImage: "curlybraces")
                                .labelStyle(ColorfulIconLabelStyle(color: .yellow))
                        }
                    }
                }
            }
            .navigationTitle("settings")
            .navigationDestination(for: Destination.self) { destination in
                switch destination { case .sync(let requestID): SyncSettingsScreen().id(requestID)
                    case .sources: SourceSettingsScreen()
                    case .sourceVerification: SourceVerificationScreen()
                    case .source(let id):
                        if let plugin = PluginService.shared.getPlugin(id) {
                            SourceInfoScreen(plugin: plugin)
                        }
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showQRCodeScanner = true
                    } label: {
                        Label("scanQRCode", systemImage: "qrcode.viewfinder").labelStyle(.iconOnly)
                    }
                }
            }
        }
        .onChange(of: requestedDestination, initial: true) { _, destination in
            guard let destination else { return }
            switch destination { case .source, .sourceVerification: path = [.sources, destination]
                case .sources, .sync: path = [destination]
            }
            requestedDestination = nil
        }
        .sheet(isPresented: $showQRCodeScanner, onDismiss: openScannedLinks) {
            NavigationStack {
                QRCodeScannerModal { urls in
                    scannedLinks = urls
                    showQRCodeScanner = false
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("close") { showQRCodeScanner = false }
                    }
                }
            }
        }
    }

    private func openScannedLinks() {
        guard !scannedLinks.isEmpty else { return }
        let urls = scannedLinks
        scannedLinks = []
        openMankaiLinks(urls)
    }
}
