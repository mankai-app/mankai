//
//  DebugGetChapter.swift
//  mankai
//
//  Created by Travis XU on 26/6/2025.
//

import SwiftUI

struct DebugGetChapter: View {
    let plugin: JsPlugin
    let manga: DetailedManga
    let chapter: Chapter

    @State private var images: [ChapterImage]?
    @State private var loadError: String?

    var body: some View {
        Group {
            if !plugin.supports(.chapter) {
                DebugMethodNotSupported()
            } else if let images {
                List {
                    Section("urls") {
                        ForEach(images, id: \.identifier) { image in
                            NavigationLink {
                                DebugGetImage(plugin: plugin, image: image)
                            } label: {
                                Text(image.url).lineLimit(1)
                            }
                        }
                    }
                }
            } else if let loadError {
                Text(loadError).padding()
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task {
            guard plugin.supports(.chapter) else { return }
            do {
                images = try await plugin.getChapter(manga: manga, chapter: chapter)
                loadError = nil
                Logger.jsPlugin.debug("urls: \(images?.map(\.url) ?? [])")
            } catch { loadError = error.localizedDescription }
        }
        .navigationTitle(Text(verbatim: "getChapter"))
    }
}
