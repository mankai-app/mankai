//
//  CoreMLImageModel.swift
//  mankai
//
//  Created by Travis XU on 24/12/2026.
//

import CoreGraphics
import CoreImage
import CoreML
import CoreVideo
import Foundation
import ZIPFoundation

struct CoreMLModelMetadata: Codable, Sendable, Equatable, Identifiable {
    enum ModelType: String, Codable, Sendable, Equatable {
        case general
        case upscale
    }

    enum Speed: String, Codable, Sendable, Equatable {
        case fast
        case medium
        case slow

        var localizedName: String {
            switch self { case .fast: String(localized: "fast") case .medium:
                String(localized: "medium")
                case .slow: String(localized: "slow")
            }
        }
    }

    struct Localization: Codable, Sendable, Equatable {
        var name: String?
        var description: String?
    }

    var id: String
    var type: ModelType?
    var name: String?
    var description: String?
    var localizations: [String: Localization]?
    var contextPixel: Int?
    var speed: Speed?
    var mlpackage: String?
    var downloadUrl: String?

    var resolvedType: ModelType { type ?? .general }

    private var localization: Localization? {
        localizations?.localization(for: Bundle.main.preferredLocalizations.first)
    }

    var localizedName: String { localization?.name ?? name ?? id }
    var localizedDescription: String { localization?.description ?? description ?? "" }
}

actor CoreMLImageModel {
    private static let defaultContextPixel = 16
    private static let tileBatchSize = 4
    private static let unloadDelay: Duration = .seconds(600)

    static let remoteModelsURL = URL(
        string: "https://cdn.jsdelivr.net/gh/mankai-app/upscale@dist/models.json")!

    private static let registryLock = NSLock()
    private nonisolated(unsafe) static var instances: [String: CoreMLImageModel] = [:]

    static func shared(for modelID: String) -> CoreMLImageModel {
        registryLock.withLock {
            if let existing = instances[modelID] { return existing }
            let instance = CoreMLImageModel(modelID: modelID)
            instances[modelID] = instance
            return instance
        }
    }

    static var compiledCacheDirectory: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("mlmodelcs", isDirectory: true)
    }

    static func compiledCacheSize() async -> Int64 {
        await Task.detached(priority: .userInitiated) {
            guard let directory = compiledCacheDirectory else { return Int64(0) }
            let fm = FileManager.default
            guard fm.fileExists(atPath: directory.path) else { return Int64(0) }
            let size = (try? fm.allocatedSizeOfDirectory(at: directory)) ?? 0
            return Int64(size)
        }
        .value
    }

    static func clearCompiledCache() async {
        let loadedInstances = registryLock.withLock { Array(instances.values) }
        for instance in loadedInstances { await instance.unloadImmediately() }

        await Task.detached(priority: .userInitiated) {
            guard let directory = compiledCacheDirectory else { return }
            let fm = FileManager.default
            guard fm.fileExists(atPath: directory.path) else { return }
            do {
                let contents = try fm.contentsOfDirectory(
                    at: directory, includingPropertiesForKeys: nil)
                for url in contents { try fm.removeItem(at: url) }
            } catch {
                Logger.coreMLImageProcessor.error("Failed to clear model cache", error: error)
            }
        }
        .value
    }

    static func fetchRemoteModels(from url: URL = remoteModelsURL) async throws
        -> [CoreMLModelMetadata]
    {
        let (data, response) = try await URLSession.shared.data(from: url)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw MankaiErrorCode.imageProcessingModelDownloadFailed.makeError()
        }

        let decoder = JSONDecoder()
        if let models = try? decoder.decode([CoreMLModelMetadata].self, from: data) {
            return models
        }

        struct Response: Decodable { let models: [CoreMLModelMetadata] }
        return try decoder.decode(Response.self, from: data).models
    }

    static func localModels() -> [CoreMLModelMetadata] {
        let fm = FileManager.default
        guard let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first else {
            return []
        }
        let modelsDir = docs.appendingPathComponent("models", isDirectory: true)
        guard
            let folders = try? fm.contentsOfDirectory(
                at: modelsDir, includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles])
        else { return [] }

        return folders.compactMap { folder -> CoreMLModelMetadata? in
            guard (try? folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            else { return nil }

            let jsonURL = folder.appendingPathComponent("model.json")
            if let data = try? Data(contentsOf: jsonURL) {
                if let metadata = try? JSONDecoder().decode(CoreMLModelMetadata.self, from: data) {
                    return metadata
                }

                Logger.coreMLImageProcessor.warning(
                    "Failed to decode model.json in '\(folder.lastPathComponent)'")
                return nil
            }

            let id = folder.lastPathComponent
            let expectedPackage = folder.appendingPathComponent("\(id).mlpackage")
            var isDirectory: ObjCBool = false
            if fm.fileExists(atPath: expectedPackage.path, isDirectory: &isDirectory),
                isDirectory.boolValue
            {
                return CoreMLModelMetadata(id: id)
            }
            return nil
        }
    }

    private struct Runtime: @unchecked Sendable {
        let model: MLModel
        let ciContext: CIContext
        let inputName: String
        let outputName: String
        let inputWidth: Int
        let inputHeight: Int
        let outputWidth: Int
        let outputHeight: Int
        let isGrayscaleInput: Bool

        var scaleX: CGFloat { CGFloat(outputWidth) / CGFloat(inputWidth) }
        var scaleY: CGFloat { CGFloat(outputHeight) / CGFloat(inputHeight) }
    }

    private struct Tile {
        let input: any MLFeatureProvider
        let contentX: Int
        let contentY: Int
        let contentWidth: Int
        let contentHeight: Int
        let inputX: Int
        let inputY: Int
    }

    let modelID: String

    private var runtime: Runtime?
    private var activeOperations = 0
    private var pendingUnloadTask: Task<Void, Never>?
    private let loadRegistry = AsyncLoadRegistry<Runtime>()

    private init(modelID: String) { self.modelID = modelID }

    func unloadImmediately() {
        pendingUnloadTask?.cancel()
        pendingUnloadTask = nil
        runtime = nil
    }

    func process(_ image: CIImage, metadata: CoreMLModelMetadata) async throws -> CIImage {
        try Task.checkCancellation()
        activeOperations += 1
        pendingUnloadTask?.cancel()
        pendingUnloadTask = nil
        defer {
            activeOperations -= 1
            if activeOperations == 0 { scheduleUnloadIfNeeded() }
        }

        let runtime = try await loadRuntimeIfNeeded(metadata: metadata)
        try Task.checkCancellation()

        let tileWidth = runtime.inputWidth
        let tileHeight = runtime.inputHeight
        let context = try Self.resolveContext(
            requested: metadata.contextPixel, tileWidth: tileWidth, tileHeight: tileHeight)
        let sourceBounds = try Self.pixelBounds(for: image)
        let sourceWidth = Int(sourceBounds.width)
        let sourceHeight = Int(sourceBounds.height)
        let contentStepX = tileWidth - (2 * context)
        let contentStepY = tileHeight - (2 * context)
        let outputBounds = CGRect(
            x: 0, y: 0, width: (CGFloat(sourceWidth) * runtime.scaleX).rounded(),
            height: (CGFloat(sourceHeight) * runtime.scaleY).rounded())

        let source = image.clampedToExtent().cropped(to: sourceBounds)
            .transformed(
                by: CGAffineTransform(
                    translationX: -sourceBounds.origin.x, y: -sourceBounds.origin.y))
        let paddedSource = source.clampedToExtent()

        let tileRect = CGRect(x: 0, y: 0, width: CGFloat(tileWidth), height: CGFloat(tileHeight))
        let pixelFormat: OSType =
            runtime.isGrayscaleInput ? kCVPixelFormatType_OneComponent8 : kCVPixelFormatType_32BGRA
        let colorSpace =
            runtime.isGrayscaleInput
            ? CGColorSpaceCreateDeviceGray() : CGColorSpace(name: CGColorSpace.sRGB)

        var stitchedImage: CIImage?
        var tileBatch: [Tile] = []
        tileBatch.reserveCapacity(Self.tileBatchSize)

        for y in Swift.stride(from: 0, to: sourceHeight, by: contentStepY) {
            let contentHeight = min(contentStepY, sourceHeight - y)
            let inputY = max(-context, min(y - context, sourceHeight + context - tileHeight))

            for x in Swift.stride(from: 0, to: sourceWidth, by: contentStepX) {
                try Task.checkCancellation()

                let contentWidth = min(contentStepX, sourceWidth - x)
                let inputX = max(-context, min(x - context, sourceWidth + context - tileWidth))
                let tileBounds = CGRect(
                    x: CGFloat(inputX), y: CGFloat(inputY), width: CGFloat(tileWidth),
                    height: CGFloat(tileHeight))
                let tile = paddedSource.cropped(to: tileBounds)
                    .transformed(
                        by: CGAffineTransform(
                            translationX: -tileBounds.origin.x, y: -tileBounds.origin.y)
                    )
                    .cropped(to: tileRect)
                let inputBuffer = try makePixelBuffer(
                    width: tileWidth, height: tileHeight, pixelFormat: pixelFormat)

                runtime.ciContext.render(
                    tile, to: inputBuffer, bounds: tileRect, colorSpace: colorSpace)
                let provider = try MLDictionaryFeatureProvider(dictionary: [
                    runtime.inputName: MLFeatureValue(pixelBuffer: inputBuffer)
                ])

                tileBatch.append(
                    Tile(
                        input: provider, contentX: x, contentY: y, contentWidth: contentWidth,
                        contentHeight: contentHeight, inputX: inputX, inputY: inputY))

                if tileBatch.count == Self.tileBatchSize {
                    stitchedImage = try processBatch(
                        tileBatch, with: runtime, over: stitchedImage, context: context,
                        outputBounds: outputBounds)
                    tileBatch.removeAll(keepingCapacity: true)
                }
            }
        }

        if !tileBatch.isEmpty {
            stitchedImage = try processBatch(
                tileBatch, with: runtime, over: stitchedImage, context: context,
                outputBounds: outputBounds)
        }

        guard let stitchedImage else {
            throw MankaiErrorCode.imageProcessingInvalidInputImage.makeError()
        }
        return stitchedImage.cropped(to: outputBounds)
    }

    // MARK: - Batch Prediction & Stitching

    private func processBatch(
        _ tiles: [Tile], with runtime: Runtime, over stitchedImage: CIImage?, context: Int,
        outputBounds: CGRect
    ) throws -> CIImage? {
        try Task.checkCancellation()

        let predictions = try runtime.model.predictions(
            fromBatch: MLArrayBatchProvider(array: tiles.map(\.input)))
        try Task.checkCancellation()

        guard predictions.count == tiles.count else {
            throw MankaiErrorCode.imageProcessingModelPredictionFailed.makeError()
        }

        let blendX = CGFloat(context) * runtime.scaleX
        let blendY = CGFloat(context) * runtime.scaleY
        var result = stitchedImage

        for (index, tile) in tiles.enumerated() {
            try Task.checkCancellation()
            guard let value = predictions.features(at: index).featureValue(for: runtime.outputName),
                let pixelBuffer = value.imageBufferValue
            else { throw MankaiErrorCode.imageProcessingModelUnsupportedType.makeError() }

            let outputTile = extendedOutput(
                from: CIImage(cvPixelBuffer: pixelBuffer), tile: tile, runtime: runtime,
                blendX: blendX, blendY: blendY, outputBounds: outputBounds)
            result = stitch(
                outputTile, over: result, tile: tile, runtime: runtime, blendX: blendX,
                blendY: blendY)
        }

        return result
    }

    private func extendedOutput(
        from tileImage: CIImage, tile: Tile, runtime: Runtime, blendX: CGFloat, blendY: CGFloat,
        outputBounds: CGRect
    ) -> CIImage {
        let contentBounds = CGRect(
            x: CGFloat(tile.contentX) * runtime.scaleX, y: CGFloat(tile.contentY) * runtime.scaleY,
            width: CGFloat(tile.contentWidth) * runtime.scaleX,
            height: CGFloat(tile.contentHeight) * runtime.scaleY)
        let modelBounds = CGRect(
            x: CGFloat(tile.inputX) * runtime.scaleX, y: CGFloat(tile.inputY) * runtime.scaleY,
            width: CGFloat(runtime.outputWidth), height: CGFloat(runtime.outputHeight))
        let extendedBounds = contentBounds.insetBy(dx: -blendX, dy: -blendY)
            .intersection(modelBounds).intersection(outputBounds)
        let localBounds = extendedBounds.offsetBy(
            dx: -CGFloat(tile.inputX) * runtime.scaleX, dy: -CGFloat(tile.inputY) * runtime.scaleY)

        return tileImage.cropped(to: localBounds)
            .transformed(
                by: CGAffineTransform(
                    translationX: CGFloat(tile.inputX) * runtime.scaleX,
                    y: CGFloat(tile.inputY) * runtime.scaleY))
    }

    private func stitch(
        _ outputTile: CIImage, over stitchedImage: CIImage?, tile: Tile, runtime: Runtime,
        blendX: CGFloat, blendY: CGFloat
    ) -> CIImage {
        guard let stitchedImage else { return outputTile }
        guard blendX > 0 || blendY > 0 else { return outputTile.composited(over: stitchedImage) }

        let bounds = outputTile.extent
        let contentMinX = CGFloat(tile.contentX) * runtime.scaleX
        let contentMinY = CGFloat(tile.contentY) * runtime.scaleY
        var mask: CIImage?

        if blendX > 0, bounds.minX < contentMinX {
            mask = smoothGradient(
                from: CGPoint(x: bounds.minX, y: bounds.midY),
                to: CGPoint(x: min(bounds.maxX, contentMinX + blendX), y: bounds.midY),
                bounds: bounds)
        }
        if blendY > 0, bounds.minY < contentMinY,
            let bottomMask = smoothGradient(
                from: CGPoint(x: bounds.midX, y: bounds.minY),
                to: CGPoint(x: bounds.midX, y: min(bounds.maxY, contentMinY + blendY)),
                bounds: bounds)
        {
            mask =
                mask.map {
                    $0.applyingFilter(
                        "CIMultiplyCompositing",
                        parameters: [kCIInputBackgroundImageKey: bottomMask]
                    )
                    .cropped(to: bounds)
                } ?? bottomMask
        }

        guard let mask else { return outputTile.composited(over: stitchedImage) }
        return
            outputTile.applyingFilter(
                "CIBlendWithMask",
                parameters: [kCIInputBackgroundImageKey: stitchedImage, kCIInputMaskImageKey: mask]
            )
            .cropped(to: stitchedImage.extent.union(outputTile.extent))
    }

    private func smoothGradient(from start: CGPoint, to end: CGPoint, bounds: CGRect) -> CIImage? {
        CIFilter(
            name: "CISmoothLinearGradient",
            parameters: [
                "inputPoint0": CIVector(cgPoint: start), "inputPoint1": CIVector(cgPoint: end),
                "inputColor0": CIColor(red: 0, green: 0, blue: 0),
                "inputColor1": CIColor(red: 1, green: 1, blue: 1)
            ])?
            .outputImage?
            .cropped(to: bounds)
    }

    // MARK: - Lazy Download, Compile & Load

    private func loadRuntimeIfNeeded(metadata: CoreMLModelMetadata) async throws -> Runtime {
        if let runtime { return runtime }
        let loaded = try await loadRegistry.value(for: modelID) {
            try await Self.prepareRuntime(metadata: metadata)
        }
        runtime = loaded
        return loaded
    }

    private static func prepareRuntime(metadata: CoreMLModelMetadata) async throws -> Runtime {
        try Task.checkCancellation()
        let fm = FileManager.default
        let packageName =
            metadata.mlpackage?.isEmpty == false ? metadata.mlpackage! : "\(metadata.id).mlpackage"

        guard let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first,
            let compiledCacheDirectory
        else { throw MankaiErrorCode.imageProcessingModelExtractionFailed.makeError() }

        let modelDir = docs.appendingPathComponent("models", isDirectory: true)
            .appendingPathComponent(metadata.id, isDirectory: true)
        let packageURL = modelDir.appendingPathComponent(packageName, isDirectory: true)
        let compiledURL = compiledCacheDirectory.appendingPathComponent(
            "\(metadata.id).mlmodelc", isDirectory: true)

        // 1. Download into <Documents>/models/<id>/ if needed.
        if !fm.fileExists(atPath: packageURL.path) {
            try await downloadAndInstall(
                metadata: metadata, modelDir: modelDir, packageName: packageName,
                packageURL: packageURL, compiledURL: compiledURL)
        }

        try Task.checkCancellation()

        // 2. Compile once into <Application Support>/mlmodelcs/<id>.mlmodelc.
        if !fm.fileExists(atPath: compiledURL.path) {
            try await compileAndCache(packageURL: packageURL, to: compiledURL)
        }

        try Task.checkCancellation()

        // 3. Load and auto-detect image input/output dimensions.
        let configuration = MLModelConfiguration()
        if #available(iOS 18.0, *) {
            var hints = MLOptimizationHints()
            hints.specializationStrategy = .fastPrediction
            configuration.optimizationHints = hints
        }
        let model = try await MLModel.load(contentsOf: compiledURL, configuration: configuration)

        let inputs = model.modelDescription.inputDescriptionsByName
        let outputs = model.modelDescription.outputDescriptionsByName
        guard inputs.count == 1, let input = inputs.first, input.value.type == .image,
            let inConstraint = input.value.imageConstraint, inConstraint.pixelsWide > 0,
            inConstraint.pixelsHigh > 0, outputs.count == 1, let output = outputs.first,
            output.value.type == .image, let outConstraint = output.value.imageConstraint,
            outConstraint.pixelsWide > 0, outConstraint.pixelsHigh > 0
        else {
            throw MankaiErrorCode.imageProcessingModelUnsupportedType.makeError(
                messageOverride: "Only single image input/output CoreML models are supported.")
        }

        return Runtime(
            model: model, ciContext: CIContext(options: [.cacheIntermediates: false]),
            inputName: input.key, outputName: output.key, inputWidth: inConstraint.pixelsWide,
            inputHeight: inConstraint.pixelsHigh, outputWidth: outConstraint.pixelsWide,
            outputHeight: outConstraint.pixelsHigh,
            isGrayscaleInput: inConstraint.pixelFormatType == kCVPixelFormatType_OneComponent8)
    }

    private static func downloadAndInstall(
        metadata: CoreMLModelMetadata, modelDir: URL, packageName: String, packageURL: URL,
        compiledURL: URL
    ) async throws {
        guard let urlString = metadata.downloadUrl, let url = URL(string: urlString) else {
            throw MankaiErrorCode.imageProcessingModelDownloadFailed.makeError(
                messageOverride: "Model '\(metadata.id)' has no downloadUrl.")
        }

        Logger.coreMLImageProcessor.info("Downloading CoreML model '\(metadata.id)'")
        let (tempURL, response) = try await URLSession.shared.download(from: url)
        defer { try? FileUtilities.removeIfPresent(at: tempURL) }

        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw MankaiErrorCode.imageProcessingModelDownloadFailed.makeError()
        }

        try Task.checkCancellation()
        try await Task.detached(priority: .utility) {
            let fm = FileManager.default
            let stagingDir = fm.temporaryDirectory.appendingPathComponent(
                "mankai-coreml-\(UUID().uuidString)", isDirectory: true)
            try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
            defer { try? FileUtilities.removeIfPresent(at: stagingDir) }

            try fm.unzipItem(at: tempURL, to: stagingDir)

            let extractedURL = stagingDir.appendingPathComponent(packageName, isDirectory: true)
            var isDirectory: ObjCBool = false
            guard extractedURL.pathExtension.lowercased() == "mlpackage",
                fm.fileExists(atPath: extractedURL.path, isDirectory: &isDirectory),
                isDirectory.boolValue
            else {
                throw MankaiErrorCode.imageProcessingModelExtractionFailed.makeError(
                    messageOverride: "Expected '\(packageName)' at archive root.")
            }

            try fm.createDirectory(at: modelDir, withIntermediateDirectories: true)
            try FileUtilities.removeIfPresent(at: packageURL)
            try fm.moveItem(at: extractedURL, to: packageURL)

            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            try encoder.encode(metadata)
                .write(to: modelDir.appendingPathComponent("model.json"), options: .atomic)
            try? FileUtilities.removeIfPresent(at: compiledURL)
        }
        .value
    }

    private static func compileAndCache(packageURL: URL, to compiledURL: URL) async throws {
        Logger.coreMLImageProcessor.info("Compiling CoreML model '\(packageURL.lastPathComponent)'")
        let tempCompiledURL = try await MLModel.compileModel(at: packageURL)
        do {
            let fm = FileManager.default
            var rootDir = compiledURL.deletingLastPathComponent()
            try fm.createDirectory(at: rootDir, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? rootDir.setResourceValues(values)

            try FileUtilities.removeIfPresent(at: compiledURL)
            try fm.moveItem(at: tempCompiledURL, to: compiledURL)
        } catch {
            try? FileUtilities.removeIfPresent(at: tempCompiledURL)
            throw MankaiErrorCode.imageProcessingModelCompilationFailed.makeError(
                underlyingError: error)
        }
    }

    // MARK: - Helpers

    private func scheduleUnloadIfNeeded() {
        guard runtime != nil, activeOperations == 0 else { return }
        pendingUnloadTask = Task { [weak self] in
            do { try await Task.sleep(for: Self.unloadDelay) } catch { return }
            await self?.unloadIfIdle()
        }
    }

    private func unloadIfIdle() {
        guard !Task.isCancelled, activeOperations == 0 else { return }
        pendingUnloadTask = nil
        runtime = nil
    }

    private func makePixelBuffer(width: Int, height: Int, pixelFormat: OSType) throws
        -> CVPixelBuffer
    {
        var pixelBuffer: CVPixelBuffer?
        let attributes: [String: Any] = [
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
            kCVPixelBufferMetalCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:]
        ]
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault, width, height, pixelFormat, attributes as CFDictionary,
            &pixelBuffer)
        guard status == kCVReturnSuccess, let pixelBuffer else {
            throw MankaiErrorCode.imageProcessingModelFailedToCreatePixelBuffer.makeError()
        }
        return pixelBuffer
    }

    private static func resolveContext(requested: Int?, tileWidth: Int, tileHeight: Int) throws
        -> Int
    {
        let maxValid = (min(tileWidth, tileHeight) - 1) / 2
        if let requested {
            guard requested >= 0, requested <= maxValid else {
                throw MankaiErrorCode.imageProcessingModelInvalidTileContext.makeError()
            }
            return requested
        }
        return min(defaultContextPixel, max(0, maxValid))
    }

    private static func pixelBounds(for image: CIImage) throws -> CGRect {
        let extent = image.extent.standardized
        guard extent.origin.x.isFinite, extent.origin.y.isFinite, extent.width.isFinite,
            extent.height.isFinite, extent.width > 0, extent.height > 0
        else { throw MankaiErrorCode.imageProcessingInvalidInputImage.makeError() }
        return extent.integral
    }
}
