//
//  SelectCollectionModal.swift
//  mankai
//
//  Created by Travis XU on 27/12/2026.
//

import SwiftUI

struct SelectCollectionModal: View {
    struct Request: Identifiable {
        let id = UUID()
        let mangaId: String
        let pluginId: String
    }

    private let onConfirm: (String?) async throws -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var collections: [CollectionModel] = []
    @State private var selectedCollectionId: String?
    @State private var isProcessing = false
    @State private var errorMessage: String?

    @MainActor init(mangaId: String, pluginId: String) {
        self.init(
            initialCollectionId: CollectionService.shared.get(mangaId: mangaId, pluginId: pluginId)?
                .collectionId
        ) { collectionId in
            _ = try await CollectionService.shared.setCollection(
                collectionId: collectionId, forMangaId: mangaId, pluginId: pluginId)
        }
    }

    init(initialCollectionId: String? = nil, onConfirm: @escaping (String?) async throws -> Void) {
        _selectedCollectionId = State(initialValue: initialCollectionId)
        self.onConfirm = onConfirm
    }

    static func showBookmarkNotification(mangaId: String, pluginId: String) {
        NotificationService.shared.showSuccess(
            String(localized: "savedToDefaultCollection"),
            actions: [
                .init(label: String(localized: "change")) { environment, dismiss in
                    dismiss()
                    environment.presentSelectCollection(
                        Request(mangaId: mangaId, pluginId: pluginId))
                }
            ])
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        selectedCollectionId = nil
                    } label: {
                        HStack {
                            Text("default").foregroundStyle(.primary)
                            Spacer()
                            if selectedCollectionId == nil {
                                Image(systemName: "checkmark").foregroundStyle(.tint)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                Section("collections") {
                    ForEach(collections) { collection in
                        Button {
                            selectedCollectionId = collection.id
                        } label: {
                            HStack {
                                CollectionLabel(collection: collection).foregroundStyle(.primary)

                                Spacer()

                                if selectedCollectionId == collection.id {
                                    Image(systemName: "checkmark").foregroundStyle(.tint)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }

                    NavigationLink {
                        UpdateCollectionScreen { created in selectedCollectionId = created.id }
                    } label: {
                        Label("createCollection", systemImage: "plus")
                    }
                }
            }
            .disabled(isProcessing).navigationTitle("selectCollection")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("cancel") { dismiss() }.disabled(isProcessing)
                }

                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        Task { await save() }
                    } label: {
                        if isProcessing { ProgressView() } else { Text("done") }
                    }
                    .disabled(isProcessing)
                }
            }
            .onAppear { load() }
            .onReceive(CollectionService.shared.changes) { change in
                switch change { case .collectionsUpserted, .collectionDeleted: load()
                    case .upserted, .deleted: break
                }
            }
            .alert(
                "error",
                isPresented: Binding(
                    get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
            ) {
                Button("ok", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
        .presentationDetents([.medium, .large]).presentationDragIndicator(.hidden)
    }

    private func load() {
        collections = CollectionService.shared.getAllCollections()
        if let selectedCollectionId, !collections.contains(where: { $0.id == selectedCollectionId })
        {
            self.selectedCollectionId = nil
        }
    }

    private func save() async {
        isProcessing = true
        defer { isProcessing = false }

        do {
            try await onConfirm(selectedCollectionId)
            dismiss()
        } catch { errorMessage = error.localizedDescription }
    }
}
