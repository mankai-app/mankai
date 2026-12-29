//
//  SettingsDefaults.swift
//  mankai
//
//  Created by Travis XU on 29/1/2026.
//

import Foundation
import UIKit

enum SettingsDefaults {
    static let hideBuiltInPlugins: Bool = false
    static let showDebugScreen: Bool = false
    static let checkClipboard: Bool = false
    static let incognitoMode: Bool = false
    static let filesViewMode: FilesViewMode = .list
    static let filesSortOption: FilesSortOption = .filename
    static let filesSortAscending: Bool = true
    static let accentColor: AppAccentColor = .sakura
    static let imageProcessorPreviewImage: ImageProcessorPreviewImage = .greatWave

    // Cache Settings
    static let inMemoryCacheItemCount: Int = 100
    static let diskCacheSizeLimit: DiskCacheLimit = .oneGB

    // Shared Reader Settings
    static let fullscreenDisplay: Bool = true
    static let matchImageBackground: Bool = true
    static let imageLayout: ImageLayout = .auto
    static let respectMangaReadingDirection: Bool = true
    static let smartGrouping: Bool = false
    static let smartGroupingSensitivity: Double = 0.5
    static let showCoverOnExternalDisplay: Bool = true

    /// Default Reader
    @MainActor static var readerType: ReaderType {
        UIDevice.isIPad || UIDevice.isDuo || UIDevice.isMac ? .paged : .continuous
    }

    // Continuous Reader Defaults
    static let CR_readingDirection: ReadingDirection = .rightToLeft
    static let CR_tapNavigation: Bool = true
    static let CR_tapNavigationAcrossChapters: Bool = false
    static let CR_snapToPage: Bool = false
    static let CR_softSnap: Bool = false

    // Paged Reader Defaults
    static let PR_navigationOrientation: NavigationOrientation = .horizontal
    static let PR_pageTransition: PageTransition = .pageCurl
    static let PR_readingDirection: ReadingDirection = .rightToLeft
    static let PR_tapNavigation: Bool = true
    static let PR_tapNavigationAcrossChapters: Bool = false
    static let PR_tapNavigationBehavior: TapBehavior = .followReadingDirection
}
