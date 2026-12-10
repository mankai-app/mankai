//
//  PluginIconView.swift
//  mankai
//
//  Created by Travis XU on 28/10/2026.
//

import SwiftUI

struct PluginIconView: View {
    private let icon: String?
    private let defaultIcon: PluginIcon
    private let color: Color

    init(type: Plugin.Type) {
        icon = nil
        defaultIcon = type.defaultIcon
        color = type.defaultColor
    }

    init(plugin: Plugin) {
        let source = plugin.underlyingPlugin
        icon = source.icon
        defaultIcon = type(of: source).defaultIcon
        color = plugin.color
    }

    private var iconURL: URL? {
        icon.flatMap { URL.normalizedHTTPURL($0, allowsQuery: true, allowsFragment: true) }
    }

    var body: some View {
        Group {
            if let url = iconURL {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.renderingMode(.original).resizable().scaledToFill()
                    } else {
                        defaultIconView
                    }
                }
            } else {
                defaultIconView
            }
        }
        .frame(width: 28, height: 28).clipShape(RoundedRectangle(cornerRadius: 7)).fixedSize()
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
