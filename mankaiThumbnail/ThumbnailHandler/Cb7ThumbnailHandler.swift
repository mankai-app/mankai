//
//  Cb7ThumbnailHandler.swift
//  mankaiThumbnail
//
//  Created by Travis XU on 16/12/2026.
//

import SevenZip
import UIKit

/// Extracts the cover image of a CB7 comic archive.
final class Cb7ThumbnailHandler: ThumbnailHandler {
    let supportedExtensions: Set<String> = ["cb7"]

    func coverImage(from url: URL) throws -> UIImage? {
        let archive = try SevenZip.Archive(fileURL: url)
        var seenPaths = Set<String>()
        let entries = archive.entries.filter { !$0.directory && seenPaths.insert($0.path).inserted }

        return try ComicArchiveThumbnail.coverImage(
            in: entries, path: \.path,
            comicInfo: {
                let entry =
                    entries.first { $0.path == "ComicInfo.xml" }
                    ?? entries.first { ComicArchiveThumbnail.isComicInfoPath($0.path) }
                return entry.flatMap { try? archive.extract(entry: $0) }
            }, extract: { try archive.extract(entry: $0) })
    }
}
