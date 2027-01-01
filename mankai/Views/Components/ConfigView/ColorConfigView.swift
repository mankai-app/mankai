//
//  ColorConfigView.swift
//  mankai
//
//  Created by Travis XU on 27/9/2026.
//

import Combine
import SwiftUI

struct ColorConfigView<ConfigurableObject: Configurable & ObservableObject>: View {
    @ObservedObject var configurable: ConfigurableObject
    let config: Config

    @State private var showErrorAlert = false
    @State private var errorMessage = ""

    private var supportsOpacity: Bool { config.color?.supportsOpacity ?? false }

    private var selectedColor: Color {
        let storedColor = configurable.getConfig(config.key)?.stringValue.flatMap { Color(hex: $0) }
        let defaultColor = config.defaultValue?.stringValue.flatMap { Color(hex: $0) }
        return storedColor ?? defaultColor ?? .white
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ColorPicker(
                selection: Binding(
                    get: { selectedColor },
                    set: { newValue in
                        guard let hex = newValue.hex(includingAlpha: supportsOpacity) else {
                            return
                        }
                        do {
                            try configurable.setConfig(key: config.key, value: .string(hex))
                        } catch {
                            errorMessage = error.localizedDescription
                            showErrorAlert = true
                        }
                    }), supportsOpacity: supportsOpacity
            ) { config.nameLabel }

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
}
