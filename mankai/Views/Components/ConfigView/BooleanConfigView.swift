//
//  BooleanConfigView.swift
//  mankai
//
//  Created by Travis XU on 27/9/2026.
//

import Combine
import SwiftUI

struct BooleanConfigView<ConfigurableObject: Configurable & ObservableObject>: View {
    let configurable: ConfigurableObject
    let config: Config

    @State private var boolValue: Bool = false
    @State private var showErrorAlert = false
    @State private var errorMessage = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: $boolValue) { config.nameLabel }

            if let description = config.description {
                Text(description).font(.caption).foregroundStyle(.secondary)
            }
        }
        .onAppear { updateBoolValue() }
        .onReceive(configurable.objectWillChange) { _ in updateBoolValue() }
        .onChange(of: boolValue, initial: false) { _, newValue in
            do { try configurable.setConfig(key: config.key, value: .boolean(newValue)) } catch {
                errorMessage = error.localizedDescription
                showErrorAlert = true
            }
        }
        .alert("failedToSetConfigValue", isPresented: $showErrorAlert) {
            Button("ok") {}
        } message: {
            Text(errorMessage)
        }
    }

    private func updateBoolValue() {
        let newValue =
            configurable.getConfig(config.key)?.boolValue ?? config.defaultValue?.boolValue ?? false
        if boolValue != newValue { boolValue = newValue }
    }
}
