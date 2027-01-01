//
//  Manga.swift
//  mankai
//
//  Created by Travis XU on 21/6/2025.
//

import Foundation
import ReerCodable

enum Genre: String, Codable, CaseIterable {
    case action
    case romance
    case yuri
    case boysLove
    case otokonoko
    case schoolLife
    case adventure
    case harem
    case speculativeFiction
    case war
    case suspense
    case fanFiction
    case comedy
    case magic
    case horror
    case historical
    case sports
    case mature
    case mecha
}

@Codable enum Status: Int, CaseIterable {
    case unknown = 0
    case onGoing = 1
    case completed = 2

    var localizedName: String {
        switch self { case .unknown: String(localized: "unknown") case .onGoing:
            String(localized: "onGoing")
            case .completed: String(localized: "mangaCompleted")
        }
    }
}

struct Chapter: Codable, Equatable {
    var id: String
    var title: String?
    var locked: Bool?
    var localizations: [String: ChapterLocalization]?

    func localized(for language: String?) -> Chapter {
        var chapter = self
        if let title = localizations?.localization(for: language)?.title { chapter.title = title }
        chapter.title = chapter.title?.pluginLocalized.localizedChapterLabel
        return chapter
    }
}

struct ChapterLocalization: Codable, Equatable { var title: String? }

struct ChapterImage: Codable, Equatable, Sendable {
    var url: String
    /// Identifies the image within its plugin, including for cache lookups.
    var id: String?
    var meta: String?

    var identifier: String { id ?? url }
}

/// Optional field overrides by language tag. Manga IDs remain language-independent.
struct MangaLocalization: Codable, Equatable {
    var title: String?
    var cover: String?
    var status: Status?
    var latestChapter: Chapter?
    var authors: [String]?
    var meta: String?
}

struct MangaUpdateRequest: Codable, Equatable {
    struct Progress: Codable, Equatable {
        var chapterId: String
        var chapterTitle: String?
        var chapterIndex: Int
        var chapterCount: Int
    }

    var id: String
    var latestChapter: Chapter
    var progress: Progress?
}

struct MangaUpdateResponse: Codable, Identifiable, Equatable {
    struct Progress: Codable, Equatable {
        var chapterIndex: Int?
        var chapterCount: Int?
    }

    var id: String
    var updates: Bool
    var manga: Manga?
    var progress: Progress?
}

@Codable struct Manga: Identifiable, Equatable {
    var id: String
    var title: String?
    var cover: String?
    var status: Status?
    var latestChapter: Chapter?
    var authors: [String]?

    var meta: String?
    var localizations: [String: MangaLocalization]?

    func localized(for language: String?) -> Manga {
        var manga = self
        if let overrides = localizations?.localization(for: language) {
            manga.title = overrides.title ?? title
            manga.cover = overrides.cover ?? cover
            manga.status = overrides.status ?? status
            manga.latestChapter = overrides.latestChapter ?? latestChapter
            manga.authors = overrides.authors ?? authors
            manga.meta = overrides.meta ?? meta
        }
        manga.title = manga.title?.pluginLocalized
        manga.authors = manga.authors?.map(\.pluginLocalized)
        manga.latestChapter = manga.latestChapter?.localized(for: language)
        return manga
    }

    init?(from any: Any) {
        guard let dict = any as? [String: Any], let decoded = try? Self.decoded(from: dict) else {
            return nil
        }
        self = decoded
    }
}

extension Dictionary where Key == String {
    /// Tries the exact language tag, then removes subtags: zh-Hant-TW, zh-Hant, zh.
    func localization(for language: String?) -> Value? {
        guard var language else { return nil }
        while !language.isEmpty {
            if let localization = self[language] { return localization }
            guard let separator = language.lastIndex(of: "-") else { return nil }
            language = String(language[..<separator])
        }
        return nil
    }
}
