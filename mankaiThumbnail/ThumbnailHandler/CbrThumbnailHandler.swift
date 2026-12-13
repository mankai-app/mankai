//
//  CbrThumbnailHandler.swift
//  mankaiThumbnail
//
//  Created by Travis XU on 1/8/2026.
//

import UIKit
import Unrar

/// Extracts the cover image of a CBR comic archive.
final class CbrThumbnailHandler: ThumbnailHandler {
    let supportedExtensions: Set<String> = ["cbr"]

    func coverImage(from url: URL) throws -> UIImage? {
        let archive = try Unrar.Archive(fileURL: url)
        var seenFilenames = Set<String>()
        let entries = try archive.entries().filter { seenFilenames.insert($0.fileName).inserted }

        return try ComicArchiveThumbnail.coverImage(
            in: entries, path: \.fileName,
            comicInfo: {
                let entry =
                    entries.first { $0.fileName == "ComicInfo.xml" }
                    ?? entries.first { ComicArchiveThumbnail.isComicInfoPath($0.fileName) }
                return entry.flatMap { try? archive.extract($0) }
            }, extract: { try archive.extract($0) })
    }
}
