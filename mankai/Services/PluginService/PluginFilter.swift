//
//  PluginFilter.swift
//  mankai
//
//  Created by Travis XU on 1/1/2027.
//

import Foundation
import ReerCodable

struct FilterLocalization: Codable, Hashable, Sendable {
    var name: String?
    var description: String?
    /// Translated labels keyed by the original option value (`select`, `multiSelect`, `sort`).
    var choices: [String: String]?
}

@Codable struct Filter: Hashable, Sendable {
    enum `Type`: String, Codable, Hashable, Sendable {
        case number, slider, boolean, select, multiSelect, range, sort
    }

    /// Option list shared by `select`, `multiSelect`, and `sort`.
    struct ChoiceOptions: Codable, Hashable, Sendable {
        var values: [String]
        var names: [String: String]?
    }

    /// Bounds and step shared by `number`, `slider`, and `range`.
    struct NumberOptions: Codable, Hashable, Sendable {
        var min: Double?
        var max: Double?
        var step: Double?
    }

    struct SortOptions: Codable, Hashable, Sendable { var supportsDirection: Bool? }

    /// Value shape for `range` (optional bounds allow open-ended ranges).
    struct RangeValue: Codable, Hashable, Sendable {
        var min: Double?
        var max: Double?

        init(min: Double? = nil, max: Double? = nil) {
            self.min = min
            self.max = max
        }
    }

    /// Value shape for `sort`.
    struct SortValue: Codable, Hashable, Sendable {
        var value: String
        var ascending: Bool?

        init(value: String, ascending: Bool? = nil) {
            self.value = value
            self.ascending = ascending
        }
    }

    enum Value: Codable, Hashable, Sendable {
        case number(Double)
        case boolean(Bool)
        case string(String)
        case strings([String])
        case range(RangeValue)
        case sort(SortValue)

        init(from decoder: any Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let value = try? container.decode(Bool.self) {
                self = .boolean(value)
            } else if let value = try? container.decode(Double.self) {
                self = .number(value)
            } else if let value = try? container.decode(String.self) {
                self = .string(value)
            } else if let value = try? container.decode([String].self) {
                self = .strings(value)
            } else if let value = try? container.decode(SortValue.self) {
                self = .sort(value)
            } else if let object = try? decoder.container(keyedBy: AnyCodingKey.self),
                Set(object.allKeys.map(\.stringValue)).isSubset(of: ["min", "max"]),
                let value = try? container.decode(RangeValue.self)
            {
                self = .range(value)
            } else {
                throw DecodingError.dataCorruptedError(
                    in: container, debugDescription: "Unsupported filter value.")
            }
        }

        func encode(to encoder: any Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self { case .number(let value): try container.encode(value)
                case .boolean(let value): try container.encode(value)
                case .string(let value): try container.encode(value)
                case .strings(let value): try container.encode(value)
                case .range(let value): try container.encode(value)
                case .sort(let value): try container.encode(value)
            }
        }
    }

    var key: String
    var name: String
    var description: String?
    var type: `Type`

    var choices: ChoiceOptions?
    var number: NumberOptions?
    var sort: SortOptions?

    /// Display overrides keyed by language tag.
    var localizations: [String: FilterLocalization]?

    var defaultValue: Value?

    init(
        type: `Type`, key: String, name: String = "", description: String? = nil,
        defaultValue: Value? = nil, choices: ChoiceOptions? = nil, number: NumberOptions? = nil,
        sort: SortOptions? = nil, localizations: [String: FilterLocalization]? = nil
    ) throws {
        self.type = type
        self.key = key
        self.name = name
        self.description = description
        self.defaultValue = defaultValue
        self.choices = choices
        self.number = number
        self.sort = sort
        self.localizations = localizations
        try validate()
    }

    func didDecode(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: AnyCodingKey.self)
        let fields: [(String, Bool)] = [
            ("choices", choices != nil), ("number", number != nil), ("sort", sort != nil),
            ("localizations", localizations != nil), ("defaultValue", defaultValue != nil)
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

        if let number {
            guard type == .number || type == .slider || type == .range else {
                throw invalid("Number options require a number, slider, or range filter.")
            }
            if let step = number.step, !step.isFinite || step <= 0 {
                throw invalid("Number step must be a positive finite number.")
            }
            if let min = number.min, let max = number.max, min > max {
                throw invalid("Number min cannot exceed max.")
            }
        }

        if sort != nil, type != .sort { throw invalid("Sort options require a sort filter.") }

        let choiceValues = choices?.values ?? []
        let values = Set(choiceValues)
        if let names = choices?.names, !names.keys.allSatisfy({ values.contains($0) }) {
            throw invalid("Choice names must refer to existing values.")
        }

        if type == .select || type == .multiSelect || type == .sort {
            guard !values.isEmpty, values.count == choiceValues.count else {
                throw invalid("Choices require nonempty, unique values.")
            }
        }

        guard let value = defaultValue else { return }
        let valid: Bool
        switch (type, value) { case (.number, .number(let number)), (.slider, .number(let number)):
            valid = number.isFinite
            case (.boolean, .boolean): valid = true
            case (.select, .string(let selected)): valid = values.contains(selected)
            case (.multiSelect, .strings(let selected)):
                valid = Set(selected).count == selected.count && Set(selected).isSubset(of: values)
            case (.range, .range(let range)):
                let boundsFinite = (range.min?.isFinite ?? true) && (range.max?.isFinite ?? true)
                let ordered = (range.min == nil || range.max == nil) || (range.min! <= range.max!)
                valid = boundsFinite && ordered
            case (.sort, .sort(let sortValue)):
                let directionValid = sort?.supportsDirection == true || sortValue.ascending == nil
                valid = values.contains(sortValue.value) && directionValid
            default: valid = false
        }

        guard valid else { throw invalid("Invalid default value.") }
    }

    private func invalid(_ message: String) -> ReerCodableError {
        ReerCodableError(text: "Filter '\(key)': \(message)")
    }

    func localized(for language: String?) -> Self {
        var filter = self
        if let overrides = localizations?.localization(for: language) {
            filter.name = overrides.name ?? name
            filter.description = overrides.description ?? description

            if var choices, let names = overrides.choices {
                var choiceNames = choices.names ?? [:]
                for value in choices.values {
                    if let name = names[value] { choiceNames[value] = name }
                }
                choices.names = choiceNames
                filter.choices = choices
            }
        }

        filter.name = filter.name.pluginLocalized
        filter.description = filter.description?.pluginLocalized
        if var choices = filter.choices, let names = choices.names {
            choices.names = names.mapValues(\.pluginLocalized)
            filter.choices = choices
        }

        return filter
    }

    func adjustedNumber(_ value: Double) -> Double {
        guard value.isFinite else { return value }
        let minValue = number?.min ?? -.infinity
        let maxValue = number?.max ?? .infinity
        let lowerBound = min(minValue, maxValue)
        let upperBound = max(minValue, maxValue)
        var adjusted = value
        if let step = number?.step, step.isFinite, step > 0 {
            let origin = lowerBound.isFinite ? lowerBound : 0
            let stepped = origin + ((value - origin) / step).rounded() * step
            if stepped.isFinite { adjusted = stepped }
        }
        return min(max(adjusted, lowerBound), upperBound)
    }
}

extension Array where Element == Filter {
    func localized(for language: String?) -> [Filter] { map { $0.localized(for: language) } }

    var defaultValues: [FilterValue] {
        compactMap { filter in
            guard let defaultValue = filter.defaultValue else { return nil }
            return FilterValue(key: filter.key, value: defaultValue)
        }
    }

    func normalized(_ values: [FilterValue]) -> [FilterValue] {
        let byKey = Dictionary(
            values.map { ($0.key, $0.value) }, uniquingKeysWith: { _, last in last })
        var seen = Set<String>()

        return compactMap { filter in
            guard seen.insert(filter.key).inserted else { return nil }
            guard let value = byKey[filter.key] else {
                return filter.defaultValue.map { FilterValue(key: filter.key, value: $0) }
            }
            switch (filter.type, value) {
                case (.number, .number(let number)), (.slider, .number(let number)):
                    guard number.isFinite else { return nil }
                    return FilterValue(
                        key: filter.key, value: .number(filter.adjustedNumber(number)))
                case (.boolean, .boolean(let flag)):
                    if !flag, filter.defaultValue == nil { return nil }
                    return FilterValue(key: filter.key, value: .boolean(flag))
                case (.select, .string(let selected)):
                    let valid = filter.choices?.values.contains(selected) ?? false
                    return valid ? FilterValue(key: filter.key, value: .string(selected)) : nil
                case (.multiSelect, .strings(let selected)):
                    let allowed = Set(filter.choices?.values ?? [])
                    let ordered = (filter.choices?.values ?? [])
                        .filter { selected.contains($0) && allowed.contains($0) }
                    if ordered.isEmpty, filter.defaultValue == nil { return nil }
                    return FilterValue(key: filter.key, value: .strings(ordered))
                case (.range, .range(let range)):
                    var minVal = range.min.flatMap { $0.isFinite ? filter.adjustedNumber($0) : nil }
                    var maxVal = range.max.flatMap { $0.isFinite ? filter.adjustedNumber($0) : nil }
                    if minVal == nil, maxVal == nil { return nil }
                    if let lower = minVal, let upper = maxVal, lower > upper {
                        minVal = upper
                        maxVal = lower
                    }
                    return FilterValue(
                        key: filter.key, value: .range(.init(min: minVal, max: maxVal)))
                case (.sort, .sort(var sortValue)):
                    guard filter.choices?.values.contains(sortValue.value) == true else {
                        return nil
                    }
                    if filter.sort?.supportsDirection != true { sortValue.ascending = nil }
                    return FilterValue(key: filter.key, value: .sort(sortValue))
                default: return nil
            }
        }
    }

    func hasActiveFilters(_ values: [FilterValue]) -> Bool {
        normalized(values) != normalized(defaultValues)
    }
}

struct FilterValue: Codable, Hashable, Sendable {
    var key: String
    var value: Filter.Value

    var doubleValue: Double? {
        if case .number(let value) = value { return value }
        return nil
    }

    var boolValue: Bool? {
        if case .boolean(let value) = value { return value }
        return nil
    }

    var stringValue: String? {
        if case .string(let value) = value { return value }
        return nil
    }

    var stringArrayValue: [String]? {
        if case .strings(let value) = value { return value }
        return nil
    }

    var rangeValue: Filter.RangeValue? {
        if case .range(let value) = value { return value }
        return nil
    }

    var sortValue: Filter.SortValue? {
        if case .sort(let value) = value { return value }
        return nil
    }
}

extension Array where Element == FilterValue {
    subscript(key: String) -> FilterValue? { first { $0.key == key } }

    func encodedJSONString() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(self)
        return String(decoding: data, as: UTF8.self)
    }
}
