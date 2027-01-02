//
//  AccessibilityID.swift
//  mankai
//
//  Created by Travis XU on 28/12/2026.
//

import Foundation

enum AccessibilityID {
    enum Tab {
        static let home = "tab.home"
        static let browse = "tab.browse"
        static let files = "tab.files"
        static let settings = "tab.settings"
    }

    enum Home {
        static let dataSourceMenu = "home.dataSourceMenu"
        static let manageCollections = "home.dataSource.manageCollections"
        static let downloadsButton = "home.downloadsButton"
    }

    enum Collections { static let doneButton = "collections.doneButton" }

    enum Downloads {
        static let closeButton = "downloads.closeButton"
        static func savedManga(_ mangaId: String) -> String { "downloads.savedManga.\(mangaId)" }
    }

    enum Browse {
        static func sourceHeader(_ pluginId: String) -> String { "browse.source.\(pluginId)" }
    }

    enum Manga {
        static func item(pluginId: String, mangaId: String) -> String {
            "manga.item.\(pluginId).\(mangaId)"
        }
    }

    enum MangaDetails {
        static let continueButton = "mangaDetails.continueButton"
        static let downloadButton = "mangaDetails.downloadButton"
        static let exportButton = "mangaDetails.exportButton"
        static let actionsMenu = "mangaDetails.actionsMenu"
        static func chapterGroup(_ index: Int) -> String { "mangaDetails.chapterGroup.\(index)" }
    }

    enum Chapters {
        static let closeButton = "chapters.closeButton"
        static func row(_ chapterId: String) -> String { "chapters.row.\(chapterId)" }
    }

    enum ChapterSelector {
        static func group(_ index: Int) -> String { "chapterSelector.group.\(index)" }
        static func chapter(_ chapterId: String) -> String {
            "chapterSelector.chapter.\(chapterId)"
        }
    }

    enum SelectChapters { static let downloadButton = "selectChapters.downloadButton" }

    enum Export {
        static let formatPicker = "export.formatPicker"
        static let closeButton = "export.closeButton"
        static let exportButton = "export.exportButton"
    }

    enum Reader {
        static let settingsMenu = "reader.settingsMenu"
        static let pageIndicator = "reader.pageIndicator"
    }

    enum Settings {
        static let imageProcessing = "settings.imageProcessing"
        static let sources = "settings.sources"
        static let sync = "settings.sync"
        static let history = "settings.history"
        static let readingTime = "settings.readingTime"
        static let incognitoMode = "settings.incognitoMode"
    }

    enum ReadingTime { static let chart = "readingTime.chart" }

    enum Sync {
        static let enginePicker = "sync.enginePicker"
        static let serverUrlField = "sync.serverUrlField"
        static let saveConfigsButton = "sync.saveConfigsButton"
        static let syncNowButton = "sync.syncNowButton"
    }

    enum Sources {
        static let addButton = "sources.addButton"
        static func item(_ pluginId: String) -> String { "sources.item.\(pluginId)" }
    }

    enum SourceInfo { static let syncManga = "sourceInfo.syncManga" }

    enum AddSource { static let cancelButton = "addSource.cancelButton" }

    enum ImageProcessing { static let addButton = "imageProcessing.addButton" }

    enum AddImageProcessor { static let cancelButton = "addImageProcessor.cancelButton" }

    enum Files {
        static let importMenu = "files.importMenu"
        static let downloadFromLinkButton = "files.import.downloadFromLink"
        static let wifiUploadButton = "files.import.wifiUpload"
        static let addShareButton = "files.addShareButton"
    }

    enum AddShare { static let cancelButton = "addShare.cancelButton" }

    enum WiFiUpload {
        static let status = "wifiUpload.status"
        static let closeButton = "wifiUpload.closeButton"
    }

    enum ImportURL {
        static let urlField = "importUrl.urlField"
        static let downloadButton = "importUrl.downloadButton"
    }
}
