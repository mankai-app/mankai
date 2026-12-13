//
//  MmaExporter.swift
//  mankai
//
//  Created by Travis XU on 3/10/2026.
//

import Foundation
import ZIPFoundation

struct MmaExporter: Sendable {
    static let shared = MmaExporter()

    private let id = "mma"

    private init() {}

    private struct Content: Sendable {
        let manga: DetailedManga
        let pages: [String: [String]]
        let cover: String?
    }

    @MainActor func export(
        manga: DetailedManga, chapters: ChapterGroups, downloadedManga: DetailedManga,
        downloadedChapters: [DownloadedExportChapter], progress: @escaping ExportProgressHandler
    ) async throws -> [URL] {
        let pages = Dictionary(
            uniqueKeysWithValues: downloadedChapters.map { ($0.chapter.id, $0.pages) })
        let content = makeContent(
            manga: manga, chapters: chapters, downloadedManga: downloadedManga, pages: pages)

        let exportRoot = Exporter.temporaryDirectory.appendingPathComponent(id, isDirectory: true)
        let directory = exportRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let url = directory.appendingPathComponent(
            FileUtilities.filename(for: manga.title ?? manga.id, fileExtension: id))

        Logger.mmaExporter.info("Exporting \(downloadedChapters.count) chapters as MMA")
        let worker = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true)
            try await self.writeArchive(content, to: url, progress: progress)
            try Task.checkCancellation()
        }

        do {
            try await withTaskCancellationHandler {
                try await worker.value
            } onCancel: {
                worker.cancel()
            }
            try Task.checkCancellation()
            Logger.mmaExporter.info("Export completed: \(url.lastPathComponent)")
            return [url]
        } catch {
            try? FileUtilities.removeIfPresent(at: directory)
            throw error
        }
    }

    private func writeArchive(
        _ content: Content, to url: URL, progress: @escaping ExportProgressHandler
    ) async throws {
        try Task.checkCancellation()
        let archive = try Archive(url: url, accessMode: .create)
        let covers = Set(
            [content.cover].compactMap { $0 }
                + (content.manga.localizations?.values.compactMap(\.cover) ?? [])
        )
        .sorted()
        let totalFiles = content.pages.values.reduce(0) { $0 + $1.count } + covers.count + 1
        var completedFiles = 0
        var coverPaths: [String: String] = [:]

        for (index, cover) in covers.enumerated() {
            let data: Data?
            do { data = try await loadImage(cover) } catch is CancellationError {
                throw CancellationError()
            } catch {
                try Task.checkCancellation()
                Logger.mmaExporter.warning("Failed to load downloaded cover: \(error)")
                data = nil
            }
            if let data {
                let path = "covers/\(index + 1).\(imageExtension(for: cover))"
                try addData(data, path: path, to: archive)
                coverPaths[cover] = path
            }
            completedFiles += 1
            await progress(Double(completedFiles) / Double(totalFiles))
        }

        var exportManga = content.manga
        exportManga.cover = content.cover.flatMap { coverPaths[$0] }
        exportManga.localizations = exportManga.localizations?
            .mapValues { localization in
                var localization = localization
                localization.cover = localization.cover.flatMap { coverPaths[$0] }
                return localization
            }
        let encodedManga = try JSONEncoder().encode(exportManga)
        guard var metadata = try JSONSerialization.jsonObject(with: encodedManga) as? [String: Any],
            var groups = metadata["chapters"] as? [[String: Any]]
        else { throw MankaiErrorCode.exportInvalidSelection.makeError() }

        var firstPagePath: String?
        for (groupIndex, group) in content.manga.chapters.enumerated() {
            guard var chapters = groups[groupIndex]["chapters"] as? [[String: Any]] else {
                throw MankaiErrorCode.exportInvalidSelection.makeError()
            }
            for (chapterIndex, chapter) in group.chapters.enumerated() {
                guard let pages = content.pages[chapter.id] else {
                    throw MankaiErrorCode.exportChaptersNotDownloaded.makeError()
                }

                var imagePaths: [String] = []
                for (pageIndex, page) in pages.enumerated() {
                    // Numeric paths keep source IDs and URLs out of archive filenames.
                    let path =
                        "images/\(groupIndex + 1)/\(chapterIndex + 1)/\(pageIndex + 1).\(imageExtension(for: page))"
                    let data = try await loadImage(page)
                    try addData(data, path: path, to: archive)
                    imagePaths.append(path)
                    if firstPagePath == nil { firstPagePath = path }
                    completedFiles += 1
                    await progress(Double(completedFiles) / Double(totalFiles))
                }

                chapters[chapterIndex]["images"] = imagePaths
            }

            groups[groupIndex]["chapters"] = chapters
        }

        metadata["chapters"] = groups
        if metadata["cover"] == nil { metadata["cover"] = firstPagePath }
        let data = try JSONSerialization.data(
            withJSONObject: metadata, options: [.prettyPrinted, .sortedKeys])
        try Task.checkCancellation()
        try addData(data, path: "metadata.json", to: archive, compressionMethod: .deflate)
        try Task.checkCancellation()
        await progress(1)
    }

    /// Loads only the current page through the download plugin.
    private func loadImage(_ path: String) async throws -> Data {
        try Task.checkCancellation()
        let data = try await DownloadPlugin.shared.getImage(path)
        try Task.checkCancellation()
        return data
    }

    private func addData(
        _ data: Data, path: String, to archive: Archive,
        compressionMethod: CompressionMethod = .none
    ) throws {
        try Task.checkCancellation()
        try archive.addEntry(
            with: path, type: .file, uncompressedSize: Int64(data.count),
            compressionMethod: compressionMethod
        ) { position, size in
            try Task.checkCancellation()
            let start = Int(position)
            return data.subdata(in: start..<min(start + size, data.count))
        }
    }

    private func imageExtension(for path: String) -> String {
        let ext = URL(string: path)?.pathExtension.lowercased() ?? ""
        let allowedCharacters = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789")
        return !ext.isEmpty && ext.unicodeScalars.allSatisfy(allowedCharacters.contains)
            ? ext : "img"
    }

    private func makeContent(
        manga: DetailedManga, chapters: ChapterGroups, downloadedManga: DetailedManga,
        pages: [String: [String]]
    ) -> Content {
        var exportManga = manga
        exportManga.chapters = chapters.filter { !$0.chapters.isEmpty }
            .map { group in
                var group = group
                group.chapters = group.chapters.map { chapter in
                    var chapter = chapter
                    chapter.locked = nil
                    return chapter
                }
                return group
            }
        let exportedChapters = exportManga.chapters.flatMap(\.chapters)
        exportManga.latestChapter =
            exportedChapters.first(where: { $0.id == manga.latestChapter?.id })
            ?? exportedChapters.last
        exportManga.cover = nil
        exportManga.meta = nil
        exportManga.editable = nil
        for (language, original) in exportManga.localizations ?? [:] {
            var localization = original
            localization.cover = downloadedManga.localizations?[language]?.cover
            localization.meta = nil
            if let latestChapter = localization.latestChapter, pages[latestChapter.id] == nil {
                localization.latestChapter = nil
            }
            localization.latestChapter?.locked = nil
            exportManga.localizations?[language] = localization
        }

        return Content(manga: exportManga, pages: pages, cover: downloadedManga.cover)
    }

}
