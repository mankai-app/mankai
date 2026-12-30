//
//  AppDirBrowsablePlugin.swift
//  mankai
//
//  Created by Travis XU on 13/7/2026.
//

import Foundation
import GRDB
import SwiftUI

final class AppDirBrowsablePlugin: FsBrowsablePlugin, FileDeletable {
    static let shared = try! AppDirBrowsablePlugin()

    override class func loadPlugins() -> [Plugin] { [shared] }

    override class var typeCapabilities: [PluginTypeCapability] { [] }

    private init() throws {
        let fileManager = FileManager.default
        let mangaDir = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first!

        if !fileManager.fileExists(atPath: mangaDir.path) {
            do {
                try fileManager.createDirectory(at: mangaDir, withIntermediateDirectories: true)
            } catch {
                Logger.appDirBrowsablePlugin.error(
                    "Failed to create directory \(mangaDir.path): \(error)")
            }
        }

        let placeholderName = String(localized: "putMangaFilesHere")
        let placeholderPath = mangaDir.appendingPathComponent(placeholderName)
            .path(percentEncoded: false)
        if !fileManager.fileExists(atPath: placeholderPath),
            !fileManager.createFile(atPath: placeholderPath, contents: nil)
        {
            Logger.appDirBrowsablePlugin.error(
                "Failed to create placeholder file \(placeholderPath)")
        }

        Logger.appDirBrowsablePlugin.info(
            "AppDirBrowsablePlugin initialized with PATH: \(mangaDir.path(percentEncoded: false))")

        try super.init(url: mangaDir, id: "mankai.books", name: nil, shouldSync: false)
    }

    override var name: String? { String(localized: "localDir") }

    override var tags: [String] { super.tags + [String(localized: "builtin")] }

    override class var defaultIcon: PluginIcon { .system("iphone") }

    override class var defaultColor: Color { .accentColor }

    override var color: Color { Self.defaultColor }

    var supportedExtensions: [String] {
        Array(Set(parsers.values.flatMap(\.supportedExtensions))).sorted()
    }

    var importsEntity: Entity {
        Entity(
            path: "imports", displayName: String(localized: "imports"), name: "imports",
            type: .directory)
    }

    var downloadsEntity: Entity {
        Entity(
            path: "dowloads", displayName: String(localized: "downloads"), name: "dowloads",
            type: .directory)
    }

    var exportsEntity: Entity {
        Entity(
            path: "exports", displayName: String(localized: "exports"), name: "exports",
            type: .directory)
    }

    private static let ignoredFolders: Set<String> = ["models"]

    override func getEntities(path: String?) async throws -> [Entity] {
        let entities = try await super.getEntities(path: path)
        guard (path ?? "").isEmpty else { return entities }

        let appFolders = [importsEntity, downloadsEntity, exportsEntity]
        return entities.compactMap { entity in
            guard entity.type == .directory else { return entity }
            if Self.ignoredFolders.contains(entity.path) { return nil }
            if let appFolder = appFolders.first(where: { $0.path == entity.path }) {
                return Entity(
                    path: appFolder.path, displayName: appFolder.displayName, name: appFolder.name,
                    type: appFolder.type, fileSize: entity.fileSize,
                    modificationDate: entity.modificationDate)
            }
            return entity
        }
    }

    /// Validates and copies a file into Imports. Pass `movingSource: true` for a staged download.
    func importFile(from source: URL, movingSource: Bool = false) async throws {
        try Task.checkCancellation()
        let needsScopeAccess = source.startAccessingSecurityScopedResource()
        defer { if needsScopeAccess { source.stopAccessingSecurityScopedResource() } }

        guard let parser = parser(forExtension: source.pathExtension.lowercased()) else {
            throw MankaiErrorCode.browseFilesystemParserNotFound.makeError()
        }
        guard try source.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw MankaiErrorCode.browseFilesystemInvalidMangaMeta.makeError()
        }

        let file = FsParserFile(cacheKey: UUID().uuidString, url: source)
        _ = try await parser.parse(file: file)
        try Task.checkCancellation()

        if movingSource {
            let directory = try session.sourceURL(for: importsEntity.path)
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true)
            try moveFile(from: source, into: directory, named: source.lastPathComponent)
        } else {
            try await copyFile(from: source, into: importsEntity.path)
        }
    }

    /// Downloads and validates a file before moving it into Imports.
    func downloadImport(from remoteURL: URL) async throws {
        let (download, response) = try await URLSession.shared.download(from: remoteURL)
        defer { try? FileUtilities.removeIfPresent(at: download) }
        try Task.checkCancellation()

        guard let response = response as? HTTPURLResponse, (200...299).contains(response.statusCode)
        else { throw URLError(.badServerResponse) }

        let names = [
            response.suggestedFilename, response.url?.lastPathComponent, remoteURL.lastPathComponent
        ]
        .compactMap { $0 }.filter { !$0.isEmpty }
        let fileName: String
        if let name = names.first(where: {
            parser(forExtension: ($0 as NSString).pathExtension.lowercased()) != nil
        }) {
            let originalName = name as NSString
            fileName = FileUtilities.filename(
                for: originalName.deletingPathExtension, fileExtension: originalName.pathExtension)
        } else if let mimeType = response.mimeType,
            let parser = parsers.values.first(where: { $0.supportedMimeTypes.contains(mimeType) }),
            let ext = parser.supportedExtensions.first
        {
            let stem = names.first.map { ($0 as NSString).deletingPathExtension } ?? "Download"
            fileName = FileUtilities.filename(for: stem, fileExtension: ext)
        } else {
            fileName = FileUtilities.sanitizedStem(names.first ?? "Download")
        }

        let name = fileName.hasPrefix(".") ? "_\(fileName)" : fileName
        let fileManager = FileManager.default
        let stagingDirectory = temporaryDirectory.appendingPathComponent(
            UUID().uuidString, isDirectory: true)
        try fileManager.createDirectory(at: stagingDirectory, withIntermediateDirectories: false)
        defer { try? FileUtilities.removeIfPresent(at: stagingDirectory) }

        let stagedFile = stagingDirectory.appendingPathComponent(name, isDirectory: false)
        try fileManager.moveItem(at: download, to: stagedFile)
        try await importFile(from: stagedFile, movingSource: true)
    }

    func saveExport(from source: URL) async throws {
        // The browser skips dotfiles.
        let name = source.lastPathComponent
        try await copyFile(
            from: source, into: exportsEntity.path, named: name.hasPrefix(".") ? "_\(name)" : name)
    }

    func saveDownload(from source: URL, named fileName: String) async throws -> URL {
        let originalName = fileName as NSString
        let fileExtension = originalName.pathExtension
        let sanitizedName =
            fileExtension.isEmpty
            ? FileUtilities.sanitizedStem(fileName)
            : FileUtilities.filename(
                for: originalName.deletingPathExtension, fileExtension: fileExtension)

        return try await copyFile(from: source, into: downloadsEntity.path, named: sanitizedName)
    }

    @discardableResult private func copyFile(
        from source: URL, into path: String, named name: String? = nil
    ) async throws -> URL {
        try Task.checkCancellation()

        let directory = try session.sourceURL(for: path)
        let temporaryURL = directory.appendingPathComponent(".\(UUID().uuidString).partial")
        let fileManager = FileManager.default
        defer { try? fileManager.removeItem(at: temporaryURL) }

        let copyTask = Task.detached(priority: .utility) {
            try Task.checkCancellation()
            let fileManager = FileManager.default
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            try fileManager.copyItem(at: source, to: temporaryURL)
        }
        try await withTaskCancellationHandler {
            try await copyTask.value
        } onCancel: {
            copyTask.cancel()
        }
        try Task.checkCancellation()

        return try moveFile(
            from: temporaryURL, into: directory, named: name ?? source.lastPathComponent)
    }

    @discardableResult private func moveFile(
        from source: URL, into directory: URL, named name: String
    ) throws -> URL {
        let fileManager = FileManager.default
        let proposedURL = directory.appendingPathComponent(name, isDirectory: false)
        var existingNames = Set(try fileManager.contentsOfDirectory(atPath: directory.path))

        while true {
            let fileName = FileUtilities.uniqueFileName(
                for: proposedURL, existingNames: existingNames)
            let destination = directory.appendingPathComponent(fileName, isDirectory: false)
            do {
                try fileManager.moveItem(at: source, to: destination)
                objectWillChange.send()
                return destination
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
                existingNames.insert(fileName)
            }
        }
    }

    func deleteFile(path: String) async throws {
        guard !path.isEmpty else {
            throw MankaiErrorCode.browseFilesystemInvalidMangaMeta.makeError()
        }

        let fileURL = try session.sourceURL(for: path)
        let rootPath = url.resolvingSymlinksInPath().path(percentEncoded: false)
        let rootPrefix = rootPath.hasSuffix("/") ? rootPath : "\(rootPath)/"
        let resourceValues = try fileURL.resourceValues(forKeys: [.isRegularFileKey])
        guard fileURL.resolvingSymlinksInPath().path(percentEncoded: false).hasPrefix(rootPrefix),
            resourceValues.isRegularFile == true
        else { throw MankaiErrorCode.browseFilesystemInvalidMangaMeta.makeError() }

        try FileManager.default.removeItem(at: fileURL)
        defer { objectWillChange.send() }
        try invalidateCachedManga(path: path)
    }

    /// Built-in plugin, do nothing
    override func savePlugin(db: Database? = nil, datetime: Date? = nil) throws {}

    /// Built-in plugin, do nothing
    override func deletePlugin(db: Database? = nil) throws {}
}
