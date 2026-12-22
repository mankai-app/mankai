//
//  Exporter.swift
//  mankai
//
//  Created by Travis XU on 3/10/2026.
//

import Foundation
import ZIPFoundation

typealias ExportProgressHandler = @Sendable (Double) async -> Void
typealias DownloadedExportChapter = (chapter: Chapter, pages: [ChapterImage])

enum Exporter: String, CaseIterable, Identifiable, Sendable {
    case mma
    case pdf
    case cbz

    var id: String { rawValue }

    var name: String { rawValue.uppercased() }

    static var temporaryDirectory: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("exports", isDirectory: true)
    }

    static func clearTemporaryFiles() {
        do { try FileUtilities.removeIfPresent(at: temporaryDirectory) } catch {
            Logger.general.error("Failed to clear temporary export files", error: error)
        }
    }

    static func addData(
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

    /// Returns all completed files produced by the selected exporter.
    @MainActor func export(
        manga: DetailedManga, downloadMangaId: String, chapters: ChapterGroups,
        progress: @escaping ExportProgressHandler
    ) async throws -> [URL] {
        try Task.checkCancellation()
        await progress(0)

        let selectedChapters = chapters.flatMap(\.chapters)
        guard !selectedChapters.isEmpty else {
            throw MankaiErrorCode.exportNoChaptersSelected.makeError()
        }
        let selectedIds = Set(selectedChapters.map(\.id))

        let plugin = DownloadPlugin.shared
        let downloadedManga = try await plugin.getDetailedManga(downloadMangaId)
        try Task.checkCancellation()
        guard downloadedManga.id == manga.id else {
            throw MankaiErrorCode.pluginDownloadMangaNotFound.makeError()
        }
        let downloadedChapterIds = Set(
            downloadedManga.chapters.flatMap(\.chapters).filter { $0.locked != true }.map(\.id))
        guard selectedIds.isSubset(of: downloadedChapterIds) else {
            throw MankaiErrorCode.exportChaptersNotDownloaded.makeError()
        }

        var downloadedChapters: [DownloadedExportChapter] = []
        for chapter in selectedChapters {
            try Task.checkCancellation()
            let pages = try await plugin.getChapter(manga: downloadedManga, chapter: chapter)
            downloadedChapters.append((chapter, pages))
        }
        try Task.checkCancellation()

        switch self { case .mma:
            return try await MmaExporter.shared.export(
                manga: manga, chapters: chapters, downloadedManga: downloadedManga,
                downloadedChapters: downloadedChapters, progress: progress)

            case .pdf:
                return try await PdfExporter.shared.export(
                    manga: manga, chapters: downloadedChapters, progress: progress)

            case .cbz:
                return try await CbzExporter.shared.export(
                    manga: manga, chapters: downloadedChapters, progress: progress)
        }
    }
}
