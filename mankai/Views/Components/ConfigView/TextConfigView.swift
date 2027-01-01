//
//  TextConfigView.swift
//  mankai
//
//  Created by Travis XU on 27/9/2026.
//

import Combine
import SwiftUI
import UIKit

struct TextConfigView<ConfigurableObject: Configurable & ObservableObject>: View {
    let configurable: ConfigurableObject
    let config: Config
    var isSecure = false

    @State private var textValue: String = ""
    @State private var showErrorAlert = false
    @State private var errorMessage = ""

    private var placeholder: String {
        config.text?.placeholder
            ?? (isSecure ? String(localized: "password") : String(localized: "text"))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading) {
                config.nameLabel

                if let description = config.description {
                    Text(description).font(.caption).foregroundStyle(.secondary)
                }
            }

            ConfigTextInput(
                value: Binding(get: { textValue }, set: setTextValue), placeholder: placeholder,
                options: config.text, isSecure: isSecure
            )
            .padding(.horizontal).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.1)))
            .onAppear { updateTextValue() }
            .onReceive(configurable.objectWillChange) { _ in updateTextValue() }
        }
        .alert("failedToSetConfigValue", isPresented: $showErrorAlert) {
            Button("ok") {}
        } message: {
            Text(errorMessage)
        }
    }

    private func updateTextValue() {
        let newValue =
            configurable.getConfig(config.key)?.stringValue ?? config.defaultValue?.stringValue
            ?? ""
        if textValue != newValue { textValue = newValue }
    }

    private func setTextValue(_ value: String) {
        textValue = value
        do { try configurable.setConfig(key: config.key, value: .string(value)) } catch {
            updateTextValue()
            errorMessage = error.localizedDescription
            showErrorAlert = true
        }
    }
}

private struct ConfigTextInput: UIViewRepresentable {
    @Binding var value: String
    let placeholder: String
    let options: Config.TextOptions?
    let isSecure: Bool

    func makeUIView(context: Context) -> UITextField {
        let field = UITextField()
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.delegate = context.coordinator
        field.addTarget(
            context.coordinator, action: #selector(Coordinator.textChanged), for: .editingChanged)
        return field
    }

    func updateUIView(_ field: UITextField, context: Context) {
        context.coordinator.value = $value
        field.placeholder = placeholder
        if field.isSecureTextEntry != isSecure { field.isSecureTextEntry = isSecure }
        field.textContentType = isSecure ? .password : nil
        field.keyboardType =
            options?.keyboardType.flatMap(UIKeyboardType.init(rawValue:)) ?? .default
        field.returnKeyType =
            options?.returnKeyType.flatMap(UIReturnKeyType.init(rawValue:)) ?? .default
        field.autocorrectionType =
            options?.autocorrectionDisabled.map { $0 ? .no : .yes } ?? .default
        switch options?.capitalization { case .words: field.autocapitalizationType = .words
            case .sentences: field.autocapitalizationType = .sentences
            case .characters: field.autocapitalizationType = .allCharacters
            case .some(.none), nil: field.autocapitalizationType = .none
        }
        if field.text != value { field.text = value }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextField, context: Context)
        -> CGSize?
    {
        guard let width = proposal.width else { return nil }
        return CGSize(width: width, height: uiView.intrinsicContentSize.height)
    }

    func makeCoordinator() -> Coordinator { Coordinator(value: $value) }

    @MainActor final class Coordinator: NSObject, UITextFieldDelegate {
        var value: Binding<String>

        init(value: Binding<String>) { self.value = value }

        @objc func textChanged(_ field: UITextField) { value.wrappedValue = field.text ?? "" }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            textField.resignFirstResponder()
            return true
        }
    }
}
