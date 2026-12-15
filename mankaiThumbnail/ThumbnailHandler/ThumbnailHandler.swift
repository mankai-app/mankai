//
//  ThumbnailHandler.swift
//  mankaiThumbnail
//
//  Created by Travis XU on 16/7/2026.
//

import UIKit

protocol ThumbnailHandler: Sendable {
    /// Lowercased file extensions (without a leading dot) this handler supports.
    var supportedExtensions: Set<String> { get }

    /// Returns a cover image for the file at `url`, or `nil` if no cover is available.
    /// - Throws: if the file cannot be read or decoded.
    func coverImage(from url: URL) throws -> UIImage?
}

enum ThumbnailHandlers {
    static let all: [ThumbnailHandler] = [
        CbzThumbnailHandler(), CbrThumbnailHandler(), Cb7ThumbnailHandler(), MmaThumbnailHandler()
    ]

    static func handler(forExtension ext: String) -> ThumbnailHandler? {
        let ext = ext.lowercased()
        return all.first { $0.supportedExtensions.contains(ext) }
    }
}

enum ComicArchiveThumbnail {
    private static let imageExtensions: Set<String> = [
        "jpg", "jpeg", "png", "gif", "bmp", "webp", "tiff", "tif"
    ]

    static func coverImage<Entries: Sequence>(
        in entries: Entries, path: (Entries.Element) -> String, comicInfo: () -> Data?,
        extract: (Entries.Element) throws -> Data
    ) throws -> UIImage? {
        let images = entries.filter { isImagePath(path($0)) }
            .sorted { path($0).localizedStandardCompare(path($1)) == .orderedAscending }
        guard let firstImage = images.first else { return nil }

        let cover =
            comicInfo().flatMap { ComicInfoCoverParser.frontCoverIndex(from: $0) }
            .flatMap { images.indices.contains($0) ? images[$0] : nil } ?? firstImage
        return try UIImage(data: extract(cover))
    }

    static func isComicInfoPath(_ path: String) -> Bool {
        let normalizedPath = path.replacingOccurrences(of: "\\", with: "/")
        return !normalizedPath.contains("__MACOSX/")
            && (normalizedPath as NSString).lastPathComponent
                .caseInsensitiveCompare("ComicInfo.xml") == .orderedSame
    }

    private static func isImagePath(_ path: String) -> Bool {
        let normalizedPath = path.replacingOccurrences(of: "\\", with: "/")
        let name = (normalizedPath as NSString).lastPathComponent
        return !name.hasPrefix(".") && !normalizedPath.contains("__MACOSX/")
            && imageExtensions.contains((name as NSString).pathExtension.lowercased())
    }
}
