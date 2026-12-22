//
//  CbzExporter.swift
//  mankai
//
//  Created by Travis XU on 18/12/2026.
//

import Foundation
import ImageIO
import UniformTypeIdentifiers
import ZIPFoundation

struct CbzExporter: Sendable {
    static let shared = CbzExporter()

    private init() {}

    @MainActor func export(
        manga: DetailedManga, chapters: [DownloadedExportChapter],
        progress: @escaping ExportProgressHandler
    ) async throws -> [URL] {
        let fileExtension = Exporter.cbz.rawValue
        let exportRoot = Exporter.temporaryDirectory.appendingPathComponent(
            fileExtension, isDirectory: true)
        let directory = exportRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let seriesTitle = manga.title ?? manga.id

        Logger.cbzExporter.info("Exporting \(chapters.count) chapters as separate CBZ archives")
        let worker = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true)

            let totalEntries = chapters.reduce(chapters.count) { $0 + $1.pages.count }
            var completedEntries = 0
            var urls: [URL] = []

            for (index, item) in chapters.enumerated() {
                try Task.checkCancellation()

                let chapterTitle = item.chapter.title ?? item.chapter.id
                let number = Self.archiveNumber(index + 1, total: chapters.count)
                let filename = FileUtilities.filename(
                    for: "\(number) - \(seriesTitle) - \(chapterTitle)",
                    fileExtension: fileExtension)
                let url = directory.appendingPathComponent(filename)

                let metadata = Self.comicInfo(
                    manga: manga, title: chapterTitle, pageCount: item.pages.count)
                let previousEntries = completedEntries
                try await Self.writeChapter(item.pages, metadata: metadata, to: url) { pageCount in
                    await progress(Double(previousEntries + pageCount) / Double(totalEntries))
                }

                try Task.checkCancellation()
                urls.append(url)
                completedEntries += item.pages.count + 1
                await progress(Double(completedEntries) / Double(totalEntries))
            }

            try Task.checkCancellation()
            return urls
        }

        do {
            let urls = try await withTaskCancellationHandler {
                try await worker.value
            } onCancel: {
                worker.cancel()
            }

            try Task.checkCancellation()
            Logger.cbzExporter.info("Export completed: \(urls.count) CBZ archives")
            return urls
        } catch {
            try? FileUtilities.removeIfPresent(at: directory)
            throw error
        }
    }

    private static func writeChapter(
        _ pages: [ChapterImage], metadata: Data, to url: URL,
        progress: @escaping @Sendable (Int) async -> Void
    ) async throws {
        let archive = try Archive(url: url, accessMode: .create)

        for (index, image) in pages.enumerated() {
            try Task.checkCancellation()
            let data = try await DownloadPlugin.shared.getImage(image)
            try Task.checkCancellation()

            try autoreleasepool {
                let page = try archiveImage(data)
                let number = archiveNumber(index + 1, total: pages.count)
                try Exporter.addData(
                    page.data, path: "\(number).\(page.fileExtension)", to: archive)
            }

            await progress(index + 1)
        }

        try Exporter.addData(
            metadata, path: "ComicInfo.xml", to: archive, compressionMethod: .deflate)
    }

    private static func archiveNumber(_ number: Int, total: Int) -> String {
        let digits = String(number)
        let width = max(3, String(total).count)
        return String(repeating: "0", count: width - digits.count) + digits
    }

    private static func archiveImage(_ data: Data) throws -> (data: Data, fileExtension: String) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
            let identifier = CGImageSourceGetType(source)
        else { throw MankaiErrorCode.pluginDownloadFailedToLoadImage.makeError() }

        // Download references can have extensions that differ from the image bytes.
        if let fileExtension = UTType(identifier as String)?.preferredFilenameExtension,
            ComicArchiveSupport.isImagePath("page.\(fileExtension)")
        {
            return (data, fileExtension)
        }

        // Convert other readable formats to PNG and apply the source orientation.
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
            let width = properties[kCGImagePropertyPixelWidth as String] as? Int,
            let height = properties[kCGImagePropertyPixelHeight as String] as? Int, width > 0,
            height > 0
        else { throw MankaiErrorCode.exportFailedToCreateCbz.makeError() }

        let options: [String: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways as String: true,
            kCGImageSourceCreateThumbnailWithTransform as String: true,
            kCGImageSourceThumbnailMaxPixelSize as String: max(width, height)
        ]

        let png = NSMutableData()
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
            let destination = CGImageDestinationCreateWithData(
                png as CFMutableData, UTType.png.identifier as CFString, 1, nil)
        else { throw MankaiErrorCode.exportFailedToCreateCbz.makeError() }

        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw MankaiErrorCode.exportFailedToCreateCbz.makeError()
        }
        return (png as Data, "png")
    }

    private static func comicInfo(manga: DetailedManga, title: String, pageCount: Int) -> Data {
        let direction: String? =
            switch manga.readingDirection { case .leftToRight: "No" case .rightToLeft:
                "YesAndRightToLeft"
                case .vertical, nil: nil
            }

        let fields: [(String, String?)] = [
            ("Title", title), ("Series", manga.title ?? manga.id), ("Summary", manga.description),
            ("Writer", manga.authors.joined(separator: ", ")), ("PageCount", String(pageCount)),
            ("Manga", direction)
        ]

        let elements = fields.compactMap { name, value -> String? in
            guard let value, !value.isEmpty else { return nil }
            return "  <\(name)>\(escapedXML(value))</\(name)>"
        }

        let xml = """
            <?xml version="1.0" encoding="UTF-8"?>
            <ComicInfo>
            \(elements.joined(separator: "\n"))
            </ComicInfo>
            """
        return Data(xml.utf8)
    }

    private static func escapedXML(_ value: String) -> String {
        var result = ""

        for scalar in value.unicodeScalars {
            switch scalar.value { case 0x26: result += "&amp;" case 0x3C: result += "&lt;"
                case 0x3E: result += "&gt;"
                case 0x9, 0xA, 0xD, 0x20...0xD7FF, 0xE000...0xFFFD, 0x10000...0x10FFFF:
                    result.unicodeScalars.append(scalar)
                default: break  // Omit scalars disallowed by XML 1.0.
            }
        }

        return result
    }
}
