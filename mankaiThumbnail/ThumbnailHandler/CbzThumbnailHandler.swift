//
//  CbzThumbnailHandler.swift
//  mankaiThumbnail
//
//  Created by Travis XU on 16/7/2026.
//

import UIKit
import ZIPFoundation

/// Extracts the cover image of a CBZ comic archive.
final class CbzThumbnailHandler: ThumbnailHandler {
    let supportedExtensions: Set<String> = ["cbz"]

    func coverImage(from url: URL) throws -> UIImage? {
        let archive = try Archive(url: url, accessMode: .read)
        return try ComicArchiveThumbnail.coverImage(
            in: archive.lazy.filter { $0.type == .file }, path: \.path,
            comicInfo: {
                let entry =
                    archive["ComicInfo.xml"]
                    ?? archive.first {
                        $0.type == .file && ComicArchiveThumbnail.isComicInfoPath($0.path)
                    }
                return entry.flatMap { try? Self.entryData(archive: archive, entry: $0) }
            }, extract: { try Self.entryData(archive: archive, entry: $0) })
    }

    // MARK: - Helpers

    private static func entryData(archive: Archive, entry: Entry) throws -> Data {
        var data = Data()
        _ = try archive.extract(entry, consumer: { chunk in data.append(chunk) })
        return data
    }
}
