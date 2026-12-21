//
//  Configurable.swift
//  mankai
//
//  Created by Travis XU on 27/9/2026.
//

import Foundation
import ReerCodable

struct ConfigLocalization: Codable {
    var name: String?
    var description: String?
    var placeholder: String?
    var footer: String?
    /// Translated labels keyed by the original option value.
    var choices: [String: String]?
}

@Codable struct Config {
    enum `Type`: String, Codable {
        case text, password, number, slider, boolean, select, color
        case multiSelect, editableList
        case group, page

        func parseValue(_ stringValue: String) -> Any {
            let trimmed = stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            switch self { case .boolean: return trimmed.lowercased() == "true" || trimmed == "1"
                case .number, .slider:
                    if let intValue = Int(trimmed) { return intValue }
                    return Double(trimmed) ?? trimmed
                case .multiSelect, .editableList:
                    return (try? JSONDecoder().decode([String].self, from: Data(trimmed.utf8)))
                        ?? (trimmed.isEmpty ? [] : [trimmed])
                case .text, .password, .select, .color: return trimmed
                case .group, .page: return NSNull()
            }
        }
    }

    struct ChoiceOptions: Codable {
        var values: [String]
        var names: [String: String]?
    }

    struct NumberOptions: Codable {
        var min: Double?
        var max: Double?
        var step: Double?
    }

    struct ColorOptions: Codable { var supportsOpacity: Bool? }

    struct TextOptions: Codable {
        enum Capitalization: String, Codable { case none, words, sentences, characters }

        var placeholder: String?
        var capitalization: Capitalization?
        var autocorrectionDisabled: Bool?
        /// Raw values of UIKeyboardType and UIReturnKeyType.
        var keyboardType: Int?
        var returnKeyType: Int?
    }

    struct ListOptions: Codable {
        var placeholder: String?
        var lineLimit: Int?
    }

    struct GroupOptions: Codable {
        var footer: String?
        var items: [Config]
    }

    struct PageOptions: Codable {
        enum Icon: Codable {
            case system(name: String, color: String)
            case remote(url: URL)
        }

        var icon: Icon?
        var items: [Config]
    }

    struct Visibility: Codable {
        var requiresTrue: String?
        var requiresFalse: String?

        func isVisible(valueForKey: (String) -> Bool?) -> Bool {
            if let requiresTrue, valueForKey(requiresTrue) != true { return false }
            if let requiresFalse, valueForKey(requiresFalse) != false { return false }
            return true
        }
    }

    var key: String
    var name: String
    var description: String?
    var type: `Type`

    var choices: ChoiceOptions?
    var number: NumberOptions?
    var color: ColorOptions?
    var text: TextOptions?
    var list: ListOptions?
    var group: GroupOptions?
    var page: PageOptions?

    var visibility: Visibility?

    /// Display overrides keyed by language tag.
    var localizations: [String: ConfigLocalization]?

    @CodingKey("defaultValue") private var codedDefaultValue: AnyCodable?

    var defaultValue: Any {
        get { codedDefaultValue?.value ?? NSNull() }
        set { codedDefaultValue = AnyCodable(newValue) }
    }

    init(
        type: `Type`, key: String, name: String = "", description: String? = nil,
        defaultValue: Any = NSNull(), choices: ChoiceOptions? = nil, number: NumberOptions? = nil,
        color: ColorOptions? = nil, text: TextOptions? = nil, list: ListOptions? = nil,
        group: GroupOptions? = nil, page: PageOptions? = nil, visibility: Visibility? = nil,
        localizations: [String: ConfigLocalization]? = nil
    ) throws {
        self.type = type
        self.key = key
        self.name = name
        self.description = description
        codedDefaultValue = AnyCodable(defaultValue)
        self.choices = choices
        self.number = number
        self.color = color
        self.text = text
        self.list = list
        self.group = group
        self.page = page
        self.visibility = visibility
        self.localizations = localizations
        try validate()
    }

    func didDecode(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: AnyCodingKey.self)
        // Check present fields that ReerCodable's optional decoding could otherwise skip.
        let fields: [(String, Bool)] = [
            ("choices", choices != nil), ("number", number != nil), ("color", color != nil),
            ("text", text != nil), ("list", list != nil), ("group", group != nil),
            ("page", page != nil), ("visibility", visibility != nil),
            ("localizations", localizations != nil)
        ]
        for (field, decoded) in fields where !decoded {
            let key = AnyCodingKey(field)
            if container.contains(key), try !container.decodeNil(forKey: key) {
                throw invalid("Invalid \(field) options.")
            }
        }
        try validate()
    }

    private func validate() throws {
        guard !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw invalid("A key is required.")
        }

        if let required = visibility?.requiresTrue, required == visibility?.requiresFalse {
            throw invalid("Visibility rules for '\(required)' conflict.")
        }

        guard (type == .group) == (group != nil), (type == .page) == (page != nil) else {
            throw invalid("Group or page options must match the config type.")
        }

        if let group, group.items.contains(where: { $0.type == .group }) {
            throw invalid("A group can only contain controls and pages.")
        }

        if let page {
            guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                page.items.allSatisfy({ $0.type == .group })
            else { throw invalid("A page requires a name and can only contain groups.") }
            switch page.icon { case .system(let name, let color):
                guard !name.isEmpty, !color.isEmpty else { throw invalid("Invalid system icon.") }
                case .remote(let url):
                    guard URL.normalizedHTTPURL(url.absoluteString) != nil else {
                        throw invalid("Invalid remote icon URL.")
                    }
                case nil: break
            }
        }

        if let text {
            guard type == .text || type == .password,
                text.keyboardType.map({ (0...12).contains($0) }) ?? true,
                text.returnKeyType.map({ (0...12).contains($0) }) ?? true
            else { throw invalid("Invalid text options.") }
        }
        if let list, type != .editableList || (list.lineLimit ?? 1) <= 0 {
            throw invalid("List options require an editable list and a positive line limit.")
        }

        let choiceValues = choices?.values ?? []
        let values = Set(choiceValues)
        if let names = choices?.names, !names.keys.allSatisfy({ values.contains($0) }) {
            throw invalid("Choice names must refer to existing values.")
        }

        if type == .select || type == .multiSelect {
            guard !values.isEmpty, values.count == choiceValues.count else {
                throw invalid("Choices require nonempty, unique values.")
            }
        }

        let value = defaultValue
        guard !(value is NSNull) else { return }
        let valid: Bool
        switch type { case .select: valid = (value as? String).map { values.contains($0) } ?? false
            case .multiSelect:
                valid =
                    (value as? [String])
                    .map { Set($0).count == $0.count && Set($0).isSubset(of: values) } ?? false
            case .editableList:
                valid =
                    (value as? [String]).map { $0.count <= (list?.lineLimit ?? Int.max) } ?? false
            case .group, .page: valid = false
            default: valid = true
        }

        guard valid else { throw invalid("Invalid default value.") }
    }

    private func invalid(_ message: String) -> ReerCodableError {
        ReerCodableError(text: "Config '\(key)': \(message)")
    }

    func localized(for language: String?) -> Self {
        var config = self
        if let overrides = localizations?.localization(for: language) {
            config.name = overrides.name ?? name
            config.description = overrides.description ?? description

            if let footer = overrides.footer { config.group?.footer = footer }

            if let placeholder = overrides.placeholder {
                switch type { case .text, .password:
                    var options = text ?? TextOptions()
                    options.placeholder = placeholder
                    config.text = options
                    case .editableList:
                        var options = list ?? ListOptions()
                        options.placeholder = placeholder
                        config.list = options
                    default: break
                }
            }

            if var choices, let names = overrides.choices {
                var choiceNames = choices.names ?? [:]
                for value in choices.values {
                    if let name = names[value] { choiceNames[value] = name }
                }
                choices.names = choiceNames
                config.choices = choices
            }
        }

        if let group { config.group?.items = group.items.localized(for: language) }

        if let page { config.page?.items = page.items.localized(for: language) }

        return config
    }
}

extension Array where Element == Config {
    var controls: [Config] {
        flatMap { config in
            switch config.type { case .group, .page: return config.children.controls default:
                return [config]
            }
        }
    }

    func localized(for language: String?) -> [Config] { map { $0.localized(for: language) } }
}

@Codable struct ConfigValue {
    var key: String

    @CodingKey("value") private var codedValue: AnyCodable

    var value: Any { codedValue.value }

    init(key: String, value: Any) {
        self.key = key
        codedValue = AnyCodable(value)
    }
}

@MainActor protocol Configurable: AnyObject {
    var configs: [Config] { get }

    func getConfig(_ key: String) -> Any
    func setConfig(key: String, value: Any) throws
    func resetConfigs() throws
}
