//
//  UpdateCollectionScreen.swift
//  mankai
//
//  Created by Travis XU on 27/12/2026.
//

import SwiftUI

struct UpdateCollectionScreen: View {
    private static let availableIcons: [String] = [
        "folder.fill", "bookmark.fill", "heart.fill", "star.fill", "book.fill",
        "books.vertical.fill", "sparkles", "flame.fill", "bolt.fill", "moon.fill", "sun.max.fill",
        "leaf.fill", "crown.fill", "flag.fill", "tag.fill", "tray.fill", "archivebox.fill",
        "clock.fill", "checkmark.circle.fill", "eye.fill", "lock.fill", "gift.fill",
        "gamecontroller.fill", "music.note"
    ]

    private let existingCollection: CollectionModel?
    private let onSaved: ((CollectionModel) -> Void)?

    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var icon: String?
    @State private var color: String?
    @State private var isPrivate: Bool

    @State private var isProcessing = false
    @State private var showingDeleteConfirmation = false
    @State private var errorMessage = ""

    private var isCreating: Bool { existingCollection == nil }

    init(collection: CollectionModel? = nil, onSaved: ((CollectionModel) -> Void)? = nil) {
        existingCollection = collection
        self.onSaved = onSaved

        _name = State(initialValue: collection?.name ?? "")
        _icon = State(initialValue: collection?.icon)
        _color = State(initialValue: collection?.color)
        _isPrivate = State(initialValue: collection?.isPrivate ?? false)
    }

    private var resolvedColor: Color { CollectionModel.resolveColor(color) }

    private var previewIconName: String { CollectionModel.resolveIcon(icon) }

    var body: some View {
        List {
            Section {
                HStack {
                    Spacer()
                    Image(systemName: previewIconName).font(.title).foregroundStyle(.white)
                        .frame(width: 56, height: 56)
                        .background(resolvedColor, in: RoundedRectangle(cornerRadius: 14))
                    Spacer()
                }
                .padding(.vertical)

                TextField("collectionName", text: $name)
            }

            Section {
                Toggle("privateCollection", isOn: $isPrivate)
            } footer: {
                Text("privateCollectionDescription")
            }

            Section("color") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 40))]) {
                    ForEach(AppAccentColor.allCases) { accent in
                        let isSelected = color == accent.rawValue
                        Button {
                            color = isSelected ? nil : accent.rawValue
                        } label: {
                            Circle().fill(accent.color).frame(width: 36, height: 36)
                                .overlay {
                                    if isSelected {
                                        Image(systemName: "checkmark").font(.headline)
                                            .foregroundStyle(.white)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Section("icon") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 40))]) {
                    ForEach(Self.availableIcons, id: \.self) { symbol in
                        let isSelected = icon == symbol
                        Button {
                            icon = isSelected ? nil : symbol
                        } label: {
                            Image(systemName: symbol).font(.headline)
                                .foregroundStyle(isSelected ? .white : .primary)
                                .frame(width: 40, height: 40)
                                .background(
                                    isSelected ? resolvedColor : Color(.secondarySystemFill),
                                    in: RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if !isCreating {
                Section {
                    Button("deleteCollection", role: .destructive) {
                        showingDeleteConfirmation = true
                    }
                }
            }
        }
        .disabled(isProcessing).navigationTitle(isCreating ? "createCollection" : "editCollection")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button {
                    Task { await save() }
                } label: {
                    if isProcessing { ProgressView() } else { Text(isCreating ? "create" : "done") }
                }
                .disabled(isProcessing)
            }
        }
        .confirmationDialog(
            "deleteCollection", isPresented: $showingDeleteConfirmation, titleVisibility: .visible
        ) {
            Button("delete", role: .destructive) { Task { await delete() } }
            Button("cancel", role: .cancel) {}
        } message: {
            Text("deleteCollectionConfirmation")
        }
        .alert(
            "error",
            isPresented: Binding(
                get: { !errorMessage.isEmpty }, set: { if !$0 { errorMessage = "" } })
        ) {
            Button("ok", role: .cancel) { errorMessage = "" }
        } message: {
            Text(errorMessage)
        }
    }

    private func save() async {
        isProcessing = true
        defer { isProcessing = false }

        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName = trimmedName.isEmpty ? nil : trimmedName

        do {
            let nextOrder =
                (CollectionService.shared.getAllCollections().map(\.order).max() ?? -1) + 1
            let collection = CollectionModel(
                id: existingCollection?.id ?? UUID().uuidString, name: resolvedName, icon: icon,
                color: color, isPrivate: isPrivate, order: existingCollection?.order ?? nextOrder,
                datetime: Date())
            _ = try await CollectionService.shared.save(collection: collection)
            onSaved?(collection)
            dismiss()
        } catch { errorMessage = error.localizedDescription }
    }

    private func delete() async {
        guard let existingCollection else { return }

        isProcessing = true
        defer { isProcessing = false }

        do {
            _ = try await CollectionService.shared.removeCollection(id: existingCollection.id)
            dismiss()
        } catch { errorMessage = error.localizedDescription }
    }
}
