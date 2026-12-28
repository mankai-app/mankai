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
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button("delete", role: .destructive) {
                                    collectionToDelete = collection
                                }
                            }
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
            }
            .onAppear { loadCollections() }
            .onReceive(CollectionService.shared.changes) { change in
                switch change { case .collectionsUpserted, .collectionDeleted: loadCollections()
                    case .upserted, .deleted: break
                }
            }
            .confirmationDialog(
                "deleteCollection",
                isPresented: Binding(
                    get: { collectionToDelete != nil }, set: { if !$0 { collectionToDelete = nil } }
                ), titleVisibility: .visible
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

    private func loadCollections() { collections = CollectionService.shared.getAllCollections() }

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
