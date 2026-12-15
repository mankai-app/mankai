//
//  Cb7Parser.swift
//  mankai
//
//  Created by Travis XU on 16/12/2026.
//

import Foundation
import SevenZip

final class Cb7Parser: Parser {
    /// SevenZip reuses its decompression buffer across reads, so access is serialized.
    private actor CachedArchive {
        let imagePaths: [String]

        private let archive: SevenZip.Archive
        private let entries: [String: SevenZip.Entry]

        init(url: URL) throws {
            let archive = try SevenZip.Archive(fileURL: url)
            let entries = Dictionary(
                archive.entries.lazy.filter { !$0.directory }.map { ($0.path, $0) },
                uniquingKeysWith: { first, _ in first })

            self.archive = archive
            self.entries = entries
            imagePaths = entries.keys.filter(ComicArchiveSupport.isImagePath)
                .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        }

        func read(path: String) throws -> Data {
            guard let entry = entries[path] else {
                throw MankaiErrorCode.browseArchiveEntryNotFound.makeError()
            }
            return try archive.extract(entry: entry)
        }
    }

    private var cached: (key: String, archive: CachedArchive)?
    private let archiveLoadRegistry = AsyncLoadRegistry<CachedArchive>()

    override var id: String { "cb7" }

    override var supportedExtensions: [String] { ["cb7"] }

    override var supportedMimeTypes: [String] {
        ["application/x-cb7", "application/x-7z-compressed"]
    }

    override func parse(file: ParserFile) async throws -> DetailedManga {
        let archive = try await archive(for: file)
        let imagePaths = archive.imagePaths
        guard let firstImage = imagePaths.first else {
            throw MankaiErrorCode.browseArchiveNoImagesFoundInArchive.makeError()
        }

        let info = (try? await archive.read(path: "ComicInfo.xml"))
            .flatMap { ComicInfoParser.parse(data: $0) }
        let coverPath =
            info?.frontCoverIndex.flatMap { imagePaths.indices.contains($0) ? imagePaths[$0] : nil }
            ?? firstImage
        return try ComicArchiveSupport.detailedManga(
            info: info, coverPath: coverPath, imagePaths: imagePaths)
    }

    override func prepareForPresentation(_ manga: DetailedManga, file: ParserFile) -> DetailedManga
    { ComicArchiveSupport.prepareForPresentation(manga, file: file) }

    override func parseChapter(manga: DetailedManga, chapter: Chapter, file: ParserFile)
        async throws -> [String]
    {
        if let pages = ParserChapterMetadata.decode(manga.meta)?.pages(for: chapter.id) {
            return pages
        }
        return try await archive(for: file).imagePaths
    }

    override func parseImage(url: String, file: ParserFile) async throws -> Data {
        let archive = try await archive(for: file)
        return try await archive.read(path: url)
    }

    private func archive(for file: ParserFile) async throws -> CachedArchive {
        if let cached, cached.key == file.cacheKey { return cached.archive }

        return try await archiveLoadRegistry.value(for: file.cacheKey) { @MainActor [self, file] in
            if let cached, cached.key == file.cacheKey { return cached.archive }

            let url = try await file.getUrl()
            let archive =
                try await Task.detached(priority: .utility) { try CachedArchive(url: url) }.value
            cached = (file.cacheKey, archive)
            return archive
        }
    }
}
