//
//  ScreenshotUITests.swift
//  mankaiUITests
//
//  Created by Travis XU on 28/12/2026.
//

import Foundation
import UIKit
import XCTest

@MainActor final class ScreenshotUITests: XCTestCase {
    private struct Config {
        let serverURL: String
        let outputDirectoryURL: URL
        let sourceID: String
        let mangaID: String
        let mangaTitle: String
        let chapterID: String
        let cbzURL: String
        let orientation: UIDeviceOrientation?
        let hingeAngle: CGFloat?
    }

    private enum ID {
        static let tabHome = "tab.home"
        static let tabBrowse = "tab.browse"
        static let tabFiles = "tab.files"
        static let tabSettings = "tab.settings"

        static let homeDataSourceMenu = "home.dataSourceMenu"
        static let homeManageCollections = "home.dataSource.manageCollections"
        static let homeDownloadsButton = "home.downloadsButton"

        static let collectionsDoneButton = "collections.doneButton"
        static let downloadsCloseButton = "downloads.closeButton"
        static func downloadsSavedManga(_ mangaID: String) -> String {
            "downloads.savedManga.\(mangaID)"
        }

        static func browseSourceHeader(_ pluginID: String) -> String { "browse.source.\(pluginID)" }
        static func mangaItem(pluginID: String, mangaID: String) -> String {
            "manga.item.\(pluginID).\(mangaID)"
        }

        static let mangaDetailsContinueButton = "mangaDetails.continueButton"
        static let mangaDetailsDownloadButton = "mangaDetails.downloadButton"
        static let mangaDetailsExportButton = "mangaDetails.exportButton"
        static let mangaDetailsActionsMenu = "mangaDetails.actionsMenu"
        static func mangaDetailsChapterGroup(_ index: Int) -> String {
            "mangaDetails.chapterGroup.\(index)"
        }

        static let chaptersCloseButton = "chapters.closeButton"
        static func chaptersRow(_ chapterID: String) -> String { "chapters.row.\(chapterID)" }

        static func chapterSelectorGroup(_ index: Int) -> String {
            "chapterSelector.group.\(index)"
        }
        static func chapterSelectorChapter(_ chapterID: String) -> String {
            "chapterSelector.chapter.\(chapterID)"
        }

        static let selectChaptersDownloadButton = "selectChapters.downloadButton"

        static let exportFormatPicker = "export.formatPicker"
        static let exportCloseButton = "export.closeButton"
        static let exportButton = "export.exportButton"

        static let readerSettingsMenu = "reader.settingsMenu"
        static let readerPageIndicator = "reader.pageIndicator"

        static let settingsImageProcessing = "settings.imageProcessing"
        static let settingsSources = "settings.sources"
        static let settingsSync = "settings.sync"
        static let settingsHistory = "settings.history"
        static let settingsReadingTime = "settings.readingTime"
        static let settingsIncognitoMode = "settings.incognitoMode"

        static let readingTimeChart = "readingTime.chart"

        static let syncEnginePicker = "sync.enginePicker"
        static let syncServerUrlField = "sync.serverUrlField"
        static let syncSaveConfigsButton = "sync.saveConfigsButton"
        static let syncNowButton = "sync.syncNowButton"

        static let sourcesAddButton = "sources.addButton"
        static func sourcesItem(_ pluginID: String) -> String { "sources.item.\(pluginID)" }
        static let sourceInfoSyncManga = "sourceInfo.syncManga"
        static let addSourceCancelButton = "addSource.cancelButton"

        static let imageProcessingAddButton = "imageProcessing.addButton"
        static let addImageProcessorCancelButton = "addImageProcessor.cancelButton"

        static let filesImportMenu = "files.importMenu"
        static let filesDownloadFromLinkButton = "files.import.downloadFromLink"
        static let filesWifiUploadButton = "files.import.wifiUpload"
        static let filesAddShareButton = "files.addShareButton"
        static let addShareCancelButton = "addShare.cancelButton"

        static let wifiUploadStatus = "wifiUpload.status"
        static let wifiUploadCloseButton = "wifiUpload.closeButton"

        static let importUrlField = "importUrl.urlField"
        static let importUrlDownloadButton = "importUrl.downloadButton"
    }

    private enum Theme: String {
        case light
        case dark

        var deviceAppearance: XCUIDevice.Appearance {
            switch self { case .light: return .light case .dark: return .dark
            }
        }
    }

    private var app: XCUIApplication!
    private var config: Config!

    override func setUpWithError() throws {
        continueAfterFailure = false

        let env = ProcessInfo.processInfo.environment
        let serverURL = try requireEnv(env, keys: ["MANKAI_SERVER_URL", "SERVER_URL"])
        let outputPath = try requireEnv(
            env, keys: ["MANKAI_SCREENSHOT_OUTPUT_DIR", "SCREENSHOT_OUTPUT_DIR", "OUTPUT_PATH"])
        let sourceID = try requireEnv(env, keys: ["MANKAI_SOURCE_ID", "SOURCE_ID"])
        let mangaID = try requireEnv(env, keys: ["MANKAI_MANGA_ID", "MANGA_ID"])
        let mangaTitle = try requireEnv(env, keys: ["MANKAI_MANGA_TITLE", "MANGA_TITLE"])
        let chapterID = try requireEnv(env, keys: ["MANKAI_CHAPTER_ID", "CHAPTER_ID"])
        let cbzURL = try resolveCBZURL(env: env, serverURL: serverURL)
        let orientation = parseOrientation(env["MANKAI_ORIENTATION"] ?? env["ORIENTATION"])
        let hingeAngle = parseHingeAngle(env["MANKAI_HINGE_ANGLE"] ?? env["HINGE_ANGLE"])

        let outputDirectoryURL = URL(fileURLWithPath: outputPath, isDirectory: true)
        try FileManager.default.createDirectory(
            at: outputDirectoryURL.appendingPathComponent("light", isDirectory: true),
            withIntermediateDirectories: true)
        try FileManager.default.createDirectory(
            at: outputDirectoryURL.appendingPathComponent("dark", isDirectory: true),
            withIntermediateDirectories: true)

        config = Config(
            serverURL: serverURL, outputDirectoryURL: outputDirectoryURL, sourceID: sourceID,
            mangaID: mangaID, mangaTitle: mangaTitle, chapterID: chapterID, cbzURL: cbzURL,
            orientation: orientation, hingeAngle: hingeAngle)

        app = XCUIApplication()
    }

    func testCaptureScreenshots() throws {
        applyConfiguredDeviceState()
        XCUIDevice.shared.appearance = .light
        app.launch()
        applyConfiguredDeviceState()

        // 1. Configure Custom Server sync and capture 13-sync while sync is recent
        try setupSyncAndCapture13Sync()

        // 2. Capture 01-collection and 17-collections from Home
        try capture01CollectionAnd17Collections()

        // 3. Capture 02-catalog and 03-search from Browse -> target source
        try capture02CatalogAnd03Search()

        // 4. Capture 04-book and 05-chapters
        try capture04BookAnd05Chapters()

        // 5. Capture 06-source and 15-add-source from Settings -> Sources
        try capture06SourceAnd15AddSource()

        // 6. Capture 07-processing and 18-add-processor from Settings -> Image Processing
        try capture07ProcessingAnd18AddProcessor()

        // 7. Capture 08-download-selection, download chapter, then 09-offline and 10-export
        try capture08Download09OfflineAnd10Export()

        // 8. Capture 16-add-share, 19-wifi-upload, 20-import-url, and 14-files from Files
        try captureFilesScenes()

        // 9. Capture 21-settings from Settings root
        try capture21Settings()

        // 10. Finish with 11-reader, 12-reader-options, 22-history, and 23-reading-time
        try capture11Reader12Options22HistoryAnd23ReadingTime()
    }

    // MARK: - Scene Groups

    private func setupSyncAndCapture13Sync() throws {
        selectTab(ID.tabSettings, fallbackLabel: "Settings")
        tapElement(app.descendants(matching: .any)[ID.settingsSync], timeout: 10)

        let enginePicker = app.descendants(matching: .any)[ID.syncEnginePicker]
        XCTAssertTrue(
            enginePicker.waitForExistence(timeout: 10), "Sync engine picker should appear")

        let serverField = app.textFields[ID.syncServerUrlField]
        let syncNowButton = app.buttons[ID.syncNowButton]

        if !syncNowButton.exists {
            enginePicker.tap()
            let customServerOption = app.buttons["Custom Server"].firstMatch
            if customServerOption.waitForExistence(timeout: 5) {
                customServerOption.tap()
            } else {
                let staticOption = app.staticTexts["Custom Server"].firstMatch
                XCTAssertTrue(
                    staticOption.waitForExistence(timeout: 5), "Custom Server option should appear")
                staticOption.tap()
            }

            XCTAssertTrue(
                serverField.waitForExistence(timeout: 10), "Server URL field should appear")
            serverField.tap()
            serverField.typeText(config.serverURL)

            let saveButton = app.buttons[ID.syncSaveConfigsButton]
            XCTAssertTrue(saveButton.waitForExistence(timeout: 5))
            saveButton.tap()
            dismissKeyboardIfPresent()
        }

        scrollUntilVisible(syncNowButton)
        XCTAssertTrue(
            waitFor(timeout: 60) {
                if !syncNowButton.exists { self.app.swipeUp() }
                return syncNowButton.exists && syncNowButton.isEnabled
                    && !self.app.staticTexts["Never"].exists
            }, "Sync should become active and complete initial sync")

        scrollUntilVisible(syncNowButton)
        settle(1.5)

        try captureLightAndDarkPair(scene: "13-sync")
        navigateBackToRoot()
    }

    private func capture01CollectionAnd17Collections() throws {
        selectTab(ID.tabHome, fallbackLabel: "Home")

        let targetManga = mangaCard(pluginID: config.sourceID, mangaID: config.mangaID)
        if !targetManga.waitForExistence(timeout: 15) {
            // Relaunch once if Home still shows 0 titles right after initial sync
            app.terminate()
            app.launch()
            selectTab(ID.tabHome, fallbackLabel: "Home")
            XCTAssertTrue(
                targetManga.waitForExistence(timeout: 20),
                "Target manga should appear in Home collection after sync")
        }

        settle(2.5)
        try captureLightAndDarkPair(scene: "01-collection")

        // 17-collections
        tapElement(app.descendants(matching: .any)[ID.homeDataSourceMenu], timeout: 10)
        tapMenuItem(ID.homeManageCollections, fallbackLabel: "Manage")

        let doneButton = app.buttons[ID.collectionsDoneButton]
        XCTAssertTrue(doneButton.waitForExistence(timeout: 10), "Collections modal should appear")
        settle(1.0)
        try captureLightAndDarkPair(scene: "17-collections")

        doneButton.tap()
        settle(0.5)
    }

    private func capture02CatalogAnd03Search() throws {
        selectTab(ID.tabBrowse, fallbackLabel: "Browse")

        let sourceHeader = app.descendants(matching: .any)[ID.browseSourceHeader(config.sourceID)]
        XCTAssertTrue(
            sourceHeader.waitForExistence(timeout: 15), "Target source should appear in Browse")
        sourceHeader.tap()

        let targetManga = mangaCard(pluginID: config.sourceID, mangaID: config.mangaID)
        XCTAssertTrue(
            targetManga.waitForExistence(timeout: 15),
            "Target manga should load in source catalogue")
        settle(2.5)
        try captureLightAndDarkPair(scene: "02-catalog")

        // 03-search
        let searchField = app.searchFields.firstMatch
        if !searchField.waitForExistence(timeout: 3) { app.swipeDown() }
        XCTAssertTrue(searchField.waitForExistence(timeout: 10), "Search field should be visible")
        searchField.tap()
        settle(0.8)
        searchField.typeText(config.mangaTitle)
        settle(0.5)

        let searchKey = app.keyboards.buttons["Search"].firstMatch
        if searchKey.exists && searchKey.isHittable {
            searchKey.tap()
        } else {
            searchField.typeText(XCUIKeyboardKey.return.rawValue)
        }

        dismissKeyboardIfPresent()
        XCTAssertTrue(
            targetManga.waitForExistence(timeout: 15),
            "Target manga should appear in search results")
        settle(2.0)
        try captureLightAndDarkPair(scene: "03-search")
    }

    private func capture04BookAnd05Chapters() throws {
        let targetManga = mangaCard(pluginID: config.sourceID, mangaID: config.mangaID)
        XCTAssertTrue(targetManga.waitForExistence(timeout: 10))
        targetManga.tap()

        let continueButton = app.buttons[ID.mangaDetailsContinueButton]
        XCTAssertTrue(continueButton.waitForExistence(timeout: 15), "Continue button should appear")
        XCTAssertTrue(
            waitFor(timeout: 15) { continueButton.isEnabled }, "Continue button should be enabled")
        settle(2.0)
        try captureLightAndDarkPair(scene: "04-book")

        // 05-chapters
        let chapterRow = app.buttons[ID.chaptersRow(config.chapterID)]
        if !chapterRow.exists || !chapterRow.isHittable {
            let chapterGroup = app.buttons[ID.mangaDetailsChapterGroup(0)]
            scrollUntilVisible(chapterGroup)
            XCTAssertTrue(
                chapterGroup.waitForExistence(timeout: 10), "Primary chapter group should exist")
            chapterGroup.tap()
        }

        XCTAssertTrue(
            chapterRow.waitForExistence(timeout: 10), "Target chapter row should be visible")
        settle(1.0)
        try captureLightAndDarkPair(scene: "05-chapters")

        let closeChapters = app.buttons[ID.chaptersCloseButton]
        if closeChapters.exists {
            closeChapters.tap()
            settle(0.5)
        }
    }

    private func capture06SourceAnd15AddSource() throws {
        selectTab(ID.tabSettings, fallbackLabel: "Settings")
        navigateBackToRoot()

        tapElement(app.descendants(matching: .any)[ID.settingsSources], timeout: 10)
        tapElement(app.descendants(matching: .any)[ID.sourcesItem(config.sourceID)], timeout: 10)

        let syncMangaRow = app.descendants(matching: .any)[ID.sourceInfoSyncManga]
        scrollUntilVisible(syncMangaRow)
        settle(1.0)
        try captureLightAndDarkPair(scene: "06-source")

        // Go back to Sources list for 15-add-source
        navigateBackOnce()
        tapElement(app.buttons[ID.sourcesAddButton], timeout: 10)

        let cancelButton = app.buttons[ID.addSourceCancelButton]
        XCTAssertTrue(cancelButton.waitForExistence(timeout: 10), "Add Source modal should appear")
        settle(1.0)
        try captureLightAndDarkPair(scene: "15-add-source")

        cancelButton.tap()
        settle(0.5)
        navigateBackToRoot()
    }

    private func capture07ProcessingAnd18AddProcessor() throws {
        selectTab(ID.tabSettings, fallbackLabel: "Settings")
        navigateBackToRoot()

        tapElement(app.descendants(matching: .any)[ID.settingsImageProcessing], timeout: 10)
        let addButton = app.buttons[ID.imageProcessingAddButton]
        XCTAssertTrue(
            addButton.waitForExistence(timeout: 10), "Image Processing screen should appear")
        settle(1.5)
        try captureLightAndDarkPair(scene: "07-processing")

        // 18-add-processor
        addButton.tap()
        let cancelButton = app.buttons[ID.addImageProcessorCancelButton]
        XCTAssertTrue(
            cancelButton.waitForExistence(timeout: 10), "Add Image Processor modal should appear")
        settle(2.5)
        try captureLightAndDarkPair(scene: "18-add-processor")

        cancelButton.tap()
        settle(0.5)
        navigateBackToRoot()
    }

    private func capture08Download09OfflineAnd10Export() throws {
        selectTab(ID.tabHome, fallbackLabel: "Home")
        navigateBackToRoot()

        let targetManga = mangaCard(pluginID: config.sourceID, mangaID: config.mangaID)
        XCTAssertTrue(targetManga.waitForExistence(timeout: 10))
        targetManga.tap()

        let continueButton = app.buttons[ID.mangaDetailsContinueButton]
        XCTAssertTrue(continueButton.waitForExistence(timeout: 15), "Manga details should load")
        XCTAssertTrue(
            waitFor(timeout: 15) { continueButton.isEnabled }, "Manga details should finish loading"
        )

        // Open Select Chapters modal
        tapToolbarAction(ID.mangaDetailsDownloadButton, fallbackLabel: "Download")
        let confirmDownload = app.buttons[ID.selectChaptersDownloadButton]
        XCTAssertTrue(
            confirmDownload.waitForExistence(timeout: 10), "Select Chapters modal should appear")

        // Expand primary chapter group and select target chapter
        tapElement(app.descendants(matching: .any)[ID.chapterSelectorGroup(0)], timeout: 10)
        tapElement(app.buttons[ID.chapterSelectorChapter(config.chapterID)], timeout: 10)
        XCTAssertTrue(
            waitFor(timeout: 5) { confirmDownload.isEnabled }, "Download button should be enabled")
        settle(1.0)
        try captureLightAndDarkPair(scene: "08-download-selection")

        // Start download
        confirmDownload.tap()
        settle(1.0)

        // 09-offline: Return to Home -> Downloads panel and wait for completion
        navigateBackToRoot()
        tapElement(app.buttons[ID.homeDownloadsButton], timeout: 10)

        let savedManga = app.buttons[ID.downloadsSavedManga(config.mangaID)]
        XCTAssertTrue(
            waitFor(timeout: 90) { savedManga.exists && !self.app.staticTexts["Tasks"].exists },
            "Target chapter download should complete")
        settle(1.5)
        try captureLightAndDarkPair(scene: "09-offline")

        tapElement(app.buttons[ID.downloadsCloseButton], timeout: 10)
        settle(0.5)

        // 10-export: Open manga details -> Export -> select chapter -> open Export Format menu
        XCTAssertTrue(targetManga.waitForExistence(timeout: 10))
        targetManga.tap()
        XCTAssertTrue(app.buttons[ID.mangaDetailsContinueButton].waitForExistence(timeout: 15))

        tapToolbarAction(ID.mangaDetailsExportButton, fallbackLabel: "Export")
        let exportAction = app.buttons[ID.exportButton]
        XCTAssertTrue(exportAction.waitForExistence(timeout: 10), "Export modal should appear")

        tapElement(app.descendants(matching: .any)[ID.chapterSelectorGroup(0)], timeout: 10)
        tapElement(app.buttons[ID.chapterSelectorChapter(config.chapterID)], timeout: 10)
        XCTAssertTrue(
            waitFor(timeout: 5) { exportAction.isEnabled }, "Export button should be enabled")

        let formatPicker = app.descendants(matching: .any)[ID.exportFormatPicker]
        XCTAssertTrue(formatPicker.waitForExistence(timeout: 10))
        formatPicker.tap()
        settle(0.8)

        try captureLightAndDarkPair(scene: "10-export") {
            if !self.app.buttons["PDF"].exists && !self.app.staticTexts["PDF"].exists {
                formatPicker.tap()
                self.settle(0.8)
            }
        }

        if app.buttons["MMA"].exists {
            app.buttons["MMA"].tap()
            settle(0.4)
        }
        tapElement(app.buttons[ID.exportCloseButton], timeout: 10)
        settle(0.5)
        navigateBackToRoot()
    }

    private func captureFilesScenes() throws {
        selectTab(ID.tabFiles, fallbackLabel: "Files")
        navigateBackToRoot()

        // 16-add-share
        tapElement(app.buttons[ID.filesAddShareButton], timeout: 10)
        let cancelAddShare = app.buttons[ID.addShareCancelButton]
        XCTAssertTrue(cancelAddShare.waitForExistence(timeout: 10), "Add Share modal should appear")
        settle(1.0)
        try captureLightAndDarkPair(scene: "16-add-share")
        cancelAddShare.tap()
        settle(0.5)

        // 19-wifi-upload
        tapElement(app.descendants(matching: .any)[ID.filesImportMenu], timeout: 10)
        tapMenuItem(ID.filesWifiUploadButton, fallbackLabel: "Wi-Fi Upload")
        let wifiStatus = app.descendants(matching: .any)[ID.wifiUploadStatus]
        XCTAssertTrue(wifiStatus.waitForExistence(timeout: 10), "Wi-Fi Upload modal should appear")
        let runningPredicate = NSPredicate(
            format: "label CONTAINS[c] 'Running' OR value CONTAINS[c] 'Running'")
        XCTAssertTrue(
            waitFor(timeout: 15) {
                self.app.descendants(matching: .any).matching(runningPredicate).firstMatch.exists
                    || self.app.staticTexts["Server URL"].exists
            }, "Wi-Fi Upload HTTP server should reach Running state")
        settle(1.0)
        try captureLightAndDarkPair(scene: "19-wifi-upload")
        tapElement(app.buttons[ID.wifiUploadCloseButton], timeout: 10)
        settle(0.5)

        // 20-import-url
        tapElement(app.descendants(matching: .any)[ID.filesImportMenu], timeout: 10)
        tapMenuItem(ID.filesDownloadFromLinkButton, fallbackLabel: "Download from Link")
        let urlField = app.textFields[ID.importUrlField]
        XCTAssertTrue(
            urlField.waitForExistence(timeout: 10), "Download from Link modal should appear")
        dismissKeyboardIfPresent()
        settle(0.8)
        try captureLightAndDarkPair(scene: "20-import-url")

        // 14-files: Import the archive via Download from Link, which opens Imports automatically
        urlField.tap()
        urlField.typeText(config.cbzURL)
        let downloadButton = app.buttons[ID.importUrlDownloadButton]
        XCTAssertTrue(waitFor(timeout: 5) { downloadButton.isEnabled })
        downloadButton.tap()

        XCTAssertTrue(
            waitFor(timeout: 60) { !urlField.exists },
            "Archive import should finish and dismiss modal")
        settle(4.0)
        try captureLightAndDarkPair(scene: "14-files")
        navigateBackToRoot()
    }

    private func capture21Settings() throws {
        selectTab(ID.tabSettings, fallbackLabel: "Settings")
        navigateBackToRoot()

        let incognito = app.descendants(matching: .any)[ID.settingsIncognitoMode]
        scrollUntilVisible(incognito)
        settle(0.8)
        try captureLightAndDarkPair(scene: "21-settings")
    }

    private func capture11Reader12Options22HistoryAnd23ReadingTime() throws {
        selectTab(ID.tabHome, fallbackLabel: "Home")
        navigateBackToRoot()

        let targetManga = mangaCard(pluginID: config.sourceID, mangaID: config.mangaID)
        XCTAssertTrue(targetManga.waitForExistence(timeout: 10))
        targetManga.tap()

        let continueButton = app.buttons[ID.mangaDetailsContinueButton]
        XCTAssertTrue(continueButton.waitForExistence(timeout: 15))
        XCTAssertTrue(waitFor(timeout: 15) { continueButton.isEnabled })
        continueButton.tap()

        let pageIndicator = app.descendants(matching: .any)[ID.readerPageIndicator]
        if !pageIndicator.waitForExistence(timeout: 15) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            XCTAssertTrue(
                pageIndicator.waitForExistence(timeout: 10), "Reader page indicator should appear")
        }
        settle(3.0)
        try captureLightAndDarkPair(scene: "11-reader")

        // 12-reader-options
        let gearMenu = app.descendants(matching: .any)[ID.readerSettingsMenu]
        XCTAssertTrue(gearMenu.waitForExistence(timeout: 10), "Reader gear menu should exist")
        gearMenu.tap()
        settle(0.8)

        try captureLightAndDarkPair(scene: "12-reader-options") {
            if !self.app.buttons["Paged"].exists && !self.app.buttons["Continuous"].exists {
                gearMenu.tap()
                self.settle(0.8)
            }
        }

        // Dismiss gear menu by tapping the already-selected reader mode (no state change)
        let pagedOption = app.buttons["Paged"].firstMatch
        let continuousOption = app.buttons["Continuous"].firstMatch
        if pagedOption.exists && pagedOption.isSelected {
            pagedOption.tap()
            settle(0.6)
        } else if continuousOption.exists && continuousOption.isSelected {
            continuousOption.tap()
            settle(0.6)
        } else if pagedOption.exists || continuousOption.exists {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).tap()
            settle(0.6)
        }

        if findBackButton() == nil {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            settle(0.6)
        }
        navigateBackOnce()
        settle(0.8)

        // 22-history
        selectTab(ID.tabSettings, fallbackLabel: "Settings")
        navigateBackToRoot()
        let historyRow = app.descendants(matching: .any)[ID.settingsHistory]
        scrollUntilVisible(historyRow)
        historyRow.tap()

        let historyEntry = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS[c] %@", config.mangaTitle)).firstMatch
        XCTAssertTrue(
            historyEntry.waitForExistence(timeout: 15),
            "Target manga should appear in Reading History")
        settle(2.0)
        try captureLightAndDarkPair(scene: "22-history")

        // 23-reading-time
        navigateBackToRoot()
        let readingTimeRow = app.descendants(matching: .any)[ID.settingsReadingTime]
        scrollUntilVisible(readingTimeRow)
        readingTimeRow.tap()

        let readingTimeChart = app.descendants(matching: .any)[ID.readingTimeChart].firstMatch
        XCTAssertTrue(
            readingTimeChart.waitForExistence(timeout: 15), "Reading time chart should appear")
        _ = waitFor(timeout: 10) { !self.app.activityIndicators.firstMatch.exists }
        settle(2.0)
        try captureLightAndDarkPair(scene: "23-reading-time")
    }

    // MARK: - Capture Helpers

    private func captureLightAndDarkPair(
        scene: String, ensureVisibleAfterThemeChange: (() -> Void)? = nil
    ) throws {
        try capture(scene: scene, theme: .light, ensureVisible: ensureVisibleAfterThemeChange)
        try capture(scene: scene, theme: .dark, ensureVisible: ensureVisibleAfterThemeChange)
        XCUIDevice.shared.appearance = .light
        settle(0.6)
    }

    private func capture(scene: String, theme: Theme, ensureVisible: (() -> Void)? = nil) throws {
        if XCUIDevice.shared.appearance != theme.deviceAppearance {
            XCUIDevice.shared.appearance = theme.deviceAppearance
            settle(1.2)
            ensureVisible?()
        }

        let screenshot = XCUIScreen.main.screenshot()
        let destination = config.outputDirectoryURL
            .appendingPathComponent(theme.rawValue, isDirectory: true)
            .appendingPathComponent("\(scene).png")

        try screenshot.pngRepresentation.write(to: destination, options: .atomic)

        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = "\(theme.rawValue)/\(scene)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    // MARK: - UI Helpers

    private func mangaCard(pluginID: String, mangaID: String) -> XCUIElement {
        app.descendants(matching: .any)[ID.mangaItem(pluginID: pluginID, mangaID: mangaID)]
            .firstMatch
    }

    private func selectTab(_ identifier: String, fallbackLabel: String) {
        let byID = app.tabBars.buttons[identifier].firstMatch
        if byID.waitForExistence(timeout: 3) {
            byID.tap()
            settle(0.5)
            return
        }

        let byLabel = app.tabBars.buttons[fallbackLabel].firstMatch
        if byLabel.waitForExistence(timeout: 3) {
            byLabel.tap()
            settle(0.5)
            return
        }

        // iPadOS / Duo floating tab bar or sidebar
        let anyButton = app.buttons[identifier].firstMatch
        if anyButton.waitForExistence(timeout: 3) {
            anyButton.tap()
            settle(0.5)
            return
        }

        let fallbackButton = app.buttons[fallbackLabel].firstMatch
        XCTAssertTrue(
            fallbackButton.waitForExistence(timeout: 5), "Tab \(fallbackLabel) should exist")
        fallbackButton.tap()
        settle(0.5)
    }

    private func tapToolbarAction(_ identifier: String, fallbackLabel: String) {
        let direct = app.buttons[identifier].firstMatch
        if direct.waitForExistence(timeout: 2), direct.isHittable {
            direct.tap()
            return
        }

        let directByLabel = app.buttons[fallbackLabel].firstMatch
        if directByLabel.waitForExistence(timeout: 2), directByLabel.isHittable {
            directByLabel.tap()
            return
        }

        let actionsMenuByID = app.descendants(matching: .any)[ID.mangaDetailsActionsMenu].firstMatch
        if actionsMenuByID.waitForExistence(timeout: 2) {
            actionsMenuByID.tap()
            tapMenuItem(identifier, fallbackLabel: fallbackLabel)
            return
        }

        let actionsMenuByLabel = app.buttons["Actions"].firstMatch
        if actionsMenuByLabel.waitForExistence(timeout: 5) {
            actionsMenuByLabel.tap()
            tapMenuItem(identifier, fallbackLabel: fallbackLabel)
            return
        }

        tapElement(direct, timeout: 10)
    }

    private func tapMenuItem(
        _ identifier: String, fallbackLabel: String, timeout: TimeInterval = 10
    ) {
        let byID = app.buttons[identifier].firstMatch
        if byID.waitForExistence(timeout: 2) {
            byID.tap()
            return
        }

        let byLabel = app.buttons[fallbackLabel].firstMatch
        if byLabel.waitForExistence(timeout: timeout) {
            byLabel.tap()
            return
        }

        let byStaticText = app.staticTexts[fallbackLabel].firstMatch
        XCTAssertTrue(
            byStaticText.waitForExistence(timeout: 3),
            "Expected menu item '\(fallbackLabel)' (\(identifier)) to exist")
        byStaticText.tap()
    }

    private func tapElement(_ element: XCUIElement, timeout: TimeInterval = 10) {
        let target = element.firstMatch
        XCTAssertTrue(
            target.waitForExistence(timeout: timeout), "Expected element \(element) to exist")
        target.tap()
    }

    private func scrollUntilVisible(_ element: XCUIElement, maxSwipes: Int = 6) {
        let target = element.firstMatch
        for _ in 0..<maxSwipes {
            if target.exists && target.isHittable { return }
            app.swipeUp()
            settle(0.4)
        }
    }

    private func findBackButton() -> XCUIElement? {
        let byIdentifier = app.buttons["BackButton"].firstMatch
        if byIdentifier.exists && byIdentifier.isHittable { return byIdentifier }

        let byBackLabel = app.buttons["Back"].firstMatch
        if byBackLabel.exists && byBackLabel.isHittable { return byBackLabel }

        return nil
    }

    private func navigateBackOnce() {
        if let backButton = findBackButton() {
            backButton.tap()
            settle(0.5)
        }
    }

    private func navigateBackToRoot(maxSteps: Int = 5) {
        for _ in 0..<maxSteps {
            guard let backButton = findBackButton() else { return }
            backButton.tap()
            settle(0.4)
        }
    }

    private func dismissKeyboardIfPresent() {
        if app.keyboards.count > 0 {
            let doneButton = app.keyboards.buttons["Done"]
            if doneButton.exists {
                doneButton.tap()
            } else {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)).tap()
            }
            settle(0.4)
        }
    }

    private func waitFor(
        timeout: TimeInterval, pollInterval: TimeInterval = 0.5, condition: () -> Bool
    ) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(pollInterval))
        }
        return condition()
    }

    private func settle(_ seconds: TimeInterval) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    private func applyConfiguredDeviceState() {
        if let hingeAngle = config.hingeAngle, let hinge = XCUIDevice.shared.hinge {
            if abs(hinge.angle - hingeAngle) > 0.01 {
                hinge.angle = hingeAngle
                settle(1.0)
            }
        }

        if let orientation = config.orientation, XCUIDevice.shared.orientation != orientation {
            XCUIDevice.shared.orientation = orientation
            settle(0.8)
        }
    }

    private func parseHingeAngle(_ rawValue: String?) -> CGFloat? {
        guard let value = rawValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
            !value.isEmpty
        else { return nil }

        switch value { case "open", "unfolded": return .pi case "closed", "folded": return 0
            default:
                guard let degrees = Double(value) else { return nil }
                return CGFloat(degrees) * .pi / 180.0
        }
    }

    private func parseOrientation(_ rawValue: String?) -> UIDeviceOrientation? {
        guard let value = rawValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
            !value.isEmpty
        else { return nil }

        switch value { case "portrait": return .portrait
            case "landscapeleft", "landscape-left", "landscape_left": return .landscapeLeft
            case "landscaperight", "landscape-right", "landscape_right": return .landscapeRight
            case "portraitupsidedown", "portrait-upside-down", "portrait_upside_down":
                return .portraitUpsideDown
            default: return nil
        }
    }

    // MARK: - Environment Helpers

    private func requireEnv(_ env: [String: String], keys: [String]) throws -> String {
        for key in keys {
            if let value = env[key]?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty
            {
                return value
            }
        }
        throw XCTSkip("Set \(keys.joined(separator: " or ")) in the test environment.")
    }

    private func resolveCBZURL(env: [String: String], serverURL: String) throws -> String {
        if let directURL = (env["MANKAI_CBZ_URL"] ?? env["CBZ_URL"])?
            .trimmingCharacters(in: .whitespacesAndNewlines), !directURL.isEmpty
        {
            return directURL
        }

        let relativePath = try requireEnv(env, keys: ["MANKAI_CBZ_PATH", "CBZ_PATH"])
        guard var components = URLComponents(string: serverURL) else {
            throw NSError(
                domain: "ScreenshotUITests", code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Invalid server URL: \(serverURL)"])
        }
        components.path = relativePath.hasPrefix("/") ? relativePath : "/\(relativePath)"
        components.query = nil
        components.fragment = nil
        guard let urlString = components.string else {
            throw NSError(
                domain: "ScreenshotUITests", code: 2,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "Failed to resolve CBZ URL from \(serverURL) and \(relativePath)"
                ])
        }
        return urlString
    }
}
