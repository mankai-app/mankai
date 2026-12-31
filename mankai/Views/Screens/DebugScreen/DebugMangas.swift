//
//  DebugMangas.swift
//  mankai
//
//  Created by Travis XU on 26/6/2025.
//

import SwiftUI

extension DebugMangas {
    private static func chapterText(_ chapter: Chapter?) -> String {
        guard let chapter = chapter else { return String(localized: "nil") }
        if let title = chapter.title {
            return "\(title) (\(String(localized: "id")): \(chapter.id))"
        } else {
            return "\(String(localized: "id")): \(chapter.id)"
        }
    }

    @ViewBuilder static func mangaRow(_ manga: Manga) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("id").font(.caption).foregroundColor(.secondary)
                Text(manga.id).font(.caption)
                Spacer()
                Text("status").font(.caption).foregroundColor(.secondary)
                Text(manga.status.localizedName).font(.caption)
            }

            HStack {
                Text("title").font(.caption).foregroundColor(.secondary)
                Text(manga.title ?? String(localized: "nil")).font(.caption)
                Spacer()
            }

            HStack {
                Text("cover").font(.caption).foregroundColor(.secondary)
                Text(manga.cover ?? String(localized: "nil")).font(.caption).lineLimit(1)
                Spacer()
            }

            HStack {
                Text("authors").font(.caption).foregroundColor(.secondary)
                Text(
                    manga.authors.map { $0.isEmpty ? "[]" : $0.joined(separator: ", ") }
                        ?? String(localized: "nil")
                )
                .font(.caption).lineLimit(1)
                Spacer()
            }

            HStack {
                Text("latestChapter").font(.caption).foregroundColor(.secondary)
                Text(chapterText(manga.latestChapter)).font(.caption).lineLimit(1)
                Spacer()
            }
        }
    }
}

struct DebugMangas: View {
    let mangas: [Manga]
    let plugin: JsPlugin
    var title: String? = nil
    var showsMethodPicker = true

    var body: some View {
        Section(title ?? String(localized: "mangas")) {
            ForEach(mangas) { manga in
                if showsMethodPicker {
                    NavigationLink(destination: DebugMangaMethods(manga: manga, plugin: plugin)) {
                        Self.mangaRow(manga)
                    }
                } else {
                    Self.mangaRow(manga)
                }
            }
        }
    }
}
