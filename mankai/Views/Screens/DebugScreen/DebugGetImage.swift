//
//  DebugGetImage.swift
//  mankai
//
//  Created by Travis XU on 26/6/2025.
//

import SwiftUI

struct DebugGetImage: View {
    let plugin: JsPlugin
    let image: ChapterImage

    @State var imageData: Data? = nil

    var body: some View {
        Group {
            if !plugin.supports(.image) {
                DebugMethodNotSupported()
            } else if let imageData = imageData {
                List {
                    if let uiImage = UIImage(data: imageData) {
                        Section("image") {
                            VStack {
                                Image(uiImage: uiImage).resizable().aspectRatio(contentMode: .fit)
                            }
                            .frame(maxWidth: .infinity)
                        }

                        Section("details") {
                            HStack {
                                Text("imageSize")
                                Spacer()
                                Text(
                                    String.localizedStringWithFormat(
                                        String(localized: "byteCountFormat"), imageData.count)
                                )
                                .foregroundColor(.secondary)
                            }
                            HStack {
                                Text("url")
                                Spacer()
                                Text(image.url).foregroundColor(.secondary).lineLimit(1)
                            }
                        }
                    } else {
                        Section("error") {
                            VStack {
                                Text("failedToLoadImage").font(.headline)
                                Text(
                                    String.localizedStringWithFormat(
                                        String(localized: "dataSizeMessageFormat"), imageData.count)
                                )
                                .font(.caption).foregroundColor(.secondary)
                            }
                            .frame(maxWidth: .infinity).padding()
                        }
                    }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task {
            guard plugin.supports(.image) else { return }
            imageData = try! await plugin.getImage(image)
            Logger.jsPlugin.debug("imageData count: \(imageData?.count ?? 0)")
        }
        .navigationTitle(Text(verbatim: "getImage"))
    }
}
