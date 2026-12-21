//
//  ImageProcessingService.swift
//  mankai
//
//  Created by Travis XU on 26/9/2026.
//

import Combine
import CoreImage
import GRDB
import SwiftUI
import UIKit

struct ImageProcessorInstance: Identifiable {
    var id: String
    var order: Int
    var isEnabled: Bool
    var processor: any ImageProcessor

    var type: String { Swift.type(of: processor).type }
    var title: String { processor.title }
    var description: String { processor.description }

    @MainActor init(model: ImageProcessorModel) throws {
        id = model.id
        order = model.order
        isEnabled = model.isEnabled
        switch model.type { case UpscalingImageProcessor.type:
            processor = try UpscalingImageProcessor.fromDataModel(model)
            case DownsampleImageProcessor.type:
                processor = try DownsampleImageProcessor.fromDataModel(model)
            case MonochromeToneImageProcessor.type:
                processor = try MonochromeToneImageProcessor.fromDataModel(model)
            case ScanCleanupImageProcessor.type:
                processor = try ScanCleanupImageProcessor.fromDataModel(model)
            case PaperTintImageProcessor.type:
                processor = try PaperTintImageProcessor.fromDataModel(model)
            case RemoteImageProcessor.type:
                processor = try RemoteImageProcessor.fromDataModel(model)
            default: throw MankaiErrorCode.imageProcessingUnknownProcessorType.makeError()
        }
    }

    @MainActor func makeModel() -> ImageProcessorModel {
        processor.makeModel(id: id, order: order, isEnabled: isEnabled)
    }
}

/// Runs an ordered image pipeline. The shared service persists reader settings.
@MainActor final class ImageProcessingService: ObservableObject {
    static let shared = ImageProcessingService()

    @Published private(set) var processors: [ImageProcessorInstance] = []
    @Published var errorMessage: String?

    /// Emits when the processor list or an enabled processor's settings change.
    private(set) lazy var previewChanges: AnyPublisher<Void, Never> =
        $processors.map { processors in
            Publishers.MergeMany(
                processors.filter(\.isEnabled).map { $0.processor.objectWillChange }
            )
            .prepend(())
        }
        .switchToLatest().dropFirst().eraseToAnyPublisher()

    private let persistsProcessors: Bool
    private var database: DatabasePool? { persistsProcessors ? DbService.shared.appDb : nil }
    nonisolated private static let renderingContext = CIContext(options: [
        .cacheIntermediates: false
    ])

    /// Creates an in-memory pipeline from the supplied processor instances.
    init(processors: [ImageProcessorInstance]) {
        persistsProcessors = false
        self.processors = processors.sorted { ($0.order, $0.id) < ($1.order, $1.id) }
    }

    private init() {
        persistsProcessors = true
        guard let dbPool = database else {
            report(.imageProcessingDatabaseNotAvailable, context: "Loading image processors")
            return
        }
        do {
            let rows = try dbPool.read { db in
                try ImageProcessorModel.all().asRequest(of: Row.self).fetchAll(db)
            }
            processors =
                rows.compactMap { row in
                    do {
                        return try ImageProcessorInstance(model: ImageProcessorModel(row: row))
                    } catch {
                        let type: String = row["type"]
                        Logger.imageProcessingService.error(
                            "Failed to decode image processor \(type)", error: error)
                        errorMessage = error.localizedDescription
                        return nil
                    }
                }
                .sorted { ($0.order, $0.id) < ($1.order, $1.id) }
            Logger.imageProcessingService.info("Loaded \(processors.count) image processors")
        } catch {
            report(
                .imageProcessingFailedToLoad, context: "Loading image processors", underlying: error
            )
        }
    }

    @discardableResult func add(_ processor: any ImageProcessor) -> Bool {
        let type = Swift.type(of: processor).type
        let dbPool = database
        guard !persistsProcessors || dbPool != nil else {
            report(.imageProcessingDatabaseNotAvailable, context: "Adding image processor \(type)")
            return false
        }
        do {
            let order = (processors.map(\.order).max() ?? -1) + 1
            let model = processor.makeModel(id: UUID().uuidString, order: order, isEnabled: true)
            let instance = try ImageProcessorInstance(model: model)
            try dbPool?.write { db in try model.insert(db) }
            processors.append(instance)
            Logger.imageProcessingService.info("Added image processor \(type)")
            return true
        } catch {
            report(
                .imageProcessingFailedToSave, context: "Adding image processor \(type)",
                underlying: error)
            return false
        }
    }

    func processor<P: ImageProcessor>(id: String, as type: P.Type) -> P? {
        processors.first(where: { $0.id == id })?.processor as? P
    }

    func setEnabled(_ enabled: Bool, for id: String) {
        guard var instance = processors.first(where: { $0.id == id }) else { return }
        instance.isEnabled = enabled
        save(instance)
    }

    func update<P: ImageProcessor>(id: String, processor: P) {
        guard var current = processors.first(where: { $0.id == id && $0.type == P.type }) else {
            return
        }
        current.processor = processor
        save(current)
    }

    func saveProcessor(_ processor: any ImageProcessor, id: String) throws {
        guard let instance = processors.first(where: { $0.id == id }),
            instance.processor === processor
        else { throw MankaiErrorCode.imageProcessingInvalidConfiguration.makeError() }
        try persist(instance)
    }

    func remove(ids: [String]) {
        let dbPool = database
        guard !persistsProcessors || dbPool != nil else {
            report(.imageProcessingDatabaseNotAvailable, context: "Removing image processors")
            return
        }
        do {
            try dbPool?
                .write { db in for id in ids { _ = try ImageProcessorModel.deleteOne(db, key: id) }
                }
            processors.removeAll { ids.contains($0.id) }
            Logger.imageProcessingService.info("Removed \(ids.count) image processors")
        } catch {
            report(
                .imageProcessingFailedToSave, context: "Removing image processors",
                underlying: error)
        }
    }

    func moveProcessors(from offsets: IndexSet, to destination: Int) {
        guard offsets.allSatisfy(processors.indices.contains),
            (0...processors.count).contains(destination)
        else { return }

        var reordered = processors
        reordered.move(fromOffsets: offsets, toOffset: destination)
        for index in reordered.indices { reordered[index].order = index }
        do {
            let dbPool = database
            guard !persistsProcessors || dbPool != nil else {
                report(
                    .imageProcessingDatabaseNotAvailable, context: "Changing image processor order")
                return
            }
            let models = reordered.map { $0.makeModel() }
            try dbPool?.write { db in for model in models { try model.update(db) } }
            processors = reordered
            Logger.imageProcessingService.info("Changed image processor order")
        } catch {
            report(
                .imageProcessingFailedToSave, context: "Changing image processor order",
                underlying: error)
        }
    }

    /// A fast-only pipeline completes before the image is handed to the UI.
    /// Any slow processor allows a temporary source image and publishes the final result later.
    func load(data: Data) async -> (image: UIImage, processingTask: Task<UIImage?, Never>?)? {
        let pipeline = processors.filter(\.isEnabled).map(\.processor)

        guard !pipeline.isEmpty else {
            guard
                let image =
                    await Task.detached(
                        priority: .userInitiated, operation: { UIImage(data: data) }
                    )
                    .value
            else {
                Logger.imageProcessingService.error(
                    "Failed to decode source image",
                    error: MankaiErrorCode.imageProcessingInvalidInputImage.makeError())
                return nil
            }
            return (image, nil)
        }

        let task = Self.processingTask(
            data: data, with: pipeline, pointSize: UIApplication.windowBounds.size)

        if pipeline.allSatisfy(\.isFast) {
            if let final = await task.value { return (final, nil) }
            guard let source = UIImage(data: data) else {
                Logger.imageProcessingService.error(
                    "Failed to decode source image after processing failed",
                    error: MankaiErrorCode.imageProcessingInvalidInputImage.makeError())
                return nil
            }
            return (source, nil)
        }

        guard
            let source =
                await Task.detached(priority: .userInitiated, operation: { UIImage(data: data) })
                .value
        else {
            task.cancel()
            Logger.imageProcessingService.error(
                "Failed to decode temporary source image",
                error: MankaiErrorCode.imageProcessingInvalidInputImage.makeError())
            return nil
        }
        return (source, task)
    }

    /// Returns the final image and cancels processing when its caller is cancelled.
    func render(data: Data, pointSize: CGSize) async -> UIImage? {
        guard !Task.isCancelled else { return nil }

        let pipeline = processors.filter(\.isEnabled).map(\.processor)
        guard !pipeline.isEmpty else { return UIImage(data: data) }

        let task = Self.processingTask(data: data, with: pipeline, pointSize: pointSize)
        return await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
    }

    nonisolated private static func processingTask(
        data: Data, with pipeline: [any ImageProcessor], pointSize: CGSize
    ) -> Task<UIImage?, Never> {
        Task.detached(priority: .utility) {
            await process(data: data, with: pipeline, pointSize: pointSize)
        }
    }

    nonisolated private static func process(
        data: Data, with pipeline: [any ImageProcessor], pointSize: CGSize
    ) async -> UIImage? {
        Logger.imageProcessingService.debug("Running \(pipeline.count) image processors")
        guard var image = CIImage(data: data, options: [.applyOrientationProperty: true]) else {
            Logger.imageProcessingService.error(
                "Failed to decode source image",
                error: MankaiErrorCode.imageProcessingInvalidInputImage.makeError())
            return nil
        }
        do {
            for processor in pipeline {
                try Task.checkCancellation()
                image = try await processor.process(image: image, pointSize: pointSize)
            }
            try Task.checkCancellation()
        } catch is CancellationError { return nil } catch {
            Logger.imageProcessingService.error(
                "Failed to process reader image",
                error: MankaiErrorCode.imageProcessingFailed.makeError(underlyingError: error))
            return nil
        }

        guard let rendered = renderingContext.createCGImage(image, from: image.extent.integral)
        else {
            Logger.imageProcessingService.error(
                "Failed to render processed reader image",
                error: MankaiErrorCode.imageProcessingFailedToRender.makeError())
            return nil
        }
        return UIImage(cgImage: rendered)
    }

    private func save(_ instance: ImageProcessorInstance) {
        do {
            try persist(instance)
            if let index = processors.firstIndex(where: { $0.id == instance.id }) {
                processors[index] = instance
            }
        } catch {
            Logger.imageProcessingService.error(
                "Saving image processor \(instance.type)", error: error)
            errorMessage = error.localizedDescription
        }
    }

    private func persist(_ instance: ImageProcessorInstance) throws {
        let dbPool = database
        guard !persistsProcessors || dbPool != nil else {
            throw MankaiErrorCode.imageProcessingDatabaseNotAvailable.makeError()
        }
        let model = instance.makeModel()
        do { try dbPool?.write { db in try model.update(db) } } catch {
            throw MankaiErrorCode.imageProcessingFailedToSave.makeError(underlyingError: error)
        }
        Logger.imageProcessingService.debug("Saved image processor \(instance.type)")
    }

    private func report(_ code: MankaiErrorCode, context: String, underlying: Error? = nil) {
        let error = code.makeError(underlyingError: underlying)
        Logger.imageProcessingService.error(context, error: error)
        errorMessage = error.localizedDescription
    }

}
