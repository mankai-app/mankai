//
//  AppDirPlugin.swift
//  mankai
//
//  Created by Travis XU on 1/7/2025.
//

import Foundation
import GRDB
import SwiftUI

final class AppDirPlugin: ReadWriteFsPlugin {
    static let shared = AppDirPlugin()

    override class func loadPlugins() -> [Plugin] { [shared] }

    override class var defaultColor: Color { .accentColor }

    private init() {
        let fileManager = FileManager.default
        let mangaDir = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first!
            .appendingPathComponent("mangas")

        if !fileManager.fileExists(atPath: mangaDir.path) {
            do {
                try fileManager.createDirectory(at: mangaDir, withIntermediateDirectories: true)
            } catch {
                Logger.appDirPlugin.error("Failed to create directory \(mangaDir.path): \(error)")
            }
        }

        Logger.appDirPlugin.info(
            "AppDirPlugin initialized with PATH: \(mangaDir.path(percentEncoded: false))")

        super.init(url: mangaDir, id: "mankai")
    }

    override var tags: [String] { [String(localized: "builtin"), String(localized: "fs")] }

    override var description: String? { String(localized: "appFsSourceDescription") }

    override var name: String? { String(localized: "appName") }

    override var capabilities: [PluginCapability] { super.capabilities.filter { $0 != .sync } }

    override var color: Color { Self.defaultColor }

    /// Built-in plugin, do nothing
    override func savePlugin(db: Database? = nil, datetime: Date? = nil) throws {}

    /// Built-in plugin, do nothing
    override func deletePlugin(db: Database? = nil) throws {}
}
