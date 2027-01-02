//
//  ReaderScreen.swift
//  mankai
//
//  Created by Travis XU on 7/2/2026.
//

import SwiftUI
import UIKit

private struct ReaderChapterLoadKey: Hashable {
    let chapterID: String?
    let retryGeneration: Int
    let slideReadingDirection: ReadingDirection
}

private struct ReaderAdjacencyKey: Hashable {
    let chapterLoadKey: ReaderChapterLoadKey
    let imagesSettled: Bool
    let readingDirection: ReadingDirection
    let enabled: Bool
}

@MainActor private struct ReaderAdjacencyPair {
    let key: [String]
    let leftImage: AppImage
    let rightImage: AppImage
}

private struct ReaderGroupingKey: Equatable {
    let readerType: ReaderType
    let imageLayout: ImageLayout
    let readingDirection: ReadingDirection
    let smartGrouping: Bool
    let sensitivity: Double
    let viewportWidth: Int
    let viewportHeight: Int
}

@MainActor private enum ReaderGrouping {
    private static let maxAspectRatioFactor: CGFloat = 1.2

    static func prefersTwoPageGroups(
        readingDirection: ReadingDirection, imageLayout: ImageLayout, viewportSize: CGSize
    ) -> Bool {
        if readingDirection == .vertical { return false }

        switch imageLayout { case .auto: return viewportSize.width > viewportSize.height
            case .onePerRow: return false
            case .twoPerRow: return true
        }
    }

    static func makeGroups(
        pageIDs: [String], images: [String: ReaderImageState], prefersTwoPageGroups: Bool,
        smartGrouping: Bool, smartGroupingSensitivity: Double, adjacencyScores: [[String]: Double]
    ) -> [ReaderGroup] {
        func imageSize(for pageID: String) -> CGSize? {
            guard case .success(let image) = images[pageID] else { return nil }
            return image.size
        }

        func canGroup(_ firstPageID: String, _ secondPageID: String) -> Bool {
            let firstSize = imageSize(for: firstPageID)
            let secondSize = imageSize(for: secondPageID)
            if let firstSize, firstSize.width > firstSize.height { return false }
            if let secondSize, secondSize.width > secondSize.height { return false }

            guard smartGrouping, let firstSize, let secondSize else { return true }
            let firstRatio = firstSize.width / firstSize.height
            let secondRatio = secondSize.width / secondSize.height
            return max(firstRatio, secondRatio) <= min(firstRatio, secondRatio)
                * maxAspectRatioFactor
        }

        func startsSpread(at index: Int) -> Bool {
            guard smartGrouping, index + 1 < pageIDs.count else { return false }
            let firstPageID = pageIDs[index]
            let secondPageID = pageIDs[index + 1]
            return canGroup(firstPageID, secondPageID)
                && adjacencyScores[[firstPageID, secondPageID], default: 0]
                    > (1 - smartGroupingSensitivity)
        }

        var groups: [ReaderGroup] = []
        var index = 0

        while index < pageIDs.count {
            let pageID = pageIDs[index]
            if index + 1 < pageIDs.count {
                let nextPageID = pageIDs[index + 1]
                if startsSpread(at: index)
                    || (prefersTwoPageGroups && canGroup(pageID, nextPageID)
                        && !startsSpread(at: index + 1))
                {
                    groups.append(ReaderGroup(pageID, nextPageID))
                    index += 2
                    continue
                }
            }
            groups.append(ReaderGroup(pageID))
            index += 1
        }

        return groups
    }
}

private struct ReaderSourceCapabilityError: Error {}

private struct ReaderSavedPosition: Equatable {
    let chapterID: String
    let page: Int
}

private enum ReaderImageLoadResult: Sendable {
    case success(String, AppImage)
    case failed(String)
}

private struct ReaderSystemBarsModifier: ViewModifier {
    let fullscreenDisplay: Bool
    let isChromeVisible: Bool
    let isDuo: Bool

    @ViewBuilder func body(content: Content) -> some View {
        let hideSystemBars = fullscreenDisplay && !isChromeVisible
        let readerContent =
            content.toolbar(isChromeVisible ? .automatic : .hidden, for: .navigationBar)
            .persistentSystemOverlays(hideSystemBars ? .hidden : .automatic)

        if #available(iOS 27.1, *), isDuo && fullscreenDisplay {
            readerContent.toolbarVisibility(hideSystemBars ? .hidden : .automatic, for: .statusBar)
        } else {
            readerContent.statusBarHidden(hideSystemBars)
        }
    }
}

private struct ReaderCoverSceneAccessoryModifier: ViewModifier {
    @Binding var isEnabled: Bool
    let coverURL: String?
    let plugin: Plugin

    @ViewBuilder func body(content: Content) -> some View {
        #if targetEnvironment(macCatalyst)
            content
        #else
            if #available(iOS 27.0, *) {
                content.sceneAccessory {
                    ExternalNonInteractiveAccessory(isEnabled: $isEnabled) {
                        MangaCoverView(coverUrl: coverURL, plugin: plugin, cornerRadius: 0)
                            .ignoresSafeArea()
                    }
                }
            } else {
                content
            }
        #endif
    }
}

private struct ReaderWindowInsets: UIViewRepresentable {
    let fullscreenDisplay: Bool
    @Binding var windowInsets: UIEdgeInsets

    func makeUIView(context: Context) -> ProbeView { ProbeView() }

    func updateUIView(_ view: ProbeView, context: Context) {
        view.fullscreenDisplay = fullscreenDisplay
        view.onInsetsChange = { insets in if windowInsets != insets { windowInsets = insets } }
        view.scheduleUpdate()
    }

    final class ProbeView: UIView {
        private struct WindowGeometry: Equatable {
            let window: ObjectIdentifier
            let bounds: CGRect
            let orientation: UIInterfaceOrientation?
        }

        var fullscreenDisplay = false
        var onInsetsChange: ((UIEdgeInsets) -> Void)?

        private var lastGeometry: WindowGeometry?
        private var updateScheduled = false

        override func didMoveToWindow() {
            super.didMoveToWindow()
            scheduleUpdate()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            scheduleUpdate()
        }

        override func safeAreaInsetsDidChange() {
            super.safeAreaInsetsDidChange()
            scheduleUpdate()
        }

        func scheduleUpdate() {
            guard !updateScheduled else { return }
            updateScheduled = true
            // Read the window after layout and publish outside SwiftUI's view update.
            Task { @MainActor [weak self] in
                guard let self else { return }
                updateScheduled = false
                updateInsets()
            }
        }

        private func updateInsets() {
            guard let window, !window.bounds.isEmpty, let onInsetsChange else { return }
            let geometry = WindowGeometry(
                window: ObjectIdentifier(window), bounds: window.bounds,
                orientation: window.windowScene?.effectiveGeometry.interfaceOrientation)
            // Fullscreen also toggles system overlays. Keep the same insets until the window changes.
            guard !fullscreenDisplay || geometry != lastGeometry else { return }
            lastGeometry = geometry
            onInsetsChange(window.safeAreaInsets)
        }
    }
}

struct ReaderScreen: View {
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.setTabBarHidden) private var setTabBarHidden

    let plugin: Plugin
    private let sourceManga: DetailedManga
    let manga: DetailedManga
    let downloadManga: DetailedManga?
    let usesDownloadedMetadata: Bool
    let chapterGroupIndex: Int
    let chapter: Chapter
    var initialPage: Int?

    @AppStorage(SettingsKey.readerType.rawValue) private var readerTypeRawValue: Int =
        SettingsDefaults.readerType.rawValue
    @AppStorage(SettingsKey.fullscreenDisplay.rawValue) private var fullscreenDisplay: Bool =
        SettingsDefaults.fullscreenDisplay
    @AppStorage(SettingsKey.matchImageBackground.rawValue) private var matchImageBackground =
        SettingsDefaults.matchImageBackground
    @AppStorage(SettingsKey.isDuo.rawValue) private var isDuo = false
    @AppStorage(SettingsKey.imageLayout.rawValue) private var imageLayoutRawValue: Int =
        SettingsDefaults.imageLayout.rawValue
    @AppStorage(SettingsKey.respectMangaReadingDirection.rawValue) private
        var respectMangaReadingDirection = SettingsDefaults.respectMangaReadingDirection
    @AppStorage(SettingsKey.smartGrouping.rawValue) private var smartGrouping = SettingsDefaults
        .smartGrouping
    @AppStorage(SettingsKey.smartGroupingSensitivity.rawValue) private
        var smartGroupingSensitivity = SettingsDefaults.smartGroupingSensitivity
    @AppStorage(SettingsKey.showCoverOnExternalDisplay.rawValue) private
        var showCoverOnExternalDisplay = SettingsDefaults.showCoverOnExternalDisplay
    @AppStorage(SettingsKey.incognitoMode.rawValue) private var incognitoMode: Bool =
        SettingsDefaults.incognitoMode

    /// Continuous Reader
    @AppStorage(SettingsKey.CR_readingDirection.rawValue) private var continuousDirectionRawValue =
        SettingsDefaults.CR_readingDirection.rawValue
    @AppStorage(SettingsKey.CR_tapNavigation.rawValue) private var continuousTapNavigation =
        SettingsDefaults.CR_tapNavigation
    @AppStorage(SettingsKey.CR_tapNavigationAcrossChapters.rawValue) private
        var continuousTapNavigationAcrossChapters = SettingsDefaults.CR_tapNavigationAcrossChapters
    @AppStorage(SettingsKey.CR_snapToPage.rawValue) private var continuousSnapToPage =
        SettingsDefaults.CR_snapToPage
    @AppStorage(SettingsKey.CR_softSnap.rawValue) private var continuousSoftSnap = SettingsDefaults
        .CR_softSnap

    /// Paged Reader
    @AppStorage(SettingsKey.PR_readingDirection.rawValue) private var pagedDirectionRawValue =
        SettingsDefaults.PR_readingDirection.rawValue
    @AppStorage(SettingsKey.PR_navigationOrientation.rawValue) private
        var pagedOrientationRawValue = SettingsDefaults.PR_navigationOrientation.rawValue
    @AppStorage(SettingsKey.PR_pageTransition.rawValue) private var pagedTransitionRawValue =
        SettingsDefaults.PR_pageTransition.rawValue
    @AppStorage(SettingsKey.PR_tapNavigation.rawValue) private var pagedTapNavigation =
        SettingsDefaults.PR_tapNavigation
    @AppStorage(SettingsKey.PR_tapNavigationAcrossChapters.rawValue) private
        var pagedTapNavigationAcrossChapters = SettingsDefaults.PR_tapNavigationAcrossChapters
    @AppStorage(SettingsKey.PR_tapNavigationBehavior.rawValue) private
        var pagedTapBehaviorRawValue = SettingsDefaults.PR_tapNavigationBehavior.rawValue

    @State private var currentChapterIndex: Int
    @State private var pendingInitialPage: Int?
    @State private var retryGeneration = 0
    @State private var loadPhase = ReaderLoadPhase.idle
    @State private var pageIDs: [String] = []
    @State private var images: [String: ReaderImageState] = [:]
    @State private var imageLoadingFinished = false
    @State private var groups: [ReaderGroup] = []
    @State private var adjacencyScores: [[String]: Double] = [:]
    @State private var checkedPairs: Set<[String]> = []
    @State private var currentPage = 0
    @State private var contentRevision = 0
    @State private var navigationGeneration = 0
    @State private var navigationCommand: ReaderNavigationCommand?
    @State private var viewportSize: CGSize = .zero
    @State private var windowSafeAreaInsets: UIEdgeInsets = .zero
    @State private var isChromeVisible = true
    @State private var tabBarRequestID = UUID()
    @State private var isShowingChapters = false
    @State private var isShowingReaderSettings = false
    @State private var isShowingDisableIncognitoConfirmation = false
    @State private var saveScheduled = false
    @State private var saveRequestGeneration = 0
    @State private var lastSavedPosition: ReaderSavedPosition?
    @State private var isReaderVisible = false
    @State private var readingSessionStart: Date?

    init(
        plugin: Plugin, manga: DetailedManga, downloadManga: DetailedManga?,
        usesDownloadedMetadata: Bool, chapterGroupIndex: Int, chapter: Chapter,
        initialPage: Int? = nil
    ) {
        self.plugin = plugin
        sourceManga = manga
        let localizedManga = MangaLanguageService.shared.localized(manga, plugin: plugin)
        self.manga = localizedManga
        self.downloadManga = downloadManga
        self.usesDownloadedMetadata = usesDownloadedMetadata
        self.chapterGroupIndex = chapterGroupIndex
        self.chapter = chapter
        self.initialPage = initialPage

        let chapters =
            localizedManga.chapters.indices.contains(chapterGroupIndex)
            ? localizedManga.chapters[chapterGroupIndex].chapters : []
        _currentChapterIndex = State(
            initialValue: chapters.firstIndex(where: { $0.id == chapter.id }) ?? -1)
        _pendingInitialPage = State(initialValue: initialPage)
    }

    private var chapters: [Chapter] {
        guard manga.chapters.indices.contains(chapterGroupIndex) else { return [] }
        return manga.chapters[chapterGroupIndex].chapters
    }

    private var currentChapter: Chapter? {
        guard chapters.indices.contains(currentChapterIndex) else { return nil }
        return chapters[currentChapterIndex]
    }

    private var downloadedChapterIds: Set<String> {
        Set(
            downloadManga?.chapters
                .flatMap { group in group.chapters.filter { $0.locked != true }.map(\.id) } ?? [])
    }

    private func canRead(_ chapter: Chapter) -> Bool {
        downloadedChapterIds.contains(chapter.id)
            || (chapter.locked != true && plugin.supportsRemoteReading)
    }

    private var readerType: ReaderType {
        if respectMangaReadingDirection, manga.readingDirection == .vertical { return .continuous }
        return ReaderType(rawValue: readerTypeRawValue) ?? SettingsDefaults.readerType
    }

    private var readingDirection: ReadingDirection {
        if respectMangaReadingDirection, let direction = manga.readingDirection { return direction }

        switch readerType { case .continuous:
            return ReadingDirection(rawValue: continuousDirectionRawValue)
                ?? SettingsDefaults.CR_readingDirection
            case .paged:
                return ReadingDirection(rawValue: pagedDirectionRawValue)
                    ?? SettingsDefaults.PR_readingDirection
        }
    }

    private var imageLayout: ImageLayout {
        ImageLayout(rawValue: imageLayoutRawValue) ?? SettingsDefaults.imageLayout
    }

    private var pagedTapBehavior: TapBehavior {
        TapBehavior(rawValue: pagedTapBehaviorRawValue) ?? SettingsDefaults.PR_tapNavigationBehavior
    }

    private var pagedNavigationOrientation: NavigationOrientation {
        NavigationOrientation(rawValue: pagedOrientationRawValue)
            ?? SettingsDefaults.PR_navigationOrientation
    }

    private var pagedPageTransition: PageTransition {
        PageTransition(rawValue: pagedTransitionRawValue) ?? SettingsDefaults.PR_pageTransition
    }

    private var readerTypeSelection: Binding<ReaderType> {
        Binding(
            get: { readerType },
            set: { readerType in
                scheduleCurrentPageNavigationCommand()
                readerTypeRawValue = readerType.rawValue
            })
    }

    private var imageLayoutSelection: Binding<ImageLayout> {
        Binding(
            get: { imageLayout },
            set: { imageLayout in
                scheduleCurrentPageNavigationCommand()
                imageLayoutRawValue = imageLayout.rawValue
            })
    }

    private var readingDirectionSelection: Binding<ReadingDirection> {
        Binding(
            get: { readingDirection },
            set: { direction in
                scheduleCurrentPageNavigationCommand()
                pendingInitialPage = currentPage
                switch readerType { case .continuous:
                    continuousDirectionRawValue = direction.rawValue
                    case .paged: pagedDirectionRawValue = direction.rawValue
                }
            })
    }

    private var smartGroupingSelection: Binding<Bool> {
        Binding(
            get: { smartGrouping },
            set: { isEnabled in
                scheduleCurrentPageNavigationCommand()
                smartGrouping = isEnabled
            })
    }

    private var tapNavigationSelection: Binding<Bool> {
        Binding(
            get: { readerType == .continuous ? continuousTapNavigation : pagedTapNavigation },
            set: { isEnabled in
                switch readerType { case .continuous: continuousTapNavigation = isEnabled
                    case .paged: pagedTapNavigation = isEnabled
                }
            })
    }

    private var tapNavigationAcrossChapters: Bool {
        readerType == .continuous
            ? continuousTapNavigationAcrossChapters : pagedTapNavigationAcrossChapters
    }

    private var navigationOrientationSelection: Binding<NavigationOrientation> {
        Binding(
            get: { pagedNavigationOrientation },
            set: { orientation in
                scheduleCurrentPageNavigationCommand()
                pagedOrientationRawValue = orientation.rawValue
            })
    }

    private var pageTransitionSelection: Binding<PageTransition> {
        Binding(
            get: { pagedPageTransition },
            set: { transition in
                scheduleCurrentPageNavigationCommand()
                pagedTransitionRawValue = transition.rawValue
            })
    }

    private var prefersTwoPageGroups: Bool {
        ReaderGrouping.prefersTwoPageGroups(
            readingDirection: readingDirection, imageLayout: imageLayout, viewportSize: viewportSize
        )
    }

    private var contentSafeAreaInsets: UIEdgeInsets {
        let insets = windowSafeAreaInsets
        guard fullscreenDisplay else { return insets }

        let hasCutoutLayout =
            insets.top > 40 || insets.left > 0 || insets.right > 0 || insets.bottom > 0
        return UIDevice.isIPhone && !isDuo && hasCutoutLayout ? insets : .zero
    }

    private var renderConfiguration: ReaderRenderConfiguration {
        ReaderRenderConfiguration(
            contentSafeAreaInsets: contentSafeAreaInsets, readingDirection: readingDirection,
            prefersTwoPageGroups: prefersTwoPageGroups, matchImageBackground: matchImageBackground,

            tapNavigation: readerType == .continuous ? continuousTapNavigation : pagedTapNavigation,

            tapNavigationBehavior: pagedTapBehavior,
            navigationOrientation: pagedNavigationOrientation, pageTransition: pagedPageTransition,

            snapToPage: continuousSnapToPage, softSnap: continuousSoftSnap)
    }

    private var renderState: ReaderRenderState {
        ReaderRenderState(
            revision: contentRevision, chapterID: currentChapter?.id, pageIDs: pageIDs,
            images: images, groups: groups, currentPage: currentPage,
            navigationCommand: navigationCommand, previousChapter: previousChapterAvailability,
            nextChapter: nextChapterAvailability)
    }

    private var renderActions: ReaderRenderActions {
        ReaderRenderActions(
            pageDidChange: pageDidChange, requestGroupStep: stepGroup,
            requestChapterStep: stepChapter, toggleChrome: toggleChrome,
            viewportDidChange: updateViewportSize)
    }

    private var chapterLoadKey: ReaderChapterLoadKey {
        ReaderChapterLoadKey(
            chapterID: currentChapter?.id, retryGeneration: retryGeneration,
            slideReadingDirection: readingDirection)
    }

    private var adjacencyKey: ReaderAdjacencyKey {
        ReaderAdjacencyKey(
            chapterLoadKey: chapterLoadKey, imagesSettled: imageLoadingFinished,
            readingDirection: readingDirection,
            enabled: smartGrouping && readingDirection != .vertical)
    }

    private var groupingKey: ReaderGroupingKey {
        ReaderGroupingKey(
            readerType: readerType, imageLayout: imageLayout, readingDirection: readingDirection,
            smartGrouping: smartGrouping, sensitivity: smartGroupingSensitivity,
            viewportWidth: Int(viewportSize.width.rounded()),
            viewportHeight: Int(viewportSize.height.rounded()))
    }

    private var isTrackingReadingTime: Bool {
        isReaderVisible && scenePhase == .active && !incognitoMode && loadPhase == .ready
    }

    var body: some View {
        ZStack {
            renderer

            loadOverlay

            if #available(iOS 26.0, *) {
                GlassEffectContainer {
                    if isChromeVisible {
                        readerControls.frame(maxHeight: .infinity, alignment: .bottom)
                    }
                }
                .animation(.default, value: isChromeVisible)
            } else {
                ZStack(alignment: .bottom) {
                    if isChromeVisible {
                        readerControls.transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .animation(.easeInOut(duration: 0.2), value: isChromeVisible)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            ReaderWindowInsets(
                fullscreenDisplay: fullscreenDisplay, windowInsets: $windowSafeAreaInsets
            )
            .allowsHitTesting(false)
        }
        .ignoresSafeArea()
        .overlay(alignment: layoutDirection == .rightToLeft ? .topLeading : .topTrailing) {
            if isChromeVisible && loadPhase == .ready { readerPageIndicator }
        }
        .navigationTitle(currentChapter.map { $0.title ?? $0.id } ?? "")
        .navigationBarTitleDisplayMode(.inline).toolbarBackground(.visible, for: .navigationBar)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { readerSettingsMenu } }
        .modifier(
            ReaderCoverSceneAccessoryModifier(
                isEnabled: $showCoverOnExternalDisplay,
                coverURL: manga.cover ?? downloadManga?.cover, plugin: plugin)
        )
        .modifier(
            ReaderSystemBarsModifier(
                fullscreenDisplay: fullscreenDisplay, isChromeVisible: isChromeVisible, isDuo: isDuo
            )
        )
        .sheet(isPresented: $isShowingChapters) {
            ChaptersModal(
                plugin: plugin, manga: manga, chapterGroupIndex: chapterGroupIndex,
                downloadChapters: downloadedChapterIds,
                canReadRemotely: plugin.supportsRemoteReading, allowEditing: false
            ) { selectedChapter, _, _ in
                selectChapter(selectedChapter)
                isShowingChapters = false
            }
        }
        .sheet(isPresented: $isShowingReaderSettings) {
            NavigationStack {
                ReaderSettingsScreen(showsHeader: false)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("close") { isShowingReaderSettings = false }
                        }
                    }
            }
            .presentationDetents([.large]).presentationDragIndicator(.hidden)
        }
        .task(id: chapterLoadKey) { await loadChapter(for: chapterLoadKey) }
        .task(id: adjacencyKey) { await updateAdjacencyScores(for: adjacencyKey) }
        .task(id: saveRequestGeneration) { await performScheduledSave() }
        .task(id: isTrackingReadingTime) { await trackReadingTime() }
        .onChange(of: fullscreenDisplay) { _, _ in
            if readerType == .continuous { scheduleCurrentPageNavigationCommand() }
        }
        .onChange(of: groupingKey) { oldValue, _ in
            if oldValue.readingDirection != readingDirection {
                checkedPairs.removeAll()
                adjacencyScores.removeAll()
            }
            regroup(keepCurrentPageVisible: true)
        }
        .onChange(of: incognitoMode) { _, isEnabled in
            if isEnabled {
                saveScheduled = false
                saveRequestGeneration += 1
            } else if loadPhase == .ready {
                scheduleSave()
            }
        }
        .onAppear {
            setTabBarHidden(true, tabBarRequestID)
            isReaderVisible = true
        }
        .onDisappear {
            isReaderVisible = false
            setTabBarHidden(false, tabBarRequestID)
            isChromeVisible = true
            finishReading()
        }
    }

    private var readerSettingsMenu: some View {
        Menu {
            Picker(selection: readerTypeSelection) {
                Text(ReaderType.paged.localizedName).tag(ReaderType.paged)
                Text(ReaderType.continuous.localizedName).tag(ReaderType.continuous)
            } label: {
                Label("readerType", systemImage: "book.pages")
            }
            .disabled(respectMangaReadingDirection && manga.readingDirection == .vertical)

            Section("readerSettings") {
                Button {
                    readingDirectionSelection.wrappedValue =
                        readingDirection == .leftToRight ? .rightToLeft : .leftToRight
                } label: {
                    Label {
                        Text("reverseReadingDirection")
                    } icon: {
                        if #available(iOS 18.0, *) {
                            Image(
                                systemName: readingDirection == .rightToLeft
                                    ? "inset.filled.lefthalf.arrow.left.rectangle"
                                    : "inset.filled.righthalf.arrow.right.rectangle")
                        } else {
                            Image(
                                systemName: readingDirection == .rightToLeft
                                    ? "rectangle.lefthalf.inset.filled.arrow.left"
                                    : "rectangle.righthalf.inset.filled.arrow.right")
                        }
                    }
                    Text(readingDirection.localizedName)
                }
                .disabled(respectMangaReadingDirection && manga.readingDirection != nil)

                if readerType == .paged {
                    Button {
                        navigationOrientationSelection.wrappedValue =
                            navigationOrientationSelection.wrappedValue == .horizontal
                            ? .vertical : .horizontal
                    } label: {
                        Label(
                            "switchNavigationOrientation", systemImage: "rectangle.portrait.rotate")
                        Text(navigationOrientationSelection.wrappedValue.localizedName)
                    }

                    Picker(selection: pageTransitionSelection) {
                        Text(PageTransition.scroll.localizedName).tag(PageTransition.scroll)
                        Text(PageTransition.pageCurl.localizedName).tag(PageTransition.pageCurl)
                    } label: {
                        Label("pageTransition", systemImage: "book.pages")
                    }
                    .pickerStyle(.menu)
                }

                Toggle(isOn: tapNavigationSelection) {
                    Label("tapNavigation", systemImage: "hand.tap")
                }
            }

            Section("imageGrouping") {
                Picker(selection: imageLayoutSelection) {
                    Text(ImageLayout.auto.localizedName).tag(ImageLayout.auto)
                    Text(ImageLayout.onePerRow.localizedName).tag(ImageLayout.onePerRow)
                    Text(ImageLayout.twoPerRow.localizedName).tag(ImageLayout.twoPerRow)
                } label: {
                    Label("imageLayout", systemImage: "rectangle.grid.2x2")
                }
                .pickerStyle(.menu)

                Toggle(isOn: smartGroupingSelection) {
                    Label("smartGrouping", systemImage: "sparkles")
                }
            }

            Section {
                Toggle(isOn: $incognitoMode) {
                    Label("incognitoMode", systemImage: "eye.slash.fill")
                }

                Button {
                    isShowingReaderSettings = true
                } label: {
                    Label("more", systemImage: "ellipsis")
                }
            }
        } label: {
            Label("settings", systemImage: "gearshape")
        }
        .menuOrder(.fixed).accessibilityIdentifier(AccessibilityID.Reader.settingsMenu)
    }

    @ViewBuilder private var renderer: some View {
        switch readerType { case .continuous:
            ContinuousReaderScreen(
                state: renderState, configuration: renderConfiguration, actions: renderActions)
            case .paged:
                PagedReaderScreen(
                    state: renderState, configuration: renderConfiguration, actions: renderActions)
        }
    }

    @ViewBuilder private var loadOverlay: some View {
        switch loadPhase { case .idle, .loading: ProgressView().controlSize(.large) case .failed:
            Button {
                retryGeneration += 1
                loadPhase = .loading
            } label: {
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.circle").font(.system(size: 44))
                    Text("failedToLoadChapter")
                    Text("tapToRetry").font(.caption)
                }
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            case .ready: EmptyView()
        }
    }

    private var readerControls: some View {
        let isRightToLeft = layoutDirection == .rightToLeft
        let leadingInset = isRightToLeft ? windowSafeAreaInsets.right : windowSafeAreaInsets.left
        let trailingInset = isRightToLeft ? windowSafeAreaInsets.left : windowSafeAreaInsets.right

        return HStack {
            chapterButton(
                systemImage: "chevron.left.to.line", label: "previousChapter",
                enabled: previousChapterAvailability == .available
            ) { stepChapter(.previous) }

            readerSlider

            chapterButton(
                systemImage: "chevron.right.to.line", label: "nextChapter",
                enabled: nextChapterAvailability == .available
            ) { stepChapter(.next) }
        }
        .disabled(loadPhase != .ready)
        .padding(
            EdgeInsets(
                top: 0, leading: 16 + leadingInset, bottom: max(8, windowSafeAreaInsets.bottom),
                trailing: 16 + trailingInset))
    }

    private var pageCount: Int { max(pageIDs.count, 1) }

    private var displayedPage: Int { min(currentPage + 1, pageCount) }

    private var readerPageIndicator: some View {
        VStack(alignment: layoutDirection == .rightToLeft ? .leading : .trailing, spacing: 8) {
            Text(
                verbatim: String.localizedStringWithFormat(
                    String(localized: "readerPageProgressFormat"), displayedPage, pageCount)
            )
            .monospacedDigit().padding(.horizontal, 12).padding(.vertical, 6)
            .adaptiveGlassBackground(in: Capsule()).allowsHitTesting(false)
            .accessibilityIdentifier(AccessibilityID.Reader.pageIndicator)

            if incognitoMode {
                Button {
                    isShowingDisableIncognitoConfirmation = true
                } label: {
                    Label("incognitoMode", systemImage: "eye.slash.fill").padding(.horizontal, 12)
                        .padding(.vertical, 6).contentShape(Capsule())
                }
                .buttonStyle(.plain).adaptiveGlassBackground(in: Capsule())
                .confirmationDialog(
                    "disableIncognitoMode", isPresented: $isShowingDisableIncognitoConfirmation,
                    titleVisibility: .visible
                ) {
                    Button("disable", role: .destructive) { incognitoMode = false }
                    Button("cancel", role: .cancel) {}
                } message: {
                    Text("disableIncognitoModeMessage")
                }
            }
        }
        .font(.subheadline.weight(.semibold)).padding()
    }

    private var readerSlider: some View {
        let sliderDirection =
            readerType == .paged && pagedNavigationOrientation == .horizontal
            ? readingDirection : .leftToRight

        return BooksSlider(
            value: Binding(
                get: { Double(displayedPage) },
                set: { requestPage(Int($0.rounded()) - 1, animated: false) }),
            bounds: 1...Double(pageCount), readingDirection: sliderDirection, step: 1,
            canScrub: pageIDs.count > 1, previewTitle: currentChapter.map { $0.title ?? $0.id },
            previewImage: { page in
                let index = page - 1
                guard pageIDs.indices.contains(index),
                    case .success(let image) = images[pageIDs[index]]
                else { return nil }
                return image
            }, action: { isShowingChapters = true }
        )
        .frame(minWidth: 200, idealWidth: 240, maxWidth: 420)
    }

    private func chapterButton(
        systemImage: String, label: LocalizedStringKey, enabled: Bool, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(label, systemImage: systemImage).labelStyle(.iconOnly)
                .frame(width: 44, height: 44).contentShape(Circle())
        }
        .buttonStyle(.plain).adaptiveGlassBackground(in: Circle()).disabled(!enabled).zIndex(2)
    }

    private func chapterAvailability(at index: Int) -> ReaderChapterAvailability {
        guard chapters.indices.contains(index) else { return .unavailable }
        return canRead(chapters[index]) ? .available : .locked
    }

    private var previousChapterAvailability: ReaderChapterAvailability {
        chapterAvailability(at: currentChapterIndex - 1)
    }

    private var nextChapterAvailability: ReaderChapterAvailability {
        chapterAvailability(at: currentChapterIndex + 1)
    }

    private var currentGroupIndex: Int? {
        guard pageIDs.indices.contains(currentPage) else { return nil }
        return groups.firstIndex { $0.contains(pageIDs[currentPage]) }
    }

    private func pageDidChange(_ page: Int) {
        guard pageIDs.indices.contains(page) else { return }
        let chapterID = currentChapter?.id
        let pageID = pageIDs[page]

        Task { @MainActor in
            guard currentChapter?.id == chapterID, pageIDs.indices.contains(page),
                pageIDs[page] == pageID, currentPage != page
            else { return }

            currentPage = page
            scheduleSave()
        }
    }

    private func stepGroup(_ step: ReaderStep) {
        guard loadPhase == .ready, let groupIndex = currentGroupIndex else { return }
        let targetIndex = step == .previous ? groupIndex - 1 : groupIndex + 1
        guard groups.indices.contains(targetIndex) else {
            if tapNavigationAcrossChapters { stepChapter(step) }
            return
        }
        guard let page = pageIDs.firstIndex(of: groups[targetIndex].firstPageID) else { return }

        requestPage(page, animated: true)
    }

    private func requestPage(_ page: Int, animated: Bool) {
        guard pageIDs.indices.contains(page) else { return }

        // Paged navigation keeps the requested image as its anchor through regrouping.
        var targetPage = page
        if readerType == .continuous {
            guard let group = groups.first(where: { $0.contains(pageIDs[page]) }),
                let firstPage = pageIDs.firstIndex(of: group.firstPageID)
            else { return }
            targetPage = firstPage
        }

        currentPage = targetPage
        navigationGeneration += 1
        navigationCommand = ReaderNavigationCommand(
            generation: navigationGeneration, targetPageID: pageIDs[targetPage], animated: animated)
        scheduleSave()
    }

    private func scheduleCurrentPageNavigationCommand() {
        guard pageIDs.indices.contains(currentPage) else { return }
        let targetPageID = pageIDs[currentPage]

        Task { @MainActor in
            guard let targetPage = pageIDs.firstIndex(of: targetPageID) else { return }

            currentPage = targetPage
            navigationGeneration += 1
            navigationCommand = ReaderNavigationCommand(
                generation: navigationGeneration, targetPageID: targetPageID, animated: false)
        }
    }

    private func stepChapter(_ step: ReaderStep) {
        let targetIndex = step == .previous ? currentChapterIndex - 1 : currentChapterIndex + 1
        guard chapterAvailability(at: targetIndex) == .available else { return }

        forceSaveCurrentPosition()
        currentChapterIndex = targetIndex
        pendingInitialPage = step == .previous ? -1 : 0
        loadPhase = .loading
    }

    private func selectChapter(_ selectedChapter: Chapter) {
        guard canRead(selectedChapter),
            let index = chapters.firstIndex(where: { $0.id == selectedChapter.id })
        else { return }

        forceSaveCurrentPosition()
        currentChapterIndex = index
        pendingInitialPage = 0
        loadPhase = .loading
    }

    private func toggleChrome() {
        if #available(iOS 26.0, *) {
            withAnimation { isChromeVisible.toggle() }
        } else {
            withAnimation(.easeInOut(duration: 0.2)) { isChromeVisible.toggle() }
        }
    }

    private func updateViewportSize(_ size: CGSize) {
        guard size.width > 0, size.height > 0, viewportSize != size else { return }
        viewportSize = size
    }

    @MainActor private func loadChapter(for key: ReaderChapterLoadKey) async {
        guard let chapter = currentChapter, chapter.id == key.chapterID, canRead(chapter) else {
            loadPhase = .failed
            return
        }

        loadPhase = .loading
        pageIDs = []
        images = [:]
        imageLoadingFinished = false
        groups = []
        adjacencyScores = [:]
        checkedPairs = []
        currentPage = 0
        navigationCommand = nil
        contentRevision += 1

        do {
            let loadedImages = try await chapterImages(for: chapter)
            try Task.checkCancellation()
            guard chapterLoadKey == key, !loadedImages.isEmpty else {
                if chapterLoadKey == key { loadPhase = .failed }
                return
            }

            let loadedPageIDs = loadedImages.map(\.identifier)
            pageIDs = loadedPageIDs
            images = Dictionary(uniqueKeysWithValues: loadedPageIDs.map { ($0, .loading) })
            regroup()
            loadPhase = .ready

            let requestedPage: Int
            if pendingInitialPage == -1 {
                requestedPage = loadedPageIDs.count - 1
            } else if let pendingInitialPage {
                requestedPage = pendingInitialPage
            } else {
                requestedPage = 0
            }
            pendingInitialPage = nil
            requestPage(min(max(requestedPage, 0), loadedPageIDs.count - 1), animated: false)

            await withTaskGroup(of: ReaderImageLoadResult.self) { taskGroup in
                for image in loadedImages { taskGroup.addTask { await loadImage(image) } }

                for await result in taskGroup {
                    guard !Task.isCancelled, chapterLoadKey == key else {
                        taskGroup.cancelAll()
                        return
                    }

                    switch result { case .success(let pageID, let image):
                        images[pageID] = .success(image)
                        case .failed(let pageID): images[pageID] = .failed
                    }
                    regroup(keepCurrentPageVisible: true)
                }
            }

            guard !Task.isCancelled, chapterLoadKey == key else { return }
            imageLoadingFinished = true
        } catch is CancellationError { return } catch {
            guard chapterLoadKey == key else { return }
            Logger.ui.error("Failed to load chapter", error: error)
            loadPhase = .failed
        }
    }

    private func chapterImages(for chapter: Chapter) async throws -> [ChapterImage] {
        if let downloadManga {
            do {
                let downloadedImages = try await DownloadPlugin.shared.getChapter(
                    manga: downloadManga, chapter: chapter)
                if !downloadedImages.isEmpty { return downloadedImages }
            } catch { Logger.ui.warning("Failed to load chapter from download") }
        }

        try Task.checkCancellation()
        guard plugin.supports(.chapter) else { throw ReaderSourceCapabilityError() }
        return try await plugin.getChapter(manga: manga, chapter: chapter)
    }

    private func loadImage(_ image: ChapterImage) async -> ReaderImageLoadResult {
        let pageID = image.identifier
        let isDownloaded = URL(string: image.url)?.scheme == "mankai-download"
        for retry in 0...3 {
            do {
                let data: Data
                try Task.checkCancellation()

                if isDownloaded {
                    data = try await DownloadPlugin.shared.getImage(image)
                } else {
                    guard plugin.supports(.image) else { throw ReaderSourceCapabilityError() }
                    data = try await plugin.getImage(image)
                }

                if let loadedImage = await AppImage.load(data: data) {
                    return .success(pageID, loadedImage)
                }
            } catch is CancellationError { return .failed(pageID) } catch {
                if retry == 3 { Logger.ui.error("Failed to load reader image", error: error) }
            }

            guard retry < 3 else { break }
            do { try await Task.sleep(for: .seconds(1 << retry)) } catch { return .failed(pageID) }
        }

        return .failed(pageID)
    }

    @MainActor private func updateAdjacencyScores(for key: ReaderAdjacencyKey) async {
        guard key.enabled, key.imagesSettled, key.chapterLoadKey == chapterLoadKey else { return }

        let pairs = pageIDs.indices.dropLast()
            .compactMap { index -> ReaderAdjacencyPair? in
                let firstPageID = pageIDs[index]
                let secondPageID = pageIDs[index + 1]
                let pairKey = [firstPageID, secondPageID]
                guard !checkedPairs.contains(pairKey),
                    case .success(let firstImage) = images[firstPageID],
                    case .success(let secondImage) = images[secondPageID]
                else { return nil }

                let isRightToLeft = readingDirection == .rightToLeft
                return ReaderAdjacencyPair(
                    key: pairKey, leftImage: isRightToLeft ? secondImage : firstImage,
                    rightImage: isRightToLeft ? firstImage : secondImage)
            }

        Logger.smartGrouping.notice(
            "Starting adjacency pass with \(pairs.count) pending pairs for \(pageIDs.count) pages")

        defer {
            for pair in pairs {
                pair.leftImage.releaseSlides()
                pair.rightImage.releaseSlides()
            }
        }

        var completedCount = 0

        for pair in pairs {
            do {
                guard let leftSlide = await pair.leftImage.takeSlide(.right),
                    let rightSlide = await pair.rightImage.takeSlide(.left)
                else {
                    Logger.smartGrouping.error(
                        "Missing generated image slide for adjacency pair \(pair.key)")
                    continue
                }

                let score = try await SmartGrouping.shared.predict(
                    leftSlide: leftSlide, rightSlide: rightSlide)

                guard !Task.isCancelled, adjacencyKey == key else {
                    Logger.smartGrouping.notice(
                        "Cancelled adjacency pass after \(completedCount) of \(pairs.count) pending pairs"
                    )
                    return
                }
                checkedPairs.insert(pair.key)
                adjacencyScores[pair.key] = score
                completedCount += 1
                regroup(keepCurrentPageVisible: true)
            } catch is CancellationError {
                Logger.smartGrouping.notice(
                    "Cancelled adjacency pass after \(completedCount) of \(pairs.count) pending pairs"
                )
                return
            } catch { Logger.ui.error("Adjacency check failed", error: error) }
        }

        Logger.smartGrouping.notice(
            "Finished adjacency pass with \(completedCount) predictions, \(checkedPairs.count) pairs checked"
        )
    }

    private func regroup(keepCurrentPageVisible: Bool = false) {
        let currentPageID = pageIDs.indices.contains(currentPage) ? pageIDs[currentPage] : nil
        let updatedGroups = ReaderGrouping.makeGroups(
            pageIDs: pageIDs, images: images, prefersTwoPageGroups: prefersTwoPageGroups,
            smartGrouping: smartGrouping && readingDirection != .vertical,
            smartGroupingSensitivity: smartGroupingSensitivity, adjacencyScores: adjacencyScores)
        let groupsChanged = groups != updatedGroups
        groups = updatedGroups
        contentRevision += 1

        if keepCurrentPageVisible, readerType == .continuous || groupsChanged, let currentPageID {
            navigationGeneration += 1
            navigationCommand = ReaderNavigationCommand(
                generation: navigationGeneration, targetPageID: currentPageID, animated: false)
        }
    }

    private func scheduleSave() {
        guard !incognitoMode, currentChapter != nil, !saveScheduled else { return }
        saveScheduled = true
        saveRequestGeneration += 1
    }

    @MainActor private func performScheduledSave() async {
        guard saveScheduled else { return }
        do { try await Task.sleep(for: .seconds(3)) } catch { return }

        guard saveScheduled else { return }
        saveScheduled = false
        await persistCurrentPosition()
    }

    private func forceSaveCurrentPosition() {
        saveScheduled = false
        saveRequestGeneration += 1
        guard !incognitoMode, let chapter = currentChapter else { return }
        let page = currentPage
        let totalPages = pageIDs.count
        Task { await persist(chapter: chapter, page: page, totalPages: totalPages) }
    }

    @MainActor private func persistCurrentPosition() async {
        guard let chapter = currentChapter else { return }
        await persist(chapter: chapter, page: currentPage, totalPages: pageIDs.count)
    }

    @MainActor private func persist(chapter: Chapter, page: Int, totalPages: Int) async {
        guard !incognitoMode else { return }
        let position = ReaderSavedPosition(chapterID: chapter.id, page: page)
        guard lastSavedPosition != position else { return }

        let sourceTitle = sourceManga.chapters.lazy.flatMap(\.chapters)
            .first { $0.id == chapter.id }?
            .title
        let chapterIndex = chapters.firstIndex(where: { $0.id == chapter.id })
        let now = Date()
        let progress = ProgressModel(
            mangaId: manga.id, pluginId: plugin.id, datetime: now, chapterId: chapter.id,
            chapterTitle: sourceTitle, chapterIndex: chapterIndex ?? 0,
            chapterCount: chapterIndex == nil ? 0 : chapters.count, page: page,
            pageCount: max(totalPages, 0), recordedDatetime: now)

        do {
            if !usesDownloadedMetadata {
                let mangaModel = MangaSnapshotService.shared.makeSnapshot(
                    for: sourceManga.toManga(), pluginId: plugin.id)
                _ = try? await MangaSnapshotService.shared.upsert(mangaModel)
            }

            _ = try await ProgressService.shared.save(progress: progress)
            lastSavedPosition = position
        } catch { Logger.ui.error("Failed to save reader position", error: error) }
    }

    @MainActor private func trackReadingTime() async {
        guard isTrackingReadingTime else {
            flushReadingTime()
            return
        }

        readingSessionStart = Date()
        while !Task.isCancelled {
            do { try await Task.sleep(for: .seconds(60)) } catch { return }
            guard isTrackingReadingTime else { return }
            await flushReadingTimeNow(restart: true)
        }
    }

    private func flushReadingTime() {
        guard let start = readingSessionStart else { return }

        readingSessionStart = nil
        let end = Date()
        let mangaId = manga.id
        let pluginId = plugin.id
        Task {
            await Self.recordReadingTime(mangaId: mangaId, pluginId: pluginId, from: start, to: end)
        }
    }

    @MainActor private func flushReadingTimeNow(restart: Bool) async {
        guard let start = readingSessionStart else { return }
        let end = Date()
        readingSessionStart = restart ? end : nil
        await Self.recordReadingTime(mangaId: manga.id, pluginId: plugin.id, from: start, to: end)
    }

    @MainActor private static func recordReadingTime(
        mangaId: String, pluginId: String, from start: Date, to end: Date
    ) async {
        guard end.timeIntervalSince(start) >= 1 else { return }

        var cursor = start
        while cursor < end {
            let hour = ReadingTimeModel.hour(for: cursor)
            let nextHour = Date(timeIntervalSince1970: Double((hour + 1) * 3600))
            let segmentEnd = min(end, nextHour)
            let seconds = Int(segmentEnd.timeIntervalSince(cursor).rounded())
            if seconds > 0 {
                do {
                    _ = try await ReadingTimeService.shared.add(
                        mangaId: mangaId, pluginId: pluginId, duration: seconds, at: cursor)
                } catch { Logger.ui.error("Failed to record reading time", error: error) }
            }
            cursor = segmentEnd
        }
    }

    private func finishReading() {
        saveScheduled = false
        saveRequestGeneration += 1
        let readingStart = readingSessionStart
        readingSessionStart = nil

        guard !incognitoMode else { return }

        let end = Date()
        let mangaId = manga.id
        let pluginId = plugin.id
        let chapter = currentChapter
        let page = currentPage
        let totalPages = pageIDs.count

        Task {
            if let readingStart {
                await Self.recordReadingTime(
                    mangaId: mangaId, pluginId: pluginId, from: readingStart, to: end)
            }

            if let chapter { await persist(chapter: chapter, page: page, totalPages: totalPages) }

            try? await SyncService.shared.sync()
        }
    }
}
