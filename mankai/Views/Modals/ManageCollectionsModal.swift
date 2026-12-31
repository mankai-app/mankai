//
//  ManageCollectionsModal.swift
//  mankai
//
//  Created by Travis XU on 27/12/2026.
//

import SwiftUI

struct ManageCollectionsModal: View {
    @Environment(\.dismiss) private var dismiss

    @State private var collections: [CollectionModel] = []
    @State private var editMode: EditMode = .inactive
    @State private var collectionToDelete: CollectionModel?
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Group {
                if collections.isEmpty {
                    ContentUnavailableView {
                        Label("noCollections", systemImage: "folder")
                    } description: {
                        Text("noCollectionsDescription")
                    } actions: {
                        NavigationLink("createCollection") { UpdateCollectionScreen() }
                            .adaptiveGlassButtonStyle(prominent: true)
                    }
                } else {
                    List {
                        ForEach(collections) { collection in
                            NavigationLink {
                                UpdateCollectionScreen(collection: collection)
                            } label: {
                                CollectionLabel(collection: collection)
                            }
                        }
                        .onMove(perform: move)
                        .onDelete { offsets in
                            guard let index = offsets.first, collections.indices.contains(index)
                            else { return }
                            collectionToDelete = collections[index]
                        }

                        NavigationLink {
                            UpdateCollectionScreen()
                        } label: {
                            Label("createCollection", systemImage: "plus")
                        }
                    }
                }
            }
            .navigationTitle("collections").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("done") { dismiss() }
                        .accessibilityIdentifier(AccessibilityID.Collections.doneButton)
                }

                if !collections.isEmpty { ToolbarItem(placement: .topBarTrailing) { EditButton() } }
            }
            .environment(\.editMode, $editMode).onAppear { loadCollections() }
            .onReceive(CollectionService.shared.changes) { change in
                switch change { case .collectionsUpserted, .collectionDeleted: loadCollections()
                    case .upserted, .deleted: break
                }
            }
            .alert(
                "deleteCollection",
                isPresented: Binding(
                    get: { collectionToDelete != nil }, set: { if !$0 { collectionToDelete = nil } }
                )
            ) {
                Button("delete", role: .destructive) {
                    guard let collection = collectionToDelete else { return }
                    collectionToDelete = nil
                    Task { await delete(collection) }
                }
                Button("cancel", role: .cancel) { collectionToDelete = nil }
            } message: {
                Text("deleteCollectionConfirmation")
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

    private func loadCollections() {
        collections = CollectionService.shared.getAllCollections()
        if collections.isEmpty { editMode = .inactive }
    }

    private func move(from offsets: IndexSet, to destination: Int) {
        var reordered = collections
        reordered.move(fromOffsets: offsets, toOffset: destination)
        let moved = reordered
        for index in reordered.indices { reordered[index].order = index }
        collections = reordered
        Task {
            do { _ = try await CollectionService.shared.reorderCollections(moved) } catch {
                errorMessage = error.localizedDescription
                loadCollections()
            }
        }
    }

    private func delete(_ collection: CollectionModel) async {
        do { _ = try await CollectionService.shared.removeCollection(id: collection.id) } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct CollectionLabel: View {
    let collection: CollectionModel

    var body: some View {
        Label {
            HStack {
                Text(collection.displayName)
                if collection.isPrivate == true {
                    Image(systemName: "lock.fill").font(.footnote).foregroundStyle(.secondary)
                }
            }
        } icon: {
            Image(systemName: collection.resolvedIcon)
        }
        .labelStyle(ColorfulIconLabelStyle(color: collection.resolvedColor))
    }
}
