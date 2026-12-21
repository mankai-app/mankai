//
//  SliderConfigView.swift
//  mankai
//
//  Created by Travis XU on 27/9/2026.
//

import Combine
import SwiftUI

struct SliderConfigView<ConfigurableObject: Configurable & ObservableObject>: View {
    let configurable: ConfigurableObject
    let config: Config

    @State private var sliderValue: Double = 0
    @State private var showErrorAlert = false
    @State private var errorMessage = ""

    private var range: ClosedRange<Double> {
        let lowerBound = config.number?.min ?? 0
        let upperBound = config.number?.max ?? 1
        guard lowerBound.isFinite, upperBound.isFinite else { return 0...1 }
        if lowerBound < upperBound { return lowerBound...upperBound }
        if upperBound < lowerBound { return upperBound...lowerBound }
        return lowerBound...(lowerBound + 1)
    }

    private var step: Double {
        guard let step = config.number?.step, step.isFinite, step > 0 else { return 1 }
        return step
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                config.nameLabel
                Spacer()
                Text(sliderValue, format: .number).foregroundStyle(.secondary)
            }

            Slider(value: $sliderValue, in: range, step: step).onAppear { updateSliderValue() }
                .onReceive(configurable.objectWillChange) { _ in updateSliderValue() }
                .onChange(of: sliderValue, initial: false) { _, newValue in
                    do { try configurable.setConfig(key: config.key, value: newValue) } catch {
                        errorMessage = error.localizedDescription
                        showErrorAlert = true
                    }
                }

            if let description = config.description {
                Text(description).font(.caption).foregroundStyle(.secondary)
            }
        }
        .alert("failedToSetConfigValue", isPresented: $showErrorAlert) {
            Button("ok") {}
        } message: {
            Text(errorMessage)
        }
    }

    private func updateSliderValue() {
        var newValue: Double
        if let value = configurable.getConfig(config.key) as? Double {
            newValue = value
        } else if let value = configurable.getConfig(config.key) as? Int {
            newValue = Double(value)
        } else if let value = config.defaultValue as? Double {
            newValue = value
        } else if let value = config.defaultValue as? Int {
            newValue = Double(value)
        } else {
            newValue = range.lowerBound
        }

        newValue = min(max(newValue, range.lowerBound), range.upperBound)
        if sliderValue != newValue { sliderValue = newValue }
    }
}
