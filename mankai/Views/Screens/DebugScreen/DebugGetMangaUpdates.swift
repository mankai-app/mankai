//
//  DebugGetMangaUpdates.swift
//  mankai
//
//  Created by Travis XU on 10/9/2026.
//

import SwiftUI

struct DebugGetMangaUpdates: View {
    let manga: DetailedManga
    let plugin: JsPlugin

    @State var updates: [MangaUpdateResponse]? = nil

    var body: some View {
        Group {
            if !plugin.supports(.mangaUpdates) {
                DebugMethodNotSupported()
            } else if manga.latestChapter == nil {
                ContentUnavailableView {
                    Label {
                        Text("latestChapterRequired")
                    } icon: {
                        Image(systemName: "books.vertical")
                    }
                } description: {
                    Text("latestChapterRequiredDescription")
                }
            } else if let updates = updates {
                List {
                    Section(String(localized: "mangaUpdates")) {
                        ForEach(updates) { update in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text("id").font(.caption).foregroundColor(.secondary)
                                    Text(update.id).font(.caption)
                                    Spacer()
                                    Text("updated").font(.caption).foregroundColor(.secondary)
                                    Text(String(describing: update.updates)).font(.caption)
                                }

                                if let updatedManga = update.manga {
                                    DebugMangas.mangaRow(updatedManga)
                                } else {
                                    HStack {
                                        Text("manga").font(.caption).foregroundColor(.secondary)
                                        Text("nil").font(.caption)
                                        Spacer()
                                    }
                                }

                                if let progress = update.progress {
                                    HStack {
                                        Text(verbatim: "chapterIndex").font(.caption)
                                            .foregroundColor(.secondary)
                                        Text(
                                            progress.chapterIndex.map(String.init)
                                                ?? String(localized: "nil")
                                        )
                                        .font(.caption)
                                        Spacer()
                                        Text(verbatim: "chapterCount").font(.caption)
                                            .foregroundColor(.secondary)
                                        Text(
                                            progress.chapterCount.map(String.init)
                                                ?? String(localized: "nil")
                                        )
                                        .font(.caption)
                                    }
                                }
                            }
                        }
                    }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task {
            guard plugin.supports(.mangaUpdates), let latestChapter = manga.latestChapter else {
                return
            }

            let progress = ProgressService.shared.get(mangaId: manga.id, pluginId: plugin.id)
            updates = try! await plugin.getMangaUpdates([
                MangaUpdateRequest(
                    id: manga.id, latestChapter: latestChapter,
                    progress: progress.map {
                        MangaUpdateRequest.Progress(
                            chapterId: $0.chapterId, chapterTitle: $0.chapterTitle,
                            chapterIndex: $0.chapterIndex, chapterCount: $0.chapterCount)
                    })
            ])
            Logger.jsPlugin.debug("updates: \(updates as Any)")
        }
        .navigationTitle(Text(verbatim: "getMangaUpdates"))
    }
}
