//
//  SourceFilterModal.swift
//  mankai
//
//  Created by Travis XU on 1/1/2027.
//

import SwiftUI

struct SourceFilterModal: View {
    let filters: [Filter]
    let onApply: ([FilterValue]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var draftValues: [String: Filter.Value]

    init(filters: [Filter], values: [FilterValue], onApply: @escaping ([FilterValue]) -> Void) {
        self.filters = filters
        self.onApply = onApply
        let normalized = filters.normalized(values)
        _draftValues = State(
            initialValue: Dictionary(
                normalized.map { ($0.key, $0.value) }, uniquingKeysWith: { _, last in last }))
    }

    private var currentFilterValues: [FilterValue] {
        filters.normalized(draftValues.map { FilterValue(key: $0.key, value: $0.value) })
    }

    private var hasActiveFilters: Bool { filters.hasActiveFilters(currentFilterValues) }

    var body: some View {
        NavigationStack {
            Form {
                Section { ForEach(filters, id: \.key) { filter in filterRow(for: filter) } }

                Section {
                    Button("reset", role: .destructive) {
                        draftValues = Dictionary(
                            filters.defaultValues.map { ($0.key, $0.value) },
                            uniquingKeysWith: { _, last in last })
                    }
                    .disabled(!hasActiveFilters)
                }
            }
            .navigationTitle("filters").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("cancel") { dismiss() } }

                ToolbarItem(placement: .confirmationAction) {
                    Button("done") {
                        onApply(currentFilterValues)
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large]).presentationDragIndicator(.hidden)
    }

    @ViewBuilder private func filterRow(for filter: Filter) -> some View {
        let binding = Binding<Filter.Value?>(
            get: { draftValues[filter.key] },
            set: { newValue in
                if let newValue {
                    draftValues[filter.key] = newValue
                } else {
                    draftValues.removeValue(forKey: filter.key)
                }
            })

        switch filter.type { case .number: NumberFilterRow(filter: filter, value: binding)
            case .slider: SliderFilterRow(filter: filter, value: binding)
            case .boolean: BooleanFilterRow(filter: filter, value: binding)
            case .select: SelectFilterRow(filter: filter, value: binding)
            case .multiSelect: MultiSelectFilterRow(filter: filter, value: binding)
            case .range: RangeFilterRow(filter: filter, value: binding)
            case .sort: SortFilterRow(filter: filter, value: binding)
        }
    }
}

private struct FilterRowHeader<Trailing: View>: View {
    let filter: Filter
    @ViewBuilder let trailing: () -> Trailing

    init(filter: Filter, @ViewBuilder trailing: @escaping () -> Trailing) {
        self.filter = filter
        self.trailing = trailing
    }

    var body: some View {
        VStack(alignment: .leading) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(filter.name)
                Spacer()
                trailing()
            }
            if let description = filter.description {
                Text(description).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct FilterClearButton: View {
    let action: () -> Void

    var body: some View { Button("clear", action: action).font(.subheadline).buttonStyle(.plain) }
}

private struct FilterTextFieldStyle: TextFieldStyle {
    func _body(configuration: TextField<Self._Label>) -> some View {
        configuration.padding(.horizontal, 12).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.1)))
    }
}

private struct NumberFilterRow: View {
    let filter: Filter
    @Binding var value: Filter.Value?
    @FocusState private var isFocused: Bool

    private var numberBinding: Binding<Double?> {
        Binding(
            get: {
                if case .number(let number) = value { return number }
                return nil
            },
            set: { newValue in
                if let newValue, newValue.isFinite {
                    value = .number(newValue)
                } else {
                    value = nil
                }
            })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            FilterRowHeader(filter: filter) {
                if value != nil, filter.defaultValue == nil {
                    FilterClearButton {
                        isFocused = false
                        value = nil
                    }
                }
            }

            TextField("number", value: numberBinding, format: .number)
                .textFieldStyle(FilterTextFieldStyle()).keyboardType(.decimalPad)
                .focused($isFocused)
                .onChange(of: isFocused) { _, focused in
                    if !focused, case .number(let current) = value {
                        value = .number(filter.adjustedNumber(current))
                    }
                }
        }
    }
}

private struct SliderFilterRow: View {
    let filter: Filter
    @Binding var value: Filter.Value?

    private var range: ClosedRange<Double> {
        let lowerBound = filter.number?.min ?? 0
        let upperBound = filter.number?.max ?? 100
        guard lowerBound.isFinite, upperBound.isFinite else { return 0...100 }
        if lowerBound < upperBound { return lowerBound...upperBound }
        if upperBound < lowerBound { return upperBound...lowerBound }
        return lowerBound...(lowerBound + 1)
    }

    private var step: Double {
        guard let step = filter.number?.step, step.isFinite, step > 0 else { return 1 }
        return step
    }

    private var currentNumber: Double? {
        if case .number(let number) = value { return number }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            FilterRowHeader(filter: filter) {
                if let currentNumber {
                    Text(currentNumber, format: .number).foregroundStyle(.secondary)
                    if filter.defaultValue == nil {
                        Button {
                            value = nil
                        } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                } else {
                    Text("any").foregroundStyle(.secondary)
                }
            }

            Slider(
                value: Binding(
                    get: {
                        let raw = currentNumber ?? range.lowerBound
                        return min(max(raw, range.lowerBound), range.upperBound)
                    }, set: { value = .number($0) }), in: range, step: step)
        }
    }
}

private struct BooleanFilterRow: View {
    let filter: Filter
    @Binding var value: Filter.Value?

    private var isOn: Binding<Bool> {
        Binding(
            get: {
                if case .boolean(let flag) = value { return flag }
                if case .boolean(let defaultFlag) = filter.defaultValue { return defaultFlag }
                return false
            },
            set: { newValue in
                if !newValue, filter.defaultValue == nil {
                    value = nil
                } else {
                    value = .boolean(newValue)
                }
            })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: isOn) { Text(filter.name) }

            if let description = filter.description {
                Text(description).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct SelectFilterRow: View {
    let filter: Filter
    @Binding var value: Filter.Value?

    private var choiceValues: [String] { filter.choices?.values ?? [] }

    private var selection: Binding<String?> {
        Binding(
            get: {
                if case .string(let selected) = value { return selected }
                return nil
            },
            set: { newValue in if let newValue { value = .string(newValue) } else { value = nil } })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker(selection: selection) {
                if filter.defaultValue == nil { Text("any").tag(String?.none) }
                ForEach(choiceValues, id: \.self) { option in
                    Text(filter.choiceName(option)).tag(Optional(option))
                }
            } label: {
                Text(filter.name)
            }
            .pickerStyle(.menu)

            if let description = filter.description {
                Text(description).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct MultiSelectFilterRow: View {
    let filter: Filter
    @Binding var value: Filter.Value?

    private var choiceValues: [String] { filter.choices?.values ?? [] }

    private var selection: Set<String> {
        if case .strings(let selected) = value { return Set(selected) }
        return []
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            LabeledContent {
                Menu {
                    ForEach(choiceValues, id: \.self) { option in
                        Toggle(
                            isOn: Binding(
                                get: { selection.contains(option) },
                                set: { setSelected($0, for: option) })
                        ) { Text(filter.choiceName(option)) }
                        .menuActionDismissBehavior(.disabled)
                    }
                } label: {
                    let selected = selection
                    let selectedNames = choiceValues.filter { selected.contains($0) }
                        .map { filter.choiceName($0) }
                    if selectedNames.isEmpty {
                        Text("none")
                    } else {
                        Text(ListFormatter.localizedString(byJoining: selectedNames)).lineLimit(1)
                    }
                }
                .disabled(choiceValues.isEmpty)
            } label: {
                Text(filter.name)
            }

            if let description = filter.description {
                Text(description).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func setSelected(_ selected: Bool, for option: String) {
        var updated = selection
        if selected { updated.insert(option) } else { updated.remove(option) }
        let ordered = choiceValues.filter { updated.contains($0) }
        if ordered.isEmpty, filter.defaultValue == nil {
            value = nil
        } else {
            value = .strings(ordered)
        }
    }
}

private struct RangeFilterRow: View {
    let filter: Filter
    @Binding var value: Filter.Value?
    @FocusState private var focusedField: Field?

    private enum Field { case min, max }

    private var currentRange: Filter.RangeValue {
        if case .range(let range) = value { return range }
        return .init()
    }

    private var minBinding: Binding<Double?> {
        Binding(
            get: { currentRange.min },
            set: { newMin in updateRange(min: newMin, max: currentRange.max) })
    }

    private var maxBinding: Binding<Double?> {
        Binding(
            get: { currentRange.max },
            set: { newMax in updateRange(min: currentRange.min, max: newMax) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            FilterRowHeader(filter: filter) {
                if currentRange.min != nil || currentRange.max != nil, filter.defaultValue == nil {
                    FilterClearButton {
                        focusedField = nil
                        value = nil
                    }
                }
            }

            HStack(spacing: 8) {
                TextField("min", value: minBinding, format: .number)
                    .textFieldStyle(FilterTextFieldStyle()).keyboardType(.decimalPad)
                    .focused($focusedField, equals: .min)

                Text(verbatim: "–").foregroundStyle(.secondary)

                TextField("max", value: maxBinding, format: .number)
                    .textFieldStyle(FilterTextFieldStyle()).keyboardType(.decimalPad)
                    .focused($focusedField, equals: .max)
            }
            .onChange(of: focusedField) { _, focused in if focused == nil { normalizeRange() } }
        }
    }

    private func updateRange(min: Double?, max: Double?) {
        let validMin = min.flatMap { $0.isFinite ? $0 : nil }
        let validMax = max.flatMap { $0.isFinite ? $0 : nil }
        if validMin == nil, validMax == nil {
            value = nil
        } else {
            value = .range(.init(min: validMin, max: validMax))
        }
    }

    private func normalizeRange() {
        var minVal = currentRange.min.map { filter.adjustedNumber($0) }
        var maxVal = currentRange.max.map { filter.adjustedNumber($0) }
        if let lower = minVal, let upper = maxVal, lower > upper {
            minVal = upper
            maxVal = lower
        }
        updateRange(min: minVal, max: maxVal)
    }
}

private struct SortFilterRow: View {
    let filter: Filter
    @Binding var value: Filter.Value?

    private var choiceValues: [String] { filter.choices?.values ?? [] }

    private var supportsDirection: Bool { filter.sort?.supportsDirection == true }

    private var currentSort: Filter.SortValue? {
        if case .sort(let sortValue) = value { return sortValue }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            LabeledContent {
                Menu {
                    if filter.defaultValue == nil {
                        Toggle(
                            isOn: Binding(get: { currentSort == nil }, set: { _ in value = nil })
                        ) { Text("default") }
                    }

                    ForEach(choiceValues, id: \.self) { option in
                        let isSelected = currentSort?.value == option
                        Toggle(isOn: Binding(get: { isSelected }, set: { _ in select(option) })) {
                            Text(filter.choiceName(option))
                            if supportsDirection, isSelected {
                                Text((currentSort?.ascending ?? false) ? "ascending" : "descending")
                            }
                        }
                    }
                } label: {
                    if let currentSort {
                        if supportsDirection {
                            HStack(spacing: 4) {
                                Text(filter.choiceName(currentSort.value))
                                Image(
                                    systemName: (currentSort.ascending ?? false)
                                        ? "arrow.up" : "arrow.down"
                                )
                                .font(.caption)
                            }
                        } else {
                            Text(filter.choiceName(currentSort.value))
                        }
                    } else {
                        Text("default")
                    }
                }
                .disabled(choiceValues.isEmpty)
            } label: {
                Text(filter.name)
            }

            if let description = filter.description {
                Text(description).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func select(_ option: String) {
        if currentSort?.value == option {
            guard supportsDirection else { return }
            let nextAscending = !(currentSort?.ascending ?? false)
            value = .sort(.init(value: option, ascending: nextAscending))
        } else {
            let ascending: Bool? = supportsDirection ? (currentSort?.ascending ?? false) : nil
            value = .sort(.init(value: option, ascending: ascending))
        }
    }
}

extension Filter {
    fileprivate func choiceName(_ value: String) -> String { choices?.names?[value] ?? value }
}
