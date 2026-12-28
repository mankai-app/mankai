//
//  AddImageProcessorModal.swift
//  mankai
//
//  Created by Travis XU on 26/9/2026.
//

import SwiftUI
import WrappingHStack

struct AddImageProcessorModal: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var service = ImageProcessingService.shared

    @State private var coreMLModels: [CoreMLModelMetadata] = []
    @State private var localModelIDs: Set<String> = []
    @State private var isLoadingCoreMLModels = false

    var body: some View {
        NavigationStack {
            List {
                Section("builtin") {
                    Button {
                        if service.add(DownsampleImageProcessor.defaultProcessor) { dismiss() }
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(DownsampleImageProcessor.titleKey)
                            Text(DownsampleImageProcessor.descriptionKey).font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }

                    Button {
                        if service.add(MonochromeToneImageProcessor.defaultProcessor) { dismiss() }
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(MonochromeToneImageProcessor.titleKey)
                            Text(MonochromeToneImageProcessor.descriptionKey).font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }

                    Button {
                        if service.add(ScanCleanupImageProcessor.defaultProcessor) { dismiss() }
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(ScanCleanupImageProcessor.titleKey)
                            Text(ScanCleanupImageProcessor.descriptionKey).font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }

                    Button {
                        if service.add(PaperTintImageProcessor.defaultProcessor) { dismiss() }
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(PaperTintImageProcessor.titleKey)
                            Text(PaperTintImageProcessor.descriptionKey).font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                }
                .buttonStyle(.plain)

                Section("coreml") {
                    ForEach(coreMLModels) { model in
                        Button {
                            if service.add(CoreMLImageProcessor(metadata: model)) { dismiss() }
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(model.localizedName)

                                WrappingHStack(lineSpacing: 4) {
                                    if model.resolvedType == .upscale {
                                        Text("upscale").smallTagStyle()
                                    }

                                    if let speed = model.speed {
                                        Text(speed.localizedName).smallTagStyle()
                                    }

                                    Text(
                                        LocalizedStringKey(
                                            localModelIDs.contains(model.id) ? "local" : "remote")
                                    )
                                    .smallTagStyle()
                                }

                                if !model.localizedDescription.isEmpty {
                                    Text(model.localizedDescription).font(.caption)
                                        .foregroundColor(.secondary)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }

                    if isLoadingCoreMLModels {
                        HStack {
                            Spacer()
                            ProgressView()
                            Spacer()
                        }
                    }

                    NavigationLink {
                        AddCoreMLImageProcessorScreen { dismiss() }
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(CoreMLImageProcessor.titleKey)
                            Text(CoreMLImageProcessor.descriptionKey).font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                }

                Section("remote") {
                    NavigationLink {
                        AddRemoteImageProcessorScreen { dismiss() }
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(RemoteImageProcessor.titleKey)
                            Text(RemoteImageProcessor.descriptionKey).font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("addImageProcessor").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("cancel") { dismiss() }
                        .accessibilityIdentifier(AccessibilityID.AddImageProcessor.cancelButton)
                }
            }
            .alert(
                "error",
                isPresented: Binding(
                    get: { service.errorMessage != nil },
                    set: { if !$0 { service.errorMessage = nil } })
            ) {
                Button("ok", role: .cancel) { service.errorMessage = nil }
            } message: {
                Text(service.errorMessage ?? "")
            }
            .task { await loadCoreMLModels() }
        }
    }

    private func loadCoreMLModels() async {
        let local = CoreMLImageModel.localModels()
        localModelIDs = Set(local.map(\.id))
        coreMLModels = local

        isLoadingCoreMLModels = true
        defer { isLoadingCoreMLModels = false }

        do {
            let remote = try await CoreMLImageModel.fetchRemoteModels()
            let existingIDs = Set(local.map(\.id))
            coreMLModels = local + remote.filter { !existingIDs.contains($0.id) }
        } catch {
            Logger.coreMLImageProcessor.error("Failed to fetch remote CoreML models", error: error)
        }
    }
}

private struct AddCoreMLImageProcessorScreen: View {
    private enum InputMode: String, CaseIterable, Identifiable {
        case url
        case json

        var id: String { rawValue }
        var titleKey: LocalizedStringKey {
            switch self { case .url: "url" case .json: "json"
            }
        }
    }

    @ObservedObject private var service = ImageProcessingService.shared
    @State private var inputMode: InputMode = .url
    @State private var urlInput = ""
    @State private var jsonInput = ""
    @State private var isAdding = false
    let onAdded: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Picker("source", selection: $inputMode) {
                ForEach(InputMode.allCases) { mode in Text(mode.titleKey).tag(mode) }
            }
            .pickerStyle(.segmented).padding()

            List {
                switch inputMode { case .url:
                    Section("url") {
                        TextField("url", text: $urlInput).keyboardType(.URL)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                    case .json:
                        Section("json") {
                            TextEditor(text: $jsonInput).textInputAutocapitalization(.never)
                                .autocorrectionDisabled().frame(minHeight: 200)
                        }
                }
            }
        }
        .background(Color(.systemGroupedBackground)).navigationTitle(CoreMLImageProcessor.titleKey)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button {
                    addCoreMLProcessor()
                } label: {
                    if isAdding { ProgressView() } else { Text("add") }
                }
                .disabled(isAdding || trimmedInput.isEmpty)
            }
        }
    }

    private var trimmedInput: String {
        switch inputMode { case .url: urlInput.trimmingCharacters(in: .whitespacesAndNewlines)
            case .json: jsonInput.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    private func addCoreMLProcessor() {
        Task {
            isAdding = true
            defer { isAdding = false }
            do {
                let processor: CoreMLImageProcessor
                switch inputMode { case .url:
                    processor = try await CoreMLImageProcessor.fromURL(trimmedInput)
                    case .json:
                        let metadata = try JSONDecoder()
                            .decode(CoreMLModelMetadata.self, from: Data(trimmedInput.utf8))
                        processor = CoreMLImageProcessor(metadata: metadata)
                }
                if service.add(processor) { onAdded() }
            } catch { service.errorMessage = error.localizedDescription }
        }
    }
}

private struct AddRemoteImageProcessorScreen: View {
    @ObservedObject private var service = ImageProcessingService.shared
    @State private var remoteURL = ""
    @State private var isAdding = false
    let onAdded: () -> Void

    var body: some View {
        List {
            Section("server") {
                TextField("serverUrl", text: $remoteURL).keyboardType(.URL)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            }
        }
        .navigationTitle(RemoteImageProcessor.titleKey).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button {
                    addRemoteProcessor()
                } label: {
                    if isAdding { ProgressView() } else { Text("add") }
                }
                .disabled(isAdding || trimmedRemoteURL.isEmpty)
            }
        }
    }

    private var trimmedRemoteURL: String {
        remoteURL.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func addRemoteProcessor() {
        Task {
            isAdding = true
            defer { isAdding = false }
            do {
                let processor = try await RemoteImageProcessor.fromURL(trimmedRemoteURL)
                if service.add(processor) { onAdded() }
            } catch { service.errorMessage = error.localizedDescription }
        }
    }
}
