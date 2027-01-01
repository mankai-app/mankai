//
//  EditableListConfigView.swift
//  mankai
//
//  Created by Travis XU on 21/12/2026.
//

import Combine
import SwiftUI

struct EditableListConfigView<ConfigurableObject: Configurable & ObservableObject>: View {
    @ObservedObject var configurable: ConfigurableObject
    let config: Config

    @State private var draft = ""
    @State private var errorMessage: String?
    @FocusState private var focusedEntry: Int?

    private var entries: [String] {
        configurable.getConfig(config.key)?.stringArrayValue ?? config.defaultValue?
            .stringArrayValue ?? []
    }

    private var placeholder: Text {
        if let text = config.list?.placeholder { return Text(verbatim: text) }
        return Text("text")
    }

    private var hasRoom: Bool { entries.count < (config.list?.lineLimit ?? Int.max) }

    private var canAdd: Bool {
        hasRoom && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        let values = entries
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                config.nameLabel
                if let description = config.description {
                    Text(description).font(.caption).foregroundStyle(.secondary)
                }
            }

            VStack(spacing: 0) {
                ForEach(values.indices, id: \.self) { index in
                    if index > values.startIndex { Divider() }

                    HStack(spacing: 8) {
                        TextField(text: entry(at: index)) { placeholder }
                            .focused($focusedEntry, equals: index).submitLabel(.done)
                            .onSubmit { focusedEntry = nil }

                        Button(role: .destructive) {
                            removeEntry(at: index)
                        } label: {
                            Label("remove", systemImage: "xmark").labelStyle(.iconOnly)
                                .font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                    }
                }

                if hasRoom {
                    if !values.isEmpty { Divider() }

                    HStack(spacing: 8) {
                        TextField(text: $draft) { placeholder }.submitLabel(.done)
                            .onSubmit(addEntry)

                        Button(action: addEntry) {
                            Text("add").font(.subheadline.weight(.semibold)).padding(.horizontal, 8)
                                .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless).disabled(!canAdd)
                    }
                }
            }
            .padding(.leading, 12).padding(.trailing, 4)
            .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
        }
        .configErrorAlert($errorMessage)
    }

    private func entry(at index: Int) -> Binding<String> {
        Binding(
            get: {
                let values = entries
                return values.indices.contains(index) ? values[index] : ""
            },
            set: { value in
                var values = entries
                guard values.indices.contains(index), values[index] != value else { return }
                values[index] = value
                save(values)
            })
    }

    private func addEntry() {
        guard canAdd else { return }
        if save(entries + [draft]) { draft = "" }
    }

    private func removeEntry(at index: Int) {
        focusedEntry = nil
        var values = entries
        guard values.indices.contains(index) else { return }
        values.remove(at: index)
        save(values)
    }

    @discardableResult private func save(_ values: [String]) -> Bool {
        do {
            try configurable.setConfig(key: config.key, value: .strings(values))
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }
}
