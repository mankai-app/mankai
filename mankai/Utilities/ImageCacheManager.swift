//
//  ImageCacheManager.swift
//  mankai
//
//  Created by Travis XU on 6/8/2026.
//

import Foundation
import GRDB

final class ImageCacheManager: @unchecked Sendable {
    @MainActor static let shared = ImageCacheManager(database: DbService.shared.appDb)

    private static let sizeKeys: Set<URLResourceKey> = [
        .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .fileSizeKey
    ]

    private let database: DatabasePool?
    private let cacheDirectory: URL?
    private let requestRegistry = AsyncLoadRegistry<Data>()

    // Serialize cache writes and maintenance while allowing concurrent lookups.
    private let cacheQueue: DispatchQueue
    private let pruningTimer: DispatchSourceTimer

    private init(database: DatabasePool?) {
        self.database = database
        cacheDirectory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent(CacheDirectory.regular)

        let queue = DispatchQueue(label: "com.mankai.image-cache", qos: .utility)
        cacheQueue = queue

        let timer = DispatchSource.makeTimerSource(queue: queue)
        pruningTimer = timer
        timer.schedule(deadline: .now(), repeating: .seconds(180))
        timer.setEventHandler { [weak self] in
            guard let self, let database = self.database, let directory = self.cacheDirectory else {
                return
            }

            let limitRaw = UserDefaults.standard.integer(
                forKey: SettingsKey.diskCacheSizeLimit.rawValue)
            let cacheLimit =
                DiskCacheLimit(rawValue: limitRaw) ?? SettingsDefaults.diskCacheSizeLimit
            let limit = Int64(cacheLimit.rawValue) * 1024 * 1024
            do {
                guard FileManager.default.fileExists(atPath: directory.path) else {
                    _ = try database.write { db in try ImageCacheModel.deleteAll(db) }
                    return
                }

                let size = try database.read(ImageCacheModel.totalSize)
                Logger.cacheWrapper.debug("Disk cache size: \(size) bytes, limit: \(limit) bytes")
                guard size > limit else { return }

                let targetSize = limit / 2
                var currentSize = size
                var lastCandidate: ImageCacheModel?
                var prunedFileCount = 0

                while currentSize > targetSize {
                    let bytesToRemove = currentSize - targetSize
                    let cursorFilter: SQL =
                        if let lastCandidate {
                            "WHERE (lastAccess, path) > (\(lastCandidate.lastAccess), \(lastCandidate.path))"
                        } else { "" }
                    let request: SQLRequest<ImageCacheModel> = """
                        WITH candidates AS (
                            SELECT path, size, lastAccess,
                                SUM(size) OVER (
                                    ORDER BY lastAccess, path ROWS UNBOUNDED PRECEDING
                                ) - size AS bytesBefore
                            FROM \(ImageCacheModel.self)
                            \(cursorFilter)
                        )
                        SELECT path, size, lastAccess
                        FROM candidates
                        WHERE bytesBefore < \(bytesToRemove)
                        ORDER BY lastAccess, path
                        """
                    let entries = try database.read { try request.fetchAll($0) }
                    guard let last = entries.last else { break }
                    lastCandidate = last

                    var removedPaths: [String] = []
                    for entry in entries {
                        do {
                            try FileManager.default.removeItem(
                                at: directory.appendingPathComponent(entry.path))
                            prunedFileCount += 1
                        } catch let error as CocoaError
                            where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile
                        {
                            // The system may have already removed the cached file.
                        } catch {
                            Logger.cacheWrapper.error(
                                "Failed to prune disk cache file", error: error)
                            continue
                        }

                        removedPaths.append(entry.path)
                        currentSize -= entry.size
                    }

                    if !removedPaths.isEmpty {
                        try database.write { db in
                            let batchSize = db.maximumStatementArgumentCount
                            for start in stride(from: 0, to: removedPaths.count, by: batchSize) {
                                let end = min(start + batchSize, removedPaths.count)
                                try ImageCacheModel.deleteAll(db, keys: removedPaths[start..<end])
                            }
                        }
                    }
                }

                Logger.cacheWrapper.debug(
                    "Finished disk cache pruning: removed \(prunedFileCount) files, current size: \(currentSize) bytes"
                )
            } catch { Logger.cacheWrapper.error("Failed to prune disk image cache", error: error) }
        }

        timer.resume()
    }

    deinit { pruningTimer.cancel() }

    func image(for key: String, pluginID: String, load: @escaping @Sendable () async throws -> Data)
        async throws -> Data
    {
        let pluginDirectory = FileUtilities.sha256(of: pluginID)
        let fileName = FileUtilities.sha256(of: key)
        let path = "\(pluginDirectory)/\(fileName)"
        if let data = await cachedImage(at: path) {
            Logger.cacheWrapper.debug("Disk cache hit for image key: \(key)")
            return data
        }

        return try await requestRegistry.value(for: path) { [self] in
            if let data = await cachedImage(at: path) {
                Logger.cacheWrapper.debug("Disk cache hit for image key: \(key)")
                return data
            }

            Logger.cacheWrapper.debug("Disk cache miss for image key: \(key)")
            try Task.checkCancellation()
            let data = try await load()
            await onCacheQueue { [self] in
                guard database != nil, let fileURL = cacheDirectory?.appendingPathComponent(path)
                else { return }

                do {
                    try FileManager.default.createDirectory(
                        at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try data.write(to: fileURL, options: .atomic)

                    let resources = try? fileURL.resourceValues(forKeys: Self.sizeKeys)
                    let allocatedSize =
                        resources?.totalFileAllocatedSize ?? resources?.fileAllocatedSize
                    let size = allocatedSize ?? resources?.fileSize ?? data.count
                    let entry = ImageCacheModel(
                        path: path, size: Int64(size), lastAccess: Date().timeIntervalSince1970)
                    guard updateIndex({ db in try entry.upsert(db) }) else {
                        try FileManager.default.removeItem(at: fileURL)
                        return
                    }

                    Logger.cacheWrapper.debug(
                        "Wrote image to disk cache for key: \(fileURL.lastPathComponent)")
                } catch { Logger.cacheWrapper.error("Failed to cache image on disk", error: error) }
            }
            return data
        }
    }

    func totalCacheSize() async -> Int64 {
        await onCacheQueue { [self] in
            guard let database, let cacheDirectory,
                FileManager.default.fileExists(atPath: cacheDirectory.path)
            else { return 0 }

            do { return try database.read(ImageCacheModel.totalSize) } catch {
                Logger.cacheWrapper.error("Failed to read disk image cache size", error: error)
                return 0
            }
        }
    }

    func clear() async {
        await onCacheQueue { [self] in
            guard let directory = cacheDirectory else { return }

            do {
                let fileManager = FileManager.default
                if fileManager.fileExists(atPath: directory.path) {
                    try fileManager.removeItem(at: directory)
                }

                _ = try database?.write { db in try ImageCacheModel.deleteAll(db) }
            } catch { Logger.cacheWrapper.error("Failed to clear disk image cache", error: error) }
        }
    }

    private func onCacheQueue<Value: Sendable>(_ operation: @escaping @Sendable () -> Value) async
        -> Value
    {
        await withCheckedContinuation { continuation in
            cacheQueue.async { continuation.resume(returning: operation()) }
        }
    }

    private func cachedImage(at path: String) async -> Data? {
        guard let database, let fileURL = cacheDirectory?.appendingPathComponent(path) else {
            return nil
        }

        do {
            let isIndexed = try await database.read { try ImageCacheModel.exists($0, key: path) }
            guard isIndexed else { return nil }
        } catch is CancellationError { return nil } catch {
            Logger.cacheWrapper.error("Failed to look up disk image cache entry", error: error)
            return nil
        }

        let queue = DispatchQueue.global(qos: .userInitiated)
        return await withCheckedContinuation { continuation in
            queue.async { [self] in
                do {
                    let data = try Data(contentsOf: fileURL)
                    let lastAccess = Date().timeIntervalSince1970
                    cacheQueue.async { [self] in
                        updateIndex { db in
                            try ImageCacheModel.filter(key: path)
                                .filter(Column("lastAccess") < lastAccess)
                                .updateAll(db, [Column("lastAccess").set(to: lastAccess)])
                        }
                    }
                    continuation.resume(returning: data)
                    return
                } catch let error as CocoaError {
                    if error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
                        cacheQueue.async { [self] in
                            guard !FileManager.default.fileExists(atPath: fileURL.path) else {
                                return
                            }
                            updateIndex { db in _ = try ImageCacheModel.deleteOne(db, key: path) }
                        }
                    }
                } catch {}
                continuation.resume(returning: nil)
            }
        }
    }

    @discardableResult private func updateIndex(_ updates: (Database) throws -> Void) -> Bool {
        guard let database else { return false }

        do {
            try database.write(updates)
            return true
        } catch {
            Logger.cacheWrapper.error("Failed to update disk image cache index", error: error)
            return false
        }
    }
}
