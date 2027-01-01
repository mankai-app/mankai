//
//  DebugGetList.swift
//  mankai
//
//  Created by Travis XU on 25/6/2025.
//

import SwiftUI

struct DebugGetList: View {
    let plugin: JsPlugin

    @State var mangas: [Manga]?

    var body: some View {
        Group {
            if !plugin.supports(.list) {
                DebugMethodNotSupported()
            } else if let mangas = mangas {
                List { DebugMangas(mangas: mangas, plugin: plugin) }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task {
            guard plugin.supports(.list) else { return }
            mangas = try! await plugin.getList(page: 1, filters: [])
            Logger.jsPlugin.debug("mangas: \(mangas ?? [])")
        }
        .navigationTitle(Text(verbatim: "getList"))
    }
}
