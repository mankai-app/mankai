//
//  DummyPlugin.swift
//  mankai
//
//  Created by Travis XU on 16/2/2026.
//

import Foundation
import GRDB

final class DummyPlugin: Plugin {
    private let _id: String

    override var id: String { _id }

    override var capabilities: [PluginCapability] { [.sync] }

    init(_ id: String) { _id = id }

    /// DummyPlugin cannot be saved
    override func savePlugin(db: Database? = nil, datetime: Date? = nil) throws {}

    override func deletePlugin(db: Database? = nil) throws {}

    override func isOnline() async throws -> Bool {
        throw MankaiErrorCode.pluginDummyCannotBeUsed.makeError()
    }

    override func getSuggestions(_: String) async throws -> [String] {
        throw MankaiErrorCode.pluginDummyCannotBeUsed.makeError()
    }

    override func search(
        _: String, page _: UInt, genre _: SourceGenre, status _: SourceStatusFilter?,
        isAuthor _: Bool, sortBy _: SourceSort
    ) async throws -> [Manga] { throw MankaiErrorCode.pluginDummyCannotBeUsed.makeError() }

    override func getList(
        page _: UInt, genre _: SourceGenre, status _: SourceStatusFilter?, sortBy _: SourceSort
    ) async throws -> [Manga] { throw MankaiErrorCode.pluginDummyCannotBeUsed.makeError() }

    override func getMangas(_: [String]) async throws -> [Manga] {
        throw MankaiErrorCode.pluginDummyCannotBeUsed.makeError()
    }

    override func getDetailedManga(_: String) async throws -> DetailedManga {
        throw MankaiErrorCode.pluginDummyCannotBeUsed.makeError()
    }

    override func getChapter(manga _: DetailedManga, chapter _: Chapter) async throws
        -> [ChapterImage]
    { throw MankaiErrorCode.pluginDummyCannotBeUsed.makeError() }

    override func getImage(_: ChapterImage) async throws -> Data {
        throw MankaiErrorCode.pluginDummyCannotBeUsed.makeError()
    }
}
