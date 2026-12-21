//
//  NumberConfigView.swift
//  mankai
//
//  Created by Travis XU on 27/9/2026.
//

import Combine
import SwiftUI

struct NumberConfigView<ConfigurableObject: Configurable & ObservableObject>: View {
    let configurable: ConfigurableObject
    let config: Config

    @State private var numberValue: Double = 0
    @State private var showErrorAlert = false
    @State private var errorMessage = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading) {
                config.nameLabel

                if let description = config.description {
                    Text(description).font(.caption).foregroundStyle(.secondary)
                }
            }

            TextField(
                LocalizedStringKey(config.type.rawValue),
                value: Binding(get: { numberValue }, set: setNumberValue), format: .number
            )
            .textFieldStyle(ConfigTextFieldStyle()).keyboardType(.decimalPad).focused($isFocused)
            .onAppear { updateNumberValue() }
            .onReceive(configurable.objectWillChange) { _ in if !isFocused { updateNumberValue() } }
            .onChange(of: isFocused) { _, focused in if !focused { updateNumberValue() } }
        }
        .alert("failedToSetConfigValue", isPresented: $showErrorAlert) {
            Button("ok") {}
        } message: {
            Text(errorMessage)
        }
    }

    private func updateNumberValue() {
        var newValue: Double = 0
        if let value = configurable.getConfig(config.key) as? Double {
            newValue = value
        } else if let value = configurable.getConfig(config.key) as? Int {
            newValue = Double(value)
        } else if let value = config.defaultValue as? Double {
            newValue = value
        } else if let value = config.defaultValue as? Int {
            newValue = Double(value)
        }

        if numberValue != newValue { numberValue = newValue }
    }

    private func setNumberValue(_ value: Double) {
        guard value.isFinite else { return }
        numberValue = value

        let minValue = config.number?.min ?? -.infinity
        let maxValue = config.number?.max ?? .infinity
        let lowerBound = min(minValue, maxValue)
        let upperBound = max(minValue, maxValue)
        var adjustedValue = value
        if let step = config.number?.step, step.isFinite, step > 0 {
            let origin = lowerBound.isFinite ? lowerBound : 0
            let steppedValue = origin + ((value - origin) / step).rounded() * step
            if steppedValue.isFinite { adjustedValue = steppedValue }
        }
        adjustedValue = min(max(adjustedValue, lowerBound), upperBound)
        guard adjustedValue.isFinite else { return }
        if !isFocused { numberValue = adjustedValue }

        do { try configurable.setConfig(key: config.key, value: adjustedValue) } catch {
            updateNumberValue()
            errorMessage = error.localizedDescription
            showErrorAlert = true
        }
    }
}

private struct ConfigTextFieldStyle: TextFieldStyle {
    func _body(configuration: TextField<Self._Label>) -> some View {
        configuration.padding(.horizontal).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.1)))
    }
}
