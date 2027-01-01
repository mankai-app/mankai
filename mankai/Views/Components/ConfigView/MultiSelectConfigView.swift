//
//  MultiSelectConfigView.swift
//  mankai
//
//  Created by Travis XU on 21/12/2026.
//

import Combine
import SwiftUI

struct MultiSelectConfigView<ConfigurableObject: Configurable & ObservableObject>: View {
    @ObservedObject var configurable: ConfigurableObject
    let config: Config

    @State private var errorMessage: String?

    private var choiceValues: [String] { config.choices?.values ?? [] }

    private var selection: Set<String> {
        Set(
            configurable.getConfig(config.key)?.stringArrayValue ?? config.defaultValue?
                .stringArrayValue ?? [])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            LabeledContent {
                Menu {
                    ForEach(choiceValues, id: \.self) { value in
                        Toggle(
                            isOn: Binding(
                                get: { selection.contains(value) },
                                set: { setSelected($0, for: value) })
                        ) { config.choiceLabel(value) }
                        .menuActionDismissBehavior(.disabled)
                    }
                } label: {
                    let selected = selection
                    let selectedNames = choiceValues.filter { selected.contains($0) }
                        .map { config.choiceName($0) }
                    if selectedNames.isEmpty {
                        Text("none")
                    } else {
                        Text(verbatim: ListFormatter.localizedString(byJoining: selectedNames))
                            .lineLimit(1)
                    }
                }
                .disabled(choiceValues.isEmpty)
            } label: {
                config.nameLabel
            }

            if let description = config.description {
                Text(description).font(.caption).foregroundStyle(.secondary)
            }
        }
        .configErrorAlert($errorMessage)
    }

    private func setSelected(_ selected: Bool, for value: String) {
        var updated = selection
        if selected { updated.insert(value) } else { updated.remove(value) }
        do {
            try configurable.setConfig(
                key: config.key, value: .strings(choiceValues.filter { updated.contains($0) }))
        } catch { errorMessage = error.localizedDescription }
    }
}
