//
//  PluginIconView.swift
//  mankai
//
//  Created by Travis XU on 28/10/2026.
//

import SwiftUI

struct PluginIconView: View {
    private struct IconRequest: Equatable {
        let url: URL
        let pluginID: String
    }

    private let iconRequest: IconRequest?
    private let defaultIcon: PluginIcon
    private let color: Color

    @State private var loadedIcon: (request: IconRequest, image: UIImage)?

    init(type: Plugin.Type) {
        iconRequest = nil
        defaultIcon = type.defaultIcon
        color = type.defaultColor
    }

    init(plugin: Plugin) {
        let source = plugin.underlyingPlugin
        let url = source.icon.flatMap {
            URL.normalizedHTTPURL($0, allowsQuery: true, allowsFragment: true)
        }
        iconRequest = url.map { IconRequest(url: $0, pluginID: source.id) }
        defaultIcon = type(of: source).defaultIcon
        color = plugin.color
    }

    var body: some View {
        Group {
            if let loadedIcon, loadedIcon.request == iconRequest {
                Image(uiImage: loadedIcon.image).renderingMode(.original).resizable().scaledToFill()
            } else {
                defaultIconView
            }
        }
        .frame(width: 28, height: 28).clipShape(RoundedRectangle(cornerRadius: 7)).fixedSize()
        .task(id: iconRequest) { await loadIcon() }
    }

    private func loadIcon() async {
        guard let iconRequest, loadedIcon?.request != iconRequest else { return }

        let url = iconRequest.url
        let data = try? await ImageCacheManager.shared.image(
            for: "plugin-icon:\(url.absoluteString)", pluginID: iconRequest.pluginID
        ) {
            let (data, response) = try await URLSession.shared.data(from: url)

            guard let response = response as? HTTPURLResponse,
                (200...299).contains(response.statusCode)
            else { throw URLError(.badServerResponse) }
            guard UIImage(data: data) != nil else { throw URLError(.cannotDecodeContentData) }

            return data
        }

        guard !Task.isCancelled, let data, let image = UIImage(data: data) else { return }
        loadedIcon = (iconRequest, image)
    }

    private var defaultIconView: some View {
        fallbackImage.foregroundStyle(.white).frame(width: 28, height: 28).background(color)
    }

    @ViewBuilder private var fallbackImage: some View {
        switch defaultIcon { case .system(let name): Image(systemName: name) case .asset(let name):
            Image(name).renderingMode(.original).resizable().scaledToFit()
                .frame(width: 28, height: 28)
            case .text(let text):
                Text(verbatim: text).font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundStyle(.black)
            case .folder(let label): LabeledFolderIcon(label: label, color: color)
        }
    }
}
