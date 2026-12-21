//
//  ConfigView.swift
//  mankai
//
//  Created by Travis XU on 27/9/2026.
//

import Combine
import SwiftUI

struct ConfigView<ConfigurableObject: Configurable & ObservableObject>: View {
    @ObservedObject var configurable: ConfigurableObject
    var onPageDisappear: (() -> Void)? = nil

    var body: some View {
        let configs = configurable.configs
        let layout = ConfigLayout(
            configurable: configurable, items: configs, onPageDisappear: onPageDisappear)

        if configs.contains(where: { $0.type == .group }) {
            NavigationLink("configs") { layout.page(title: Text("configs")) }
        } else if !configs.isEmpty {
            Section("configs") { layout }
        }
    }
}

private struct ConfigLayout<ConfigurableObject: Configurable & ObservableObject>: View {
    @ObservedObject var configurable: ConfigurableObject
    let items: [Config]
    let onPageDisappear: (() -> Void)?

    var body: some View {
        let controls = configurable.configs.controls

        ForEach(items.filter { isVisible($0, among: controls) }, id: \.key) { config in
            if let group = config.group {
                Section {
                    ForEach(group.items.filter { isVisible($0, among: controls) }, id: \.key) {
                        row(for: $0)
                    }
                } header: {
                    if !config.name.isEmpty { config.nameLabel }
                } footer: {
                    if let footer = group.footer { Text(footer) }
                }
            } else {
                row(for: config)
            }
        }
    }

    func page(title: Text) -> some View {
        Form { self }.navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .onDisappear { onPageDisappear?() }
    }

    @ViewBuilder private func row(for config: Config) -> some View {
        switch config.type { case .text: TextConfigView(configurable: configurable, config: config)
            case .password: PasswordConfigView(configurable: configurable, config: config)
            case .number: NumberConfigView(configurable: configurable, config: config)
            case .slider: SliderConfigView(configurable: configurable, config: config)
            case .boolean: BooleanConfigView(configurable: configurable, config: config)
            case .select: SelectConfigView(configurable: configurable, config: config)
            case .color: ColorConfigView(configurable: configurable, config: config)
            case .multiSelect: MultiSelectConfigView(configurable: configurable, config: config)
            case .editableList: EditableListConfigView(configurable: configurable, config: config)
            case .group: EmptyView()
            case .page:
                if let page = config.page {
                    NavigationLink {
                        ConfigLayout(
                            configurable: configurable, items: page.items,
                            onPageDisappear: onPageDisappear
                        )
                        .page(title: config.nameLabel)
                    } label: {
                        HStack {
                            pageIcon(page.icon)
                            VStack(alignment: .leading) {
                                config.nameLabel
                                if let description = config.description {
                                    Text(description).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
        }
    }

    @ViewBuilder private func pageIcon(_ icon: Config.PageOptions.Icon?) -> some View {
        if let icon {
            Group {
                switch icon { case .system(let name, let color):
                    Image(systemName: name).resizable().scaledToFit().foregroundStyle(.white)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color(hex: color) ?? .accentColor)
                    case .remote(let url):
                        AsyncImage(url: url) { image in
                            image.resizable().scaledToFill()
                        } placeholder: {
                            Color.clear
                        }
                }
            }
            .frame(width: 28, height: 28).clipShape(RoundedRectangle(cornerRadius: 7))
        }
    }

    private func isVisible(_ config: Config, among configs: [Config]) -> Bool {
        guard let visibility = config.visibility else { return true }
        return visibility.isVisible { key in
            guard let setting = configs.first(where: { $0.key == key && $0.type == .boolean })
            else { return nil }
            return configurable.getConfig(key) as? Bool ?? setting.defaultValue as? Bool ?? false
        }
    }
}

extension Config {
    var nameLabel: Text { Text(LocalizedStringKey(name)) }

    var children: [Config] { group?.items ?? page?.items ?? [] }

    func choiceLabel(_ value: String) -> Text {
        if let label = choices?.names?[value] { return Text(verbatim: label) }
        return Text(LocalizedStringKey(value))
    }

    func choiceName(_ value: String) -> String { choices?.names?[value] ?? value }
}

extension View {
    func configErrorAlert(_ message: Binding<String?>) -> some View {
        alert(
            "failedToSetConfigValue",
            isPresented: Binding(
                get: { message.wrappedValue != nil }, set: { if !$0 { message.wrappedValue = nil } }
            ), presenting: message.wrappedValue
        ) { _ in
            Button("ok") {}
        } message: { error in
            Text(error)
        }
    }
}
