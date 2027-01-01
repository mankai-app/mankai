//
//  SelectConfigView.swift
//  mankai
//
//  Created by Travis XU on 27/9/2026.
//

import Combine
import SwiftUI

struct SelectConfigView<ConfigurableObject: Configurable & ObservableObject>: View {
    let configurable: ConfigurableObject
    let config: Config

    @State private var selectedValue: String?
    @State private var showErrorAlert = false
    @State private var errorMessage = ""

    private var choiceValues: [String] { config.choices?.values ?? [] }

    var body: some View {
        Group {
            if selectedValue != nil {
                VStack(alignment: .leading, spacing: 8) {
                    Picker(selection: $selectedValue) {
                        ForEach(choiceValues, id: \.self) { value in
                            config.choiceLabel(value).tag(Optional(value))
                        }
                    } label: {
                        config.nameLabel
                    }
                    .pickerStyle(.menu)
                    .onChange(of: selectedValue, initial: false) { _, newValue in
                        do {
                            if let newValue {
                                try configurable.setConfig(
                                    key: config.key, value: .string(newValue))
                            }
                        } catch {
                            errorMessage = error.localizedDescription
                            showErrorAlert = true
                        }
                    }

                    if let description = config.description {
                        Text(description).font(.caption).foregroundStyle(.secondary)
                    }
                }
            } else {
                Spacer(minLength: 0)
            }
        }
        .onAppear { updateSelectedValue() }
        .onReceive(configurable.objectWillChange) { _ in updateSelectedValue() }
        .alert("failedToSetConfigValue", isPresented: $showErrorAlert) {
            Button("ok") {}
        } message: {
            Text(errorMessage)
        }
    }

    private func updateSelectedValue() {
        let value = configurable.getConfig(config.key)?.stringValue
        let defaultValue = config.defaultValue?.stringValue
        selectedValue =
            value.flatMap { choiceValues.contains($0) ? $0 : nil } ?? defaultValue.flatMap {
                choiceValues.contains($0) ? $0 : nil
            } ?? choiceValues.first
    }
}
