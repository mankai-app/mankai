//
//  QRCodeScannerModal.swift
//  mankai
//
//  Created by Travis XU on 9/10/2026.
//

import AVFoundation
import PhotosUI
import SwiftUI
import Vision

struct QRCodeScannerModal: View {
    @Environment(\.scenePhase) private var scenePhase

    let onOpenLinks: ([URL]) -> Void

    @State private var cameraAuthorized = false
    @State private var cameraAccessDenied = false
    @State private var isScanning = false
    @State private var didScanCode = false
    @State private var isPreparingCamera = false
    @State private var errorMessage: String?
    @State private var showInvalidLink = false
    @State private var scannerSessionID = UUID()
    @State private var isVisible = false
    @State private var useManualInput = false
    @State private var linkInput = ""
    @State private var isTorchOn = false
    @State private var isTorchActive = false
    @State private var isTorchAvailable = false
    @State private var showPhotoPicker = false
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var isReadingPhoto = false
    @State private var photoImportID: UUID?
    @State private var photoErrorMessage: String?
    @FocusState private var isInputFocused: Bool

    var body: some View {
        let scanSessionID = scannerSessionID

        ZStack {
            if useManualInput {
                Form {
                    Section {
                        TextField("mankaiLinkPlaceholder", text: $linkInput, axis: .vertical)
                            .lineLimit(3...8).keyboardType(.URL).textInputAutocapitalization(.never)
                            .autocorrectionDisabled().focused($isInputFocused)
                            .submitLabel(.continue).onSubmit { openLinks([linkInput]) }
                    } footer: {
                        Text("mankaiLinkHint")
                    }
                }
            } else if let errorMessage {
                ContentUnavailableView {
                    Label("scanQRCode", systemImage: "qrcode.viewfinder")
                } description: {
                    Text(errorMessage)
                } actions: {
                    if !cameraAccessDenied { Button("retry") { Task { await prepareCamera() } } }
                }
            } else if cameraAuthorized {
                QRCodeScannerView(
                    isScanning: isScanning, isTorchOn: isTorchOn,
                    onSuccess: { code in
                        guard isVisible, isScanning, !useManualInput, !didScanCode,
                            !showPhotoPicker, !isReadingPhoto, scannerSessionID == scanSessionID
                        else { return }
                        openLinks([code])
                    },
                    onFailure: {
                        guard isVisible, isScanning, !useManualInput, !didScanCode,
                            !showPhotoPicker, !isReadingPhoto, scannerSessionID == scanSessionID
                        else { return }
                        isScanning = false
                        errorMessage = String(localized: "failedToScanQRCode")
                    },
                    onTorchStateChange: { available, enabled in
                        guard isVisible, !useManualInput, scannerSessionID == scanSessionID else {
                            return
                        }
                        if isTorchAvailable != available { isTorchAvailable = available }
                        if isTorchActive != enabled { isTorchActive = enabled }
                        if !available, isTorchOn { isTorchOn = false }
                    }
                )
                .id(scannerSessionID).ignoresSafeArea(edges: .bottom)
                .overlay {
                    if isScanning {
                        Image("ScanIcon").resizable().scaledToFit().frame(width: 300, height: 300)
                            .foregroundStyle(.white.opacity(0.8)).allowsHitTesting(false)
                            .padding(.bottom, 100)
                    }
                }
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottom) { scannerOverlay }
        .navigationTitle(useManualInput ? Text("openLink") : Text("scanQRCode"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    toggleManualInput()
                } label: {
                    Image(systemName: useManualInput ? "qrcode.viewfinder" : "keyboard")
                }
            }

            if useManualInput {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button("continue") { openLinks([linkInput]) }
                        .disabled(linkInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .alert("invalidUrl", isPresented: $showInvalidLink) {
            if useManualInput {
                Button("ok", role: .cancel) { isInputFocused = true }
            } else {
                Button("retry", role: .cancel) {
                    showInvalidLink = false
                    didScanCode = false
                    Task { await prepareCamera() }
                }
            }
        } message: {
            Text("invalidMankaiLink")
        }
        .alert(
            "failedToScanQRCode",
            isPresented: Binding(
                get: { photoErrorMessage != nil }, set: { if !$0 { photoErrorMessage = nil } })
        ) {
            Button("ok", role: .cancel) {
                photoErrorMessage = nil
                Task { await prepareCamera() }
            }
        } message: {
            Text(photoErrorMessage ?? "")
        }
        .photosPicker(isPresented: $showPhotoPicker, selection: $selectedPhoto, matching: .images)
        .onChange(of: showPhotoPicker) { _, isPresented in
            if !isPresented, selectedPhoto == nil { Task { await prepareCamera() } }
        }
        .task(id: showPhotoPicker ? nil : selectedPhoto) {
            if !showPhotoPicker, let selectedPhoto { await importPhoto(selectedPhoto) }
        }
        .onAppear { isVisible = true }
        .task(id: isVisible) {
            guard isVisible else { return }
            didScanCode = false
            if useManualInput { isInputFocused = true } else { await prepareCamera() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await prepareCamera() } } else { isScanning = false }
        }
        .onDisappear {
            isVisible = false
            isScanning = false
            isTorchOn = false
            isTorchActive = false
            isTorchAvailable = false
            photoImportID = nil
            isReadingPhoto = false
            didScanCode = true
            isInputFocused = false
        }
    }

    @ViewBuilder private var scannerOverlay: some View {
        if !useManualInput {
            VStack(spacing: 20) {
                if cameraAuthorized, errorMessage == nil {
                    Text("mankaiQRCodeHint").font(.callout).multilineTextAlignment(.center)
                        .padding().adaptiveGlassBackground(in: RoundedRectangle(cornerRadius: 12))
                }

                let buttons = HStack(spacing: 20) {
                    if isTorchAvailable {
                        Button {
                            isTorchOn.toggle()
                        } label: {
                            Image(
                                systemName: isTorchActive
                                    ? "flashlight.on.fill" : "flashlight.off.fill"
                            )
                            .frame(width: 32, height: 32)

                        }
                        .tint(isTorchActive ? .yellow : nil).disabled(!isScanning)
                    }

                    Button {
                        isScanning = false
                        isTorchOn = false
                        showPhotoPicker = true
                    } label: {
                        Group {
                            if isReadingPhoto { ProgressView() } else { Image(systemName: "photo") }
                        }
                        .frame(width: 32, height: 32)
                    }
                    .disabled(isReadingPhoto || isPreparingCamera)
                }

                if #available(iOS 26.0, *) {
                    buttons.buttonStyle(.glass)
                } else {
                    buttons.buttonStyle(.bordered)
                }
            }
            .padding()
        }
    }

    private func toggleManualInput() {
        useManualInput.toggle()
        isScanning = false
        isTorchOn = false
        isTorchActive = false
        isTorchAvailable = false
        photoImportID = nil
        selectedPhoto = nil
        isReadingPhoto = false
        isInputFocused = useManualInput

        if !useManualInput {
            didScanCode = false
            Task { await prepareCamera() }
        }
    }

    private func openLinks(_ links: [String]) {
        guard !didScanCode else { return }
        isScanning = false
        isTorchOn = false

        let urls = links.compactMap { link -> URL? in
            let address = link.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let url = URL(string: address), url.scheme?.lowercased() == "mankai",
                url.host?.isEmpty == false
            else { return nil }
            return url
        }
        guard !urls.isEmpty else {
            showInvalidLink = true
            return
        }

        didScanCode = true
        isInputFocused = false
        onOpenLinks(urls)
    }

    private func importPhoto(_ photo: PhotosPickerItem) async {
        guard isVisible, !useManualInput else { return }
        let importID = UUID()
        photoImportID = importID
        isReadingPhoto = true
        isScanning = false
        isTorchOn = false

        defer {
            if photoImportID == importID {
                photoImportID = nil
                isReadingPhoto = false
                selectedPhoto = nil
            }
        }

        do {
            guard let data = try await photo.loadTransferable(type: Data.self) else {
                guard !Task.isCancelled, isVisible, photoImportID == importID else { return }
                photoErrorMessage = String(localized: "failedToLoadSelectedImage")
                return
            }

            try Task.checkCancellation()
            let detection = Task.detached(priority: .userInitiated) {
                try Task.checkCancellation()
                let request = VNDetectBarcodesRequest()
                request.symbologies = [.qr]
                try VNImageRequestHandler(data: data, options: [:]).perform([request])
                try Task.checkCancellation()
                return (request.results ?? []).compactMap(\.payloadStringValue)
            }
            let links = try await withTaskCancellationHandler {
                try await detection.value
            } onCancel: {
                detection.cancel()
            }

            guard !Task.isCancelled, isVisible, !useManualInput, photoImportID == importID else {
                return
            }
            guard !links.isEmpty else {
                photoErrorMessage = String(localized: "noQRCodeFoundInPhoto")
                return
            }

            openLinks(links)
        } catch {
            guard !Task.isCancelled, isVisible, photoImportID == importID else { return }
            photoErrorMessage = String(localized: "failedToScanQRCode")
        }
    }

    private func prepareCamera() async {
        guard isVisible, !useManualInput, !didScanCode, !isPreparingCamera, !showPhotoPicker,
            selectedPhoto == nil, !isReadingPhoto, photoErrorMessage == nil, !showInvalidLink
        else { return }
        isPreparingCamera = true
        defer { isPreparingCamera = false }

        isScanning = false
        isTorchOn = false
        isTorchAvailable = false
        cameraAuthorized = false
        errorMessage = nil
        cameraAccessDenied = false

        guard AVCaptureDevice.default(for: .video) != nil else {
            errorMessage = String(localized: "cameraUnavailable")
            return
        }

        let authorized: Bool
        switch AVCaptureDevice.authorizationStatus(for: .video) { case .authorized:
            authorized = true
            case .notDetermined: authorized = await AVCaptureDevice.requestAccess(for: .video)
            default: authorized = false
        }

        guard !Task.isCancelled, isVisible, !useManualInput, !didScanCode, !showPhotoPicker,
            selectedPhoto == nil, !isReadingPhoto
        else { return }

        cameraAuthorized = authorized
        cameraAccessDenied = !authorized
        if authorized {
            scannerSessionID = UUID()
            isScanning = scenePhase == .active
        } else {
            errorMessage = String(localized: "cameraAccessRequired")
        }
    }
}
