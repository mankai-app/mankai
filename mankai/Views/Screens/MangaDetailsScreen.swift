//
//  MangaDetailsScreen.swift
//  mankai
//
//  Created by Travis XU on 29/6/2025.
//

import SwiftUI
import WrappingHStack

// Keep DismissAction out of the view that declares navigationDestination.
// On iOS 17, changes to that environment value can repeatedly invalidate the presenting screen during a push and prevent the reader's tasks from starting.
private struct MangaDetailsLoadFailureDismissal: View {
    let shouldDismiss: Bool

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Color.clear.frame(width: 0, height: 0)
            .onChange(of: shouldDismiss, initial: true) { _, shouldDismiss in
                if shouldDismiss { dismiss() }
            }
    }
}

struct MangaDetailsScreen: View {
    @ObservedObject var plugin: Plugin
    let manga: Manga

    @AppStorage(SettingsKey.isDuo.rawValue) private var isDuo = false

    @State private var detailedManga: DetailedManga? = nil
    @ObservedObject private var mangaLanguageService = MangaLanguageService.shared
    @State private var hasFinishedInitialLoad = false
    @State private var shouldDismissForLoadFailure = false

    @State private var showingChaptersModal = false
    @State private var isChaptersPaneVisible = false
    @State private var selectedChapterGroupIndex: Int? = nil
    @State private var showsAllChapterGroups = false
    @State private var isReversed = true

    @State private var readerRoute: ReaderRoute?

    @State private var isUpdateMangaModalPresented = false
    @State private var chapterEditorRoute: ChapterEditorRoute?
    @State private var isSelectChaptersModalPresented = false
    @State private var isDownloadFilesModalPresented = false
    @State private var openDownloadsAfterDismiss = false
    @State private var filesToDownload: [ParserFile] = []
    @State private var isPreparingFileDownload = false
    @State private var isExportModalPresented = false
    @State private var openDownloadAfterExport = false

    @State private var selectedGenre: SourceGenre? = nil
    @State private var showSourceLibraryScreen = false

    @State private var searchQuery: String? = nil
    @State private var showSourceSearchScreen = false

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.openFilesDestination) private var openFilesDestination

    @State private var progress: ProgressModel? = nil
    @State private var libraryItem: SavedMangaModel? = nil

    /// Offline access
    private var downloadMangaId: String {
        DownloadMangaModel.makeId(pluginId: plugin.id, mangaId: manga.id)
    }

    @State private var downloadManga: DetailedManga?
    @State private var downloadedChapterIds: Set<String>?

    private var selectedLanguage: String? {
        mangaLanguageService.language(mangaId: manga.id, pluginId: plugin.id)
    }

    private var preferredLanguage: String? {
        mangaLanguageService.preferredLanguage(mangaId: manga.id, pluginId: plugin.id)
    }

    private var localizedManga: Manga { mangaLanguageService.localized(manga, plugin: plugin) }

    private var sourceManga: DetailedManga? { detailedManga ?? downloadManga }

    private var mangaData: DetailedManga? {
        guard let manga = sourceManga else { return nil }
        return displayedManga(manga)
    }

    private var mangaShareURL: URL? {
        var components = URLComponents()
        components.scheme = "mankai"
        components.host = "open-manga"
        components.queryItems = [URLQueryItem(name: plugin.id, value: manga.id)]
        return components.url
    }

    private func chapterGroupIndices(in manga: DetailedManga) -> [Int] {
        if showsAllChapterGroups { return Array(manga.chapters.indices) }
        var indicesByLanguage: [String: [Int]] = [:]
        for index in manga.chapters.indices {
            guard let language = manga.chapters[index].language else { continue }
            indicesByLanguage[language, default: []].append(index)
        }
        return indicesByLanguage.localization(for: preferredLanguage)
            ?? manga.chapters.indices.filter { manga.chapters[$0].language == nil }
    }

    private func displayedManga(_ manga: DetailedManga) -> DetailedManga {
        var localized = mangaLanguageService.localized(manga, plugin: plugin)
        localized.chapters = chapterGroupIndices(in: manga).map { localized.chapters[$0] }
        return localized
    }

    private var availableLanguages: [String] {
        var languages = Set(manga.localizations?.keys.map { $0 } ?? [])
        languages.formUnion((detailedManga ?? downloadManga)?.availableLanguages ?? [])
        return languages.sorted()
    }

    private var selectedChapterGroup: ChapterGroup? {
        guard let mangaData, let selectedChapterGroupIndex,
            mangaData.chapters.indices.contains(selectedChapterGroupIndex)
        else { return nil }

        return mangaData.chapters[selectedChapterGroupIndex]
    }

    private var progressChapter: Chapter? {
        guard let progress else { return nil }
        return sourceManga?.chapters.lazy.flatMap(\.chapters).first { $0.id == progress.chapterId }
    }

    private var hasReadableChapter: Bool {
        if let progressChapter, canRead(progressChapter) { return true }
        return mangaData?.chapters.flatMap(\.chapters).contains(where: canRead) == true
    }

    private var shouldPresentChaptersModal: Bool {
        if #available(iOS 27.1, *), isDuo { return !isChaptersPaneVisible }

        return horizontalSizeClass == .compact
    }

    private func canRead(_ chapter: Chapter) -> Bool {
        downloadedChapterIds?.contains(chapter.id) == true
            || (chapter.locked != true && plugin.supportsRemoteReading)
    }

    init(plugin: Plugin, manga: Manga) {
        self.plugin = plugin
        self.manga = manga
    }

    private func updateProgress() {
        progress = ProgressService.shared.get(mangaId: manga.id, pluginId: plugin.id)
    }

    private func updateLibraryItem() {
        libraryItem = CollectionService.shared.get(mangaId: manga.id, pluginId: plugin.id)
    }

    private func navigateToChapter(
        _ chapter: Chapter, page: Int? = nil, chapterGroupIndex: Int? = nil
    ) {
        guard let sourceManga,
            let displayedGroupIndex = chapterGroupIndex ?? selectedChapterGroupIndex,
            canRead(chapter)
        else { return }
        let sourceIndices = chapterGroupIndices(in: sourceManga)
        guard sourceIndices.indices.contains(displayedGroupIndex) else { return }

        showingChaptersModal = false
        readerRoute = ReaderRoute(
            plugin: plugin, manga: sourceManga, downloadManga: downloadManga,
            usesDownloadedMetadata: detailedManga == nil,
            chapterGroupIndex: sourceIndices[displayedGroupIndex], chapter: chapter,
            initialPage: page)
    }

    private func revealChapterGroup(containing chapterId: String) -> Int? {
        guard let sourceManga,
            let sourceIndex = sourceManga.chapters.firstIndex(where: { group in
                group.chapters.contains { $0.id == chapterId }
            })
        else { return nil }

        let visibleIndices = chapterGroupIndices(in: sourceManga)
        if let visibleIndex = visibleIndices.firstIndex(of: sourceIndex) { return visibleIndex }

        showsAllChapterGroups = true
        return sourceIndex
    }

    private func scrollToProgress(proxy: ScrollViewProxy) {
        guard let progress, let targetIndex = revealChapterGroup(containing: progress.chapterId)
        else { return }

        if selectedChapterGroupIndex == targetIndex {
            proxy.scrollTo(progress.chapterId, anchor: .center)
        } else {
            selectedChapterGroupIndex = targetIndex
        }
    }

    private func handleReadContinueAction() {
        if let progress, let progressChapter, canRead(progressChapter),
            let groupIndex = revealChapterGroup(containing: progressChapter.id)
        {
            navigateToChapter(
                progressChapter.localized(for: preferredLanguage), page: progress.page,
                chapterGroupIndex: groupIndex)
            return
        }

        if let mangaData = mangaData {
            if let groupIndex = mangaData.chapters.firstIndex(where: {
                $0.chapters.contains(where: canRead)
            }), let chapter = mangaData.chapters[groupIndex].chapters.first(where: canRead) {
                navigateToChapter(chapter, chapterGroupIndex: groupIndex)
            }
        }
    }

    private func handleDownloadAction() {
        guard plugin.supportsDownloads else { return }

        guard let browsable = plugin as? any Browsable else {
            isSelectChaptersModalPresented = true

            return
        }

        guard !isPreparingFileDownload else { return }

        isPreparingFileDownload = true

        Task { @MainActor in
            defer { isPreparingFileDownload = false }

            do {
                guard let file = try await browsable.parserFile(mangaId: manga.id) else {
                    throw CocoaError(.featureUnsupported)
                }

                filesToDownload = [file]
                isDownloadFilesModalPresented = true
            } catch { NotificationService.shared.showError(error.localizedDescription) }
        }
    }

    private func handleBookmarkAction() {
        Task {
            do {
                if libraryItem != nil {
                    let _ = try await CollectionService.shared.remove(
                        mangaId: manga.id, pluginId: plugin.id)
                } else {
                    let now = Date()
                    let newLibraryItem = SavedMangaModel(
                        mangaId: manga.id, pluginId: plugin.id, datetime: now, updates: false,
                        updatesDatetime: now, latestChapter: manga.latestChapter)

                    if let detailedManga {
                        let mangaModel = MangaSnapshotService.shared.makeSnapshot(
                            for: detailedManga.toManga(), pluginId: plugin.id)
                        try await MangaSnapshotService.shared.upsert(mangaModel)
                    }

                    let _ = try await CollectionService.shared.save(libraryItem: newLibraryItem)
                    SelectCollectionModal.showBookmarkNotification(
                        mangaId: manga.id, pluginId: plugin.id)
                }
            } catch { Logger.ui.error("Failed to delete or create library item") }
        }
    }

    var info: some View {
        List {
            if mangaData != nil && detailedManga == nil {
                Section {
                    Text("usingDownloadMangaDescription").foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                } header: {
                    Spacer(minLength: 0)
                }
            }

            if let remarks = mangaData?.remarks, !remarks.isEmpty {
                Section("remarks") { Text(remarks) }
            }

            Section {
            } header: {
                VStack {
                    MangaCoverView(
                        coverUrl: mangaData?.cover ?? localizedManga.cover, plugin: plugin
                    )
                    .aspectRatio(3 / 4, contentMode: .fit).padding(.horizontal).padding(.horizontal)
                    .frame(maxWidth: 400)

                    Text(mangaData?.title ?? localizedManga.title ?? mangaData?.id ?? manga.id)
                        .font(.title2).fontWeight(.bold).multilineTextAlignment(.center)
                        .textSelection(.enabled).padding(.top, 12).foregroundColor(.primary)

                    if let authors = mangaData?.authors, !authors.isEmpty {
                        HStack(spacing: 4) {
                            HStack(spacing: 4) {
                                ForEach(authors, id: \.self) { author in
                                    if plugin.supportsSearch(isAuthor: true) {
                                        Button(action: {
                                            searchQuery = author
                                            showSourceSearchScreen = true
                                        }) { Text(author).foregroundStyle(.secondary) }
                                    } else {
                                        Text(author).foregroundStyle(.secondary)
                                    }
                                }
                            }

                            if plugin.supportsSearch(isAuthor: true) {
                                Image(systemName: "chevron.right")
                                    .foregroundColor(.primary.opacity(0.7))
                            }
                        }
                        .font(.subheadline).foregroundColor(.secondary)
                    }
                }
                .textCase(.none).frame(maxWidth: .infinity)
            }
            .listRowInsets(EdgeInsets()).padding(.top)

            Section {
                VStack(spacing: 8) {
                    HStack(spacing: 4) {
                        if let updatedAt = mangaData?.updatedAt {
                            Text(updatedAt.formatted(date: .abbreviated, time: .omitted))
                            Text(verbatim: "•")
                        }

                        if let chapters = mangaData?.chapters {
                            Text(
                                String.localizedStringWithFormat(
                                    String(localized: "chapterCountFormat"),
                                    chapters.flatMap(\.chapters).count))
                        }

                        if let status = mangaData?.status {
                            Text(verbatim: "•")
                            Text(status.localizedName)
                        }
                    }
                    .font(.caption).foregroundStyle(.secondary)

                    HStack(spacing: 12) {
                        Button(action: handleReadContinueAction) {
                            HStack {
                                Image(systemName: "book.pages.fill")
                                Text(progress != nil ? "continue" : "read")
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .adaptiveGlassButtonStyle(prominent: true).frame(maxWidth: .infinity)
                        .disabled(!hasReadableChapter)
                        .accessibilityIdentifier(AccessibilityID.MangaDetails.continueButton)

                        Button(action: handleBookmarkAction) {
                            HStack {
                                Image(
                                    systemName: libraryItem != nil
                                        ? "bookmark.slash.fill" : "bookmark.fill")
                                Text(libraryItem != nil ? "remove" : "bookmark")
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .adaptiveGlassButtonStyle()
                        .tint(libraryItem != nil ? Color.red : Color.accentColor)
                        .frame(maxWidth: .infinity)
                    }

                    if let progress = progress {
                        HStack(spacing: 4) {
                            HStack {
                                if !plugin.supports(.sync) {
                                    Image("custom.arrow.trianglehead.2.clockwise.rotate.90.slash")
                                        .foregroundStyle(.orange)
                                }

                                Text("lastRead")
                            }

                            if let chapterTitle = progress.chapterTitle {
                                Text(verbatim: "•")
                                Text(chapterTitle.localizedChapterLabel).lineLimit(1)
                            } else {
                                Text(verbatim: "•")
                                Text(
                                    String(
                                        format: String(localized: "chapterFormat"),
                                        progress.chapterId)
                                )
                                .lineLimit(1)
                            }

                            Text(verbatim: "•")
                            Text(
                                String(
                                    format: String(localized: "pageFormat"),
                                    (progress.page + 1).description))
                        }
                        .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 8)
            } header: {
                Spacer(minLength: 0)
            }

            if let description = mangaData?.description {
                Section {
                    Text(description)
                } header: {
                    Text("description").padding(.top)
                }
            }

            if let mangaData, !mangaData.genres.isEmpty || !mangaData.customGenres.isEmpty {
                let genres = SourceGenre.options(
                    builtIn: mangaData.genres, custom: mangaData.customGenres)
                Section {
                    WrappingHStack(genres, id: \.self, lineSpacing: 8) { genre in
                        if plugin.supportsList(genre: genre) {
                            Button(action: {
                                selectedGenre = genre
                                showSourceLibraryScreen = true
                            }) { genre.label.genreTagStyle() }
                            .buttonStyle(.borderless)
                        } else {
                            genre.label.genreTagStyle()
                        }
                    }
                    .padding().listRowInsets(EdgeInsets())
                } header: {
                    Text("genres").padding(.top)
                }
            }

            if let mangaData = mangaData,
                (detailedManga ?? downloadManga)?.chapters.isEmpty == false
            {
                Section {
                    ForEach(Array(mangaData.chapters.enumerated()), id: \.offset) {
                        groupIndex, group in
                        Button(action: {
                            selectedChapterGroupIndex = groupIndex
                            showingChaptersModal = shouldPresentChaptersModal
                        }) {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    WrappingHStack(lineSpacing: 4) {
                                        Text(LocalizedStringKey(group.title))
                                            .foregroundColor(.primary)

                                        if let language = group.language {
                                            Text(
                                                Locale.current.localizedString(
                                                    forIdentifier: language) ?? language
                                            )
                                            .smallTagStyle()
                                        } else if !availableLanguages.isEmpty {
                                            Text("defaultLanguage").smallTagStyle()
                                        }

                                        Text(
                                            String.localizedStringWithFormat(
                                                String(localized: "chapterCountFormat"),
                                                group.chapters.count)
                                        )
                                        .smallTagStyle()
                                    }

                                    if let latestChapter = group.chapters.last {
                                        HStack(spacing: 4) {
                                            Text("latest").font(.caption).foregroundColor(.primary)

                                            Text(latestChapter.title ?? latestChapter.id)
                                                .font(.caption).foregroundStyle(.secondary)
                                                .foregroundColor(.secondary).lineLimit(1)
                                        }
                                    }
                                }

                                Spacer()

                                Image(systemName: "list.bullet").foregroundColor(.secondary)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .accessibilityIdentifier(
                            AccessibilityID.MangaDetails.chapterGroup(groupIndex))
                    }
                } header: {
                    HStack {
                        Text("contents")

                        Spacer()

                        if !availableLanguages.isEmpty {
                            Button(showsAllChapterGroups ? "showLess" : "showAll") {
                                selectedChapterGroupIndex = nil
                                showsAllChapterGroups.toggle()
                            }
                            .buttonStyle(.plain).foregroundStyle(.tint)
                        }
                    }
                    .padding(.top)
                }
            }
        }
    }

    private func chapterRow(_ chapter: Chapter) -> some View {
        let chapterTitle = chapter.title ?? chapter.id
        let isDownloaded = downloadedChapterIds?.contains(chapter.id) == true
        let isCurrentChapter = progress?.chapterId == chapter.id
        let isAvailable = canRead(chapter)
        let chapterIcon = isAvailable ? "chevron.right" : "lock.fill"

        return Button(action: { navigateToChapter(chapter) }) {
            HStack {
                Text(chapterTitle).foregroundColor(.primary)

                if isDownloaded { Image(systemName: "network.slash").foregroundColor(.secondary) }

                if isCurrentChapter {
                    Image(systemName: "clock.arrow.circlepath").foregroundColor(.accentColor)
                }

                Spacer()
                Image(systemName: chapterIcon).foregroundColor(.secondary)
            }
        }
        .disabled(!isAvailable).accessibilityIdentifier(AccessibilityID.Chapters.row(chapter.id))
    }

    @ViewBuilder private var chaptersPane: some View {
        if let selectedChapterGroup {
            let chapters = selectedChapterGroup.chapters
            let displayedChapters: [Chapter] = isReversed ? Array(chapters.reversed()) : chapters
            ScrollViewReader { proxy in
                List {
                    Section {
                        if chapters.isEmpty {
                            Text("noChaptersAvailable").foregroundStyle(.secondary)
                        } else {
                            ForEach(displayedChapters, id: \.id) { chapter in chapterRow(chapter) }
                        }
                    } header: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(LocalizedStringKey(selectedChapterGroup.title))
                                Text(
                                    String.localizedStringWithFormat(
                                        String(localized: "chapterCountFormat"), chapters.count)
                                )
                                .font(.caption).foregroundStyle(.secondary)
                            }

                            Spacer()

                            HStack {
                                Button(action: { isReversed.toggle() }) {
                                    Image(systemName: isReversed ? "arrow.up" : "arrow.down")
                                        .font(.headline)
                                }
                                .buttonStyle(.plain)

                                if let editablePlugin = plugin as? any Editable, let detailedManga,
                                    detailedManga.editable ?? true,
                                    let chapterGroupId = selectedChapterGroup.id
                                {
                                    Button {
                                        chapterEditorRoute = ChapterEditorRoute(
                                            plugin: editablePlugin, manga: detailedManga,
                                            chapterGroupId: chapterGroupId,
                                            chapterGroupTitle: selectedChapterGroup.title)
                                    } label: {
                                        Image(systemName: "pencil").font(.headline)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity).onAppear { scrollToProgress(proxy: proxy) }
                .onChange(of: progress, initial: false) { _, _ in scrollToProgress(proxy: proxy) }
                .onChange(of: selectedChapterGroupIndex) {
                    if let progress = progress {
                        proxy.scrollTo(progress.chapterId, anchor: .center)
                    }
                }
            }
        } else if hasFinishedInitialLoad, mangaData?.chapters.isEmpty == true {
            ContentUnavailableView {
                Label("noContentAvailable", image: "custom.list.bullet.slash")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(.systemGroupedBackground))
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(.systemGroupedBackground))
        }
    }

    var body: some View {
        Group {
            if #available(iOS 27.1, *), isDuo {
                ArrangementView {
                    info.padding(.trailing, isChaptersPaneVisible ? 12 : 0)
                } secondary: {
                    chaptersPane.onGeometryChange(for: Bool.self) { geometry in
                        geometry.size.width > 0 && geometry.size.height > 0
                    } action: { isVisible in
                        isChaptersPaneVisible = isVisible
                    }
                    .onDisappear { isChaptersPaneVisible = false }.padding(.leading, 12)
                }
                .arrangementViewStyle(.split.axes(.horizontal))
                .background(Color(.systemGroupedBackground).ignoresSafeArea())
                .onChange(of: isChaptersPaneVisible) { _, isVisible in
                    if isVisible { showingChaptersModal = false }
                }
            } else if horizontalSizeClass == .regular {
                GeometryReader { geometry in
                    let spacing: CGFloat = 12
                    let infoWidth = max(400, geometry.size.width / 3)
                    let chaptersWidth = max(0, geometry.size.width - infoWidth - spacing)

                    HStack(spacing: spacing) {
                        info.frame(minWidth: 400).frame(width: infoWidth)
                        chaptersPane.frame(width: chaptersWidth)
                    }
                }
                .background(Color(.systemGroupedBackground).ignoresSafeArea())
            } else {
                info
            }
        }
        .listSectionSpacing(0).navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showingChaptersModal) { [mangaData, selectedChapterGroupIndex] in
            if let mangaData = mangaData, let selectedChapterGroupIndex = selectedChapterGroupIndex
            {
                ChaptersModal(
                    plugin: plugin, manga: mangaData, chapterGroupIndex: selectedChapterGroupIndex,
                    progress: progress, downloadChapters: downloadedChapterIds,
                    canReadRemotely: plugin.supportsRemoteReading,
                    onNavigateToChapter: navigateToChapter)
            }
        }
        .sheet(isPresented: $isUpdateMangaModalPresented) { [detailedManga] in
            if let detailedManga = detailedManga, detailedManga.editable ?? true,
                let editablePlugin = plugin as? any Editable
            {
                UpdateMangaModal(plugin: editablePlugin, manga: detailedManga)
            }
        }
        .sheet(item: $chapterEditorRoute) { route in
            UpdateChaptersModal(route: route, isRootOfSheet: true)
        }
        .sheet(
            isPresented: $isDownloadFilesModalPresented,
            onDismiss: {
                guard openDownloadsAfterDismiss else { return }
                openDownloadsAfterDismiss = false

                let appDirectory = AppDirBrowsablePlugin.shared
                openFilesDestination(
                    .folder(shareID: appDirectory.id, entry: appDirectory.downloadsEntity))
            }
        ) { DownloadFilesModal(files: filesToDownload) { openDownloadsAfterDismiss = true } }
        .sheet(isPresented: $isSelectChaptersModalPresented) { [detailedManga] in
            if let detailedManga = detailedManga {
                SelectChaptersModal(
                    plugin: plugin, detailedManga: displayedManga(detailedManga),
                    downloadChapters: { chapters in
                        Task {
                            do {
                                try await DownloadService.shared.queue(
                                    plugin: plugin, manga: detailedManga, chapters: chapters)
                            } catch {
                                Logger.ui.error("Failed to queue download", error: error)
                                NotificationService.shared.showError(error.localizedDescription)
                            }
                        }
                    })
            }
        }
        .sheet(
            isPresented: $isExportModalPresented,
            onDismiss: {
                if openDownloadAfterExport {
                    openDownloadAfterExport = false
                    isSelectChaptersModalPresented = true
                }
            }
        ) { [mangaData, downloadManga, downloadedChapterIds] in
            if let mangaData {
                ExportModal(
                    manga: mangaData, downloadMangaId: downloadMangaId,
                    chapterGroups: downloadManga.map { displayedManga($0).chapters }
                        ?? mangaData.chapters, downloadedChapterIds: downloadedChapterIds ?? [],
                    downloadedCoverUrl: downloadManga?.cover,
                    onDownload: plugin.supportsChapterDownloads && detailedManga != nil
                        ? { openDownloadAfterExport = true } : nil)
            }
        }
        .navigationDestination(item: $readerRoute) { params in
            ReaderScreen(
                plugin: params.plugin, manga: params.manga, downloadManga: params.downloadManga,
                usesDownloadedMetadata: params.usesDownloadedMetadata,
                chapterGroupIndex: params.chapterGroupIndex, chapter: params.chapter,
                initialPage: params.initialPage)
        }
        .navigationDestination(isPresented: $showSourceLibraryScreen) {
            if let selectedGenre = selectedGenre {
                SourceLibraryScreen(plugin: plugin, selectedGenre: selectedGenre)
            }
        }
        .navigationDestination(isPresented: $showSourceSearchScreen) {
            if let searchQuery = searchQuery {
                SourceSearchScreen(plugin: plugin, query: searchQuery, isAuthorSearch: true)
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if !availableLanguages.isEmpty {
                    Menu {
                        Picker(
                            "language",
                            selection: Binding(
                                get: { selectedLanguage },
                                set: {
                                    mangaLanguageService.setLanguage(
                                        $0, mangaId: manga.id, pluginId: plugin.id)
                                })
                        ) {
                            Text("auto").tag(String?.none)
                            Text("defaultLanguage").tag(String?.some(""))
                            ForEach(availableLanguages, id: \.self) { language in
                                Text(
                                    Locale.current.localizedString(forIdentifier: language)
                                        ?? language
                                )
                                .tag(Optional(language))
                            }
                        }
                        .pickerStyle(.inline)
                    } label: {
                        Label("language", systemImage: "globe")
                    }
                }

                if plugin.supportsDownloads, mangaData == nil || detailedManga != nil {
                    Button(action: handleDownloadAction) {
                        Label {
                            Text("download")
                        } icon: {
                            ToolbarIcon(
                                systemName: "arrow.down", legacySystemName: "arrow.down.circle")
                        }
                    }
                    .disabled(detailedManga == nil || isPreparingFileDownload)
                    .accessibilityIdentifier(AccessibilityID.MangaDetails.downloadButton)
                }

                if plugin.supportsChapterDownloads, mangaData == nil || detailedManga != nil {
                    Button(action: { isExportModalPresented = true }) {
                        Label("export", systemImage: "square.and.arrow.up")
                    }
                    .disabled(mangaData == nil)
                    .accessibilityIdentifier(AccessibilityID.MangaDetails.exportButton)
                }

                if let mangaShareURL {
                    ShareLink(
                        item: mangaShareURL,
                        subject: Text(mangaData?.title ?? localizedManga.title ?? manga.id)
                    ) { Label("share", systemImage: "link") }
                }

                if let externalLink = mangaData?.externalLink,
                    let externalLinkURL = URL(string: externalLink)
                {
                    Link(destination: externalLinkURL) {
                        Label("openInBrowser", systemImage: "arrow.up.right.square")
                    }
                }

                if plugin is Editable, detailedManga?.editable ?? true {
                    Button(action: { isUpdateMangaModalPresented = true }) {
                        Label {
                            Text("editManga")
                        } icon: {
                            ToolbarIcon(systemName: "pencil", legacySystemName: "pencil.circle")
                        }
                    }
                    .disabled(detailedManga == nil)
                }
            } label: {
                Label {
                    Text("actions")
                } icon: {
                    ToolbarIcon(systemName: "ellipsis", legacySystemName: "ellipsis.circle")
                }
                .accessibilityIdentifier(AccessibilityID.MangaDetails.actionsMenu)
            }
        }
        .navigationTitleWithSubtitle(
            title: Text(mangaData?.title ?? localizedManga.title ?? mangaData?.id ?? manga.id),
            subtitle: Text(plugin.name ?? plugin.id)
        )
        .onAppear {
            hasFinishedInitialLoad = false
            Task {
                var cachedError: Error?
                do { try await loadDetailedManga() } catch { cachedError = error }
                do { try await loadDownloadManga() } catch { cachedError = error }
                hasFinishedInitialLoad = true
                if let cachedError { handleMangaLoadError(cachedError) }
            }
            updateProgress()
            updateLibraryItem()
        }
        .onReceive(plugin.objectWillChange) {
            Task { do { try await loadDetailedManga() } catch { handleMangaLoadError(error) } }
        }
        .onReceive(DownloadPlugin.shared.objectWillChange) {
            Task { do { try await loadDownloadManga() } catch { handleMangaLoadError(error) } }
        }
        .onReceive(CollectionService.shared.objectWillChange) { updateLibraryItem() }
        .onReceive(ProgressService.shared.objectWillChange) { updateProgress() }
        .onChange(of: selectedLanguage) {
            selectedChapterGroupIndex = nil
            showingChaptersModal = false
            updateSelectedChapterGroup()
        }
        .onChange(of: showsAllChapterGroups) {
            showingChaptersModal = false
            updateSelectedChapterGroup()
        }
        .background { MangaDetailsLoadFailureDismissal(shouldDismiss: shouldDismissForLoadFailure) }
        .toolbarBackground(
            horizontalSizeClass == .regular ? .visible : .automatic, for: .navigationBar)
    }

    private func loadDetailedManga() async throws {
        defer { updateSelectedChapterGroup() }

        guard plugin.supports(.mangaDetails) else {
            detailedManga = nil
            return
        }

        do { detailedManga = try await plugin.getDetailedManga(manga.id) } catch {
            detailedManga = nil

            // If the plugin is editable, there is a high chance that it is deleted
            if !(plugin is Editable) {
                Logger.ui.error("Failed to load detailed manga", error: error)
            }

            throw error
        }
    }

    private func loadDownloadManga() async throws {
        defer { updateSelectedChapterGroup() }

        do {
            let downloadedManga = try await DownloadPlugin.shared.getDetailedManga(downloadMangaId)
            downloadManga = downloadedManga
            downloadedChapterIds = Set(
                downloadedManga.chapters.flatMap { group in
                    group.chapters.filter { !($0.locked ?? false) }.map(\.id)
                })
        } catch {
            if MankaiErrorCode.pluginDownloadMangaNotFound.matches(error) {
                downloadManga = nil
                downloadedChapterIds = []

                return
            }

            if detailedManga == nil {
                Logger.ui.error("Failed to load detailed manga", error: error)
            }

            throw error
        }
    }

    private func updateSelectedChapterGroup() {
        guard let mangaData, !mangaData.chapters.isEmpty else {
            selectedChapterGroupIndex = nil
            return
        }

        if let selectedChapterGroupIndex,
            mangaData.chapters.indices.contains(selectedChapterGroupIndex)
        {
            return
        }

        selectedChapterGroupIndex = 0
    }

    private func handleMangaLoadError(_ error: Error) {
        guard hasFinishedInitialLoad, mangaData == nil else { return }

        let message = String(localized: "failedToLoadMangaDetails")
        NotificationService.shared.showError(String(format: message, error.localizedDescription))

        shouldDismissForLoadFailure = true
    }
}
