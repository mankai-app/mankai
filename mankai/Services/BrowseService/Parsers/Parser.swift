//
//  Parser.swift
//  mankai
//
//  Created by Travis XU on 14/7/2026.
//

import Foundation
import ImageIO

/// Page references discovered while parsing a file, persisted with the cached manga.
///
/// Keeping these references in `DetailedManga.meta` lets `parseChapter` avoid inspecting the source file again.
struct ParserChapterMetadata: Codable, Sendable {
    let chapters: [String: [String]]

    init(chapters: [String: [String]]) { self.chapters = chapters }

    init(chapterId: String, pages: [String]) { chapters = [chapterId: pages] }

    func pages(for chapterId: String) -> [String]? {
        guard let pages = chapters[chapterId], !pages.isEmpty else { return nil }
        return pages
    }

    func encoded() throws -> String {
        let data = try JSONEncoder().encode(self)
        return String(decoding: data, as: UTF8.self)
    }

    static func decode(_ value: String?) -> Self? {
        guard let value, let data = value.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }
}

/// Reports a fraction between 0 and 1, or `nil` when progress is unavailable.
/// Callbacks run on the context performing the file operation.
typealias ParserFileProgress = @Sendable (Double?) -> Void

/// A backend-neutral file supplied to a parser.
///
/// `cacheKey` must identify the current content.
/// Callers should provide a new key whenever the content changes so parsers can safely reuse derived state.
protocol ParserFile: Sendable {
    var cacheKey: String { get }
    var fileName: String { get }

    func getContent(progress: ParserFileProgress?) async throws -> Data
    func getUrl(progress: ParserFileProgress?) async throws -> URL
}

extension ParserFile {
    func getContent() async throws -> Data { try await getContent(progress: nil) }

    func getUrl() async throws -> URL { try await getUrl(progress: nil) }
}

@MainActor class Parser {
    init() {}

    /// The unique identifier for this parser.
    var id: String { fatalError("Not Implemented") }

    /// The file extensions supported by this parser.
    var supportedExtensions: [String] { fatalError("Not Implemented") }

    /// The MIME types supported by this parser.
    var supportedMimeTypes: [String] { fatalError("Not Implemented") }

    /// Parses the supplied file and returns a DetailedManga object.
    ///
    /// Note: The caller will override the `id` to "\(parserId)://\(hash):\(relativeURL)".
    /// Use `meta` to store additional metadata about the parsed manga.
    /// - Parameters:
    ///   - file: The backend-neutral manga file.
    /// - Returns: A DetailedManga object.
    /// - Throws: An error if the request fails.
    func parse(file _: ParserFile) async throws -> DetailedManga { fatalError("Not Implemented") }

    /// Applies file-dependent presentation metadata to a route-neutral cached manga.
    ///
    /// Parsers whose fallback metadata depends on the current filename can override this hook without storing that value in the shared cache.
    func prepareForPresentation(_ manga: DetailedManga, file _: ParserFile) -> DetailedManga {
        manga
    }

    /// Retrieves the list of image URLs for a specific chapter.
    /// - Parameters:
    ///   - manga: The manga containing the chapter.
    ///   - chapter: The chapter to retrieve images for.
    ///   - file: The backend-neutral manga file.
    /// - Returns: A list of image URLs.
    /// - Throws: An error if the request fails.
    func parseChapter(manga _: DetailedManga, chapter _: Chapter, file _: ParserFile) async throws
        -> [String]
    { fatalError("Not Implemented") }

    /// Retrieves image data from a URL.
    /// - Parameters:
    ///   - url: The URL of the image.
    ///   - file: The backend-neutral manga file.
    /// - Returns: The image data.
    /// - Throws: An error if the request fails.
    func parseImage(url _: String, file _: ParserFile) async throws -> Data {
        fatalError("Not Implemented")
    }
}

extension Parser {
    func readChapterImages(manga: DetailedManga, chapter: Chapter, file: ParserFile) async throws
        -> [Data]
    {
        let pages = try await parseChapter(manga: manga, chapter: chapter, file: file)
        guard !pages.isEmpty else {
            throw MankaiErrorCode.browseArchiveNoImagesFoundInArchive.makeError()
        }

        var images: [Data] = []
        for page in pages { images.append(try await readValidatedImage(url: page, file: file)) }
        return images
    }

    func readValidatedImage(url: String, file: ParserFile) async throws -> Data {
        let data = try await parseImage(url: url, file: file)
        guard let image = CGImageSourceCreateWithData(data as CFData, nil),
            CGImageSourceGetCount(image) > 0, CGImageSourceGetStatus(image) == .statusComplete
        else { throw MankaiErrorCode.downloadInvalidImage.makeError() }
        return data
    }
}
