//
//  UpdateMangaModal.swift
//  mankai
//
//  Created by Travis XU on 1/7/2025.
//

import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct UpdateMangaModal: View {
    let plugin: any Editable
    private let isCreatingManga: Bool

    @Environment(\.dismiss) private var dismiss

    @State private var manga: DetailedManga

    @State private var showingAddAuthorAlert = false
    @State private var newAuthorName = ""
    @State private var showingRemoveAuthorsConfirmation = false
    @State private var authorsToRemove: [String] = []
    @State private var showingAddGenreAlert = false
    @State private var newGenreName = ""
    @State private var showingRemoveGenresConfirmation = false
    @State private var genresToRemove: [String] = []
    @State private var showingAddChapterGroupAlert = false
    @State private var newChapterGroup = ""
    @State private var showingRemoveChapterGroupAlert = false
    @State private var chapterGroupIndexToRemove: Int?

    @State private var coverImageData: Data?
    @State private var isCoverChanged = false
    @State private var selectedPhoto: PhotosPickerItem?

    @State private var showingErrorAlert = false
    @State private var errorMessage = ""
    @State private var errorTitle = ""
    @State private var isProcessing = false
    @State private var showingDeleteConfirmation = false
    @State private var showingMmaFilePicker = false
    @State private var isImportingManga = false

    init(plugin: any Editable, manga: DetailedManga? = nil) {
        self.plugin = plugin
        isCreatingManga = manga == nil

        _manga = State(initialValue: manga ?? DetailedManga())
    }

    private var title: Binding<String> {
        Binding<String>(get: { manga.title ?? "" }, set: { manga.title = $0 })
    }

    private var description: Binding<String> {
        Binding<String>(get: { manga.description ?? "" }, set: { manga.description = $0 })
    }

    private var status: Binding<Status> {
        Binding<Status>(get: { manga.status ?? .onGoing }, set: { manga.status = $0 })
    }

    private func loadCoverImage() {
        guard !isCreatingManga, let coverUrl = manga.cover, !coverUrl.isEmpty,
            plugin.supports(.image)
        else {
            coverImageData = nil
            return
        }

        Task {
            do {
                let imageData = try await plugin.getImage(ChapterImage(url: coverUrl))
                coverImageData = imageData
            } catch { coverImageData = nil }
        }
    }

    private func createChapterGroup() async {
        let trimmedKey = newChapterGroup.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else { return }

        isProcessing = true

        do {
            let id = try await plugin.upsertChapterGroup(
                EditableChapterGroup(id: nil, title: trimmedKey, mangaId: manga.id))
            if !manga.chapters.contains(where: { $0.title == trimmedKey }) {
                manga.chapters.append(ChapterGroup(id: id, title: trimmedKey, chapters: []))
            }
            newChapterGroup = ""
            showingAddChapterGroupAlert = false
            isProcessing = false
        } catch {
            errorTitle = String(localized: "failedToAddChapterGroup")
            errorMessage = error.localizedDescription
            showingErrorAlert = true
            isProcessing = false
        }
    }

    private func requestRemoveAuthors(_ authors: [String]) {
        authorsToRemove = authors
        showingRemoveAuthorsConfirmation = true
    }

    private func requestRemoveGenres(_ genres: [String]) {
        genresToRemove = genres
        showingRemoveGenresConfirmation = true
    }

    private func requestRemoveChapterGroup(at index: Int) {
        chapterGroupIndexToRemove = index
        showingRemoveChapterGroupAlert = true
    }

    private func deleteChapterGroup() async {
        guard let chapterGroupIndexToRemove,
            manga.chapters.indices.contains(chapterGroupIndexToRemove)
        else { return }

        isProcessing = true

        do {
            guard let id = manga.chapters[chapterGroupIndexToRemove].id else {
                throw MankaiErrorCode.chapterGroupNotFound.makeError()
            }
            try await plugin.deleteChapterGroup(id: id)

            manga.chapters.remove(at: chapterGroupIndexToRemove)
            self.chapterGroupIndexToRemove = nil
            showingRemoveChapterGroupAlert = false
            isProcessing = false
        } catch {
            errorTitle = String(localized: "failedToRemoveChapterGroup")
            errorMessage = error.localizedDescription
            showingErrorAlert = true
            isProcessing = false
        }
    }

    private func updateManga() async {
        isProcessing = true

        do {
            let editableManga = EditableManga(
                id: isCreatingManga ? nil : manga.id, title: manga.title, status: manga.status,
                readingDirection: manga.readingDirection, description: manga.description,
                authors: manga.authors, genres: manga.genres, remarks: manga.remarks)
            let newId = try await plugin.upsertManga(editableManga)
            manga.id = newId

            if isCoverChanged, let coverData = coverImageData {
                try await plugin.upsertCover(mangaId: manga.id, image: coverData)
            }

            isProcessing = false
            dismiss()

        } catch {
            errorTitle = String(localized: "failedToUpdateManga")
            errorMessage = error.localizedDescription
            showingErrorAlert = true
            isProcessing = false
        }
    }

    private func deleteManga() async {
        isProcessing = true

        do {
            try await plugin.deleteManga(manga.id)
            isProcessing = false
            dismiss()
        } catch {
            errorTitle = String(localized: "failedToDeleteManga")
            errorMessage = error.localizedDescription
            showingErrorAlert = true
            isProcessing = false
        }
    }

    private func importManga(_ result: Result<URL, Error>) {
        guard !isProcessing, !isImportingManga else { return }
        isImportingManga = true

        Task {
            defer { isImportingManga = false }
            do {
                try await importManga(from: result.get())
                dismiss()
            } catch {
                errorTitle = String(localized: "failedToImport")
                errorMessage = error.localizedDescription
                showingErrorAlert = true
            }
        }
    }

    private func importManga(from url: URL) async throws {
        let parser = MmaParser()
        guard parser.supportedExtensions.contains(url.pathExtension.lowercased()) else {
            throw MankaiErrorCode.browseFilesystemParserNotFound.makeError()
        }

        let needsScopeAccess = url.startAccessingSecurityScopedResource()
        defer { if needsScopeAccess { url.stopAccessingSecurityScopedResource() } }

        let file = FsParserFile(cacheKey: UUID().uuidString, url: url)
        let archiveManga = try await parser.parse(file: file)
        let cover: Data?
        if let path = archiveManga.cover {
            cover = try await parser.readValidatedImage(url: path, file: file)
        } else {
            cover = nil
        }

        let editableManga = EditableManga(
            title: archiveManga.title.trimmed ?? url.deletingPathExtension().lastPathComponent,
            status: archiveManga.status, readingDirection: archiveManga.readingDirection,
            description: archiveManga.description, authors: archiveManga.authors,
            genres: archiveManga.genres, remarks: archiveManga.remarks)
        let mangaId = try await plugin.upsertManga(editableManga)
        guard !mangaId.isEmpty else { throw MankaiErrorCode.authInvalidResponse.makeError() }

        do {
            if let cover { try await plugin.upsertCover(mangaId: mangaId, image: cover) }

            for group in archiveManga.chapters {
                let groupId = try await plugin.upsertChapterGroup(
                    EditableChapterGroup(title: group.title, mangaId: mangaId))
                for chapter in group.chapters {
                    let images = try await parser.readChapterImages(
                        manga: archiveManga, chapter: chapter, file: file)
                    let chapterId = try await plugin.upsertChapter(
                        EditableChapter(
                            title: chapter.title.trimmed ?? chapter.id, chapterGroupId: groupId))
                    try await plugin.addImages(chapterId: chapterId, images: images)
                }
            }
        } catch {
            do { try await plugin.deleteManga(mangaId) } catch {
                Logger.ui.error("Failed to remove manga from unfinished MMA import", error: error)
            }
            throw error
        }
    }

    var body: some View {
        NavigationView { mangaForm }.interactiveDismissDisabled(isImportingManga)
            .fileImporter(
                isPresented: $showingMmaFilePicker,
                allowedContentTypes: [UTType(importedAs: "app.mankai.mma")]
            ) { result in importManga(result) }
    }

    private var mangaForm: some View {
        List {
            if isCreatingManga {
                Section {
                    Button {
                        showingMmaFilePicker = true
                    } label: {
                        Label("importMangaFromMma", systemImage: "document.badge.plus.fill")
                        if isImportingManga {
                            Spacer()
                            ProgressView()
                        }
                    }
                    .disabled(isProcessing)
                }
            }

            Section("cover") {
                HStack(spacing: 8) {
                    Group {
                        if let coverImageData = coverImageData,
                            let uiImage = UIImage(data: coverImageData)
                        {
                            Image(uiImage: uiImage).resizable().frame(maxWidth: .infinity)
                                .scaledToFill().clipShape(RoundedRectangle(cornerRadius: 8))
                        } else {
                            RoundedRectangle(cornerRadius: 8).fill(Color(.systemGray6))
                                .frame(maxWidth: .infinity).aspectRatio(3 / 4, contentMode: .fit)
                                .overlay {
                                    VStack {
                                        Image(systemName: "photo.badge.plus").font(.title)
                                            .foregroundStyle(.secondary)
                                        Text("noCover").font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                        }
                    }

                    let isCoverSet = coverImageData != nil
                    PhotosPicker(selection: $selectedPhoto, matching: .images) {
                        HStack {
                            Image(systemName: "photo.badge.plus")
                            Text(isCoverSet ? "changeCover" : "addCover")
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }

            Section("info") {
                TextField("title", text: title)

                TextField("description", text: description, axis: .vertical).lineLimit(3...6)

                Picker("status", selection: status) {
                    ForEach(Status.allCases, id: \.self) { status in
                        Text(status.localizedName).tag(status)
                    }
                }

                Picker("readingDirection", selection: $manga.readingDirection) {
                    Text("none").tag(nil as ReadingDirection?)
                    ForEach(ReadingDirection.allCases, id: \.self) { direction in
                        Text(direction.localizedName).tag(direction as ReadingDirection?)
                    }
                }
            }

            Section("authors") {
                if !manga.authors.isEmpty {
                    ForEach(manga.authors, id: \.self) { author in
                        HStack {
                            Text(author)
                            Spacer()

                            Button {
                                requestRemoveAuthors([author])
                            } label: {
                                Image(systemName: "minus.circle.fill").foregroundColor(.red)
                            }
                        }
                    }
                    .onDelete { offsets in requestRemoveAuthors(offsets.map { manga.authors[$0] }) }
                }

                Button(action: { showingAddAuthorAlert = true }) {
                    HStack {
                        Text("add")
                        Spacer()
                    }
                }
            }
            .alert("remove", isPresented: $showingRemoveAuthorsConfirmation) {
                Button("remove", role: .destructive) {
                    manga.authors.removeAll { authorsToRemove.contains($0) }
                    authorsToRemove = []
                }
                Button("cancel", role: .cancel) { authorsToRemove = [] }
            } message: {
                Text("removeAuthorsConfirmation")
            }

            Section("genres") {
                if !manga.genres.isEmpty {
                    ForEach(manga.genres, id: \.self) { genre in
                        HStack {
                            if let standard = Genre(rawValue: genre) {
                                Text(LocalizedStringKey(standard.rawValue))
                            } else {
                                Text(verbatim: genre)
                            }

                            Spacer()

                            Button {
                                requestRemoveGenres([genre])
                            } label: {
                                Image(systemName: "minus.circle.fill").foregroundColor(.red)
                            }
                        }
                    }
                    .onDelete { offsets in requestRemoveGenres(offsets.map { manga.genres[$0] }) }
                }

                Menu {
                    let remainingStandardGenres = Genre.allCases.filter {
                        !manga.genres.contains($0.rawValue)
                    }
                    if !remainingStandardGenres.isEmpty {
                        Section {
                            ForEach(remainingStandardGenres, id: \.self) { genre in
                                Button(action: { manga.genres.append(genre.rawValue) }) {
                                    Text(LocalizedStringKey(genre.rawValue))
                                }
                            }
                        }
                    }

                    Button(action: { showingAddGenreAlert = true }) {
                        Label("addCustomGenre", systemImage: "plus")
                    }
                } label: {
                    HStack {
                        Text("add")
                        Spacer()
                    }
                }
            }
            .alert("remove", isPresented: $showingRemoveGenresConfirmation) {
                Button("remove", role: .destructive) {
                    manga.genres.removeAll { genresToRemove.contains($0) }
                    genresToRemove = []
                }
                Button("cancel", role: .cancel) { genresToRemove = [] }
            } message: {
                Text("removeGenresConfirmation")
            }

            if !isCreatingManga {
                Section("chapterGroups") {
                    if !manga.chapters.isEmpty {
                        ForEach(Array(manga.chapters.enumerated()), id: \.offset) {
                            chapterGroupIndex, chapterGroup in
                            HStack {
                                Text(LocalizedStringKey(chapterGroup.title.localizedChapterLabel))
                                Spacer()

                                Button {
                                    requestRemoveChapterGroup(at: chapterGroupIndex)
                                } label: {
                                    Image(systemName: "minus.circle.fill").foregroundColor(.red)
                                }
                            }
                        }
                        .onDelete { offsets in
                            guard let index = offsets.first else { return }
                            requestRemoveChapterGroup(at: index)
                        }
                    }

                    Button(action: { showingAddChapterGroupAlert = true }) {
                        HStack {
                            Text("add")
                            Spacer()
                        }
                    }
                }
            }

            if !isCreatingManga {
                Section {
                    Button(
                        "deleteManga", role: .destructive,
                        action: { showingDeleteConfirmation = true })
                } header: {
                    Spacer(minLength: 0)
                }
            }
        }
        .disabled(isImportingManga).onAppear { loadCoverImage() }
        .onChange(of: selectedPhoto) { _, newPhoto in
            Task {
                if let newPhoto = newPhoto {
                    do {
                        if let data = try await newPhoto.loadTransferable(type: Data.self) {
                            coverImageData = data
                            isCoverChanged = true
                        }
                    } catch { Logger.ui.error("Failed to load photo", error: error) }
                }
            }
        }
        .alert("addAuthor", isPresented: $showingAddAuthorAlert) {
            TextField("authorName", text: $newAuthorName)

            Button("add") {
                let trimmedName = newAuthorName.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmedName.isEmpty && !manga.authors.contains(trimmedName) {
                    manga.authors.append(trimmedName)
                }
                newAuthorName = ""
            }

            Button("cancel", role: .cancel) { newAuthorName = "" }
        } message: {
            Text("enterAuthorName")
        }
        .alert("addCustomGenre", isPresented: $showingAddGenreAlert) {
            TextField("genreName", text: $newGenreName)

            Button("add") {
                let trimmedName = newGenreName.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmedName.isEmpty && !manga.genres.contains(trimmedName) {
                    manga.genres.append(trimmedName)
                }
                newGenreName = ""
            }

            Button("cancel", role: .cancel) { newGenreName = "" }
        } message: {
            Text("enterGenreName")
        }
        .alert("addChapterGroup", isPresented: $showingAddChapterGroupAlert) {
            TextField("chapterGroup", text: $newChapterGroup)

            Button("add") { Task { await createChapterGroup() } }

            Button("cancel", role: .cancel) { newChapterGroup = "" }
        } message: {
            Text("enterChapterGroup")
        }
        .alert("removeChapterGroup", isPresented: $showingRemoveChapterGroupAlert) {
            Button("remove", role: .destructive) { Task { await deleteChapterGroup() } }

            Button("cancel", role: .cancel) { chapterGroupIndexToRemove = nil }
        } message: {
            Text("removeChapterGroupConfirmation")
        }
        .alert(errorTitle, isPresented: $showingErrorAlert) {
            Button("ok") {
                errorMessage = ""
                errorTitle = ""
            }
        } message: {
            if !errorMessage.isEmpty { Text(errorMessage) }
        }
        .confirmationDialog(
            "deleteManga", isPresented: $showingDeleteConfirmation, titleVisibility: .visible
        ) {
            Button("delete", role: .destructive) { Task { await deleteManga() } }

            Button("cancel", role: .cancel) {}
        } message: {
            Text("deleteMangaConfirmation")
        }
        .navigationBarTitleDisplayMode(.inline)
        .navigationTitle(isCreatingManga ? "createManga" : "editManga")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("cancel") { dismiss() }.disabled(isImportingManga)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(action: { Task { await updateManga() } }) {
                    if isProcessing {
                        ProgressView()
                    } else {
                        Text(isCreatingManga ? "create" : "done")
                    }
                }
                .disabled(isProcessing || isImportingManga)
            }
        }
    }
}
