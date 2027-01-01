//
//  CoreMLImageProcessor.swift
//  mankai
//
//  Created by Travis XU on 24/12/2026.
//

import Combine
import CoreImage
import Foundation
import ReerCodable

final class CoreMLImageProcessor: ImageProcessor, @unchecked Sendable {
    static let type = "coreml"
    static let titleKey: LocalizedStringResource = "coreml"
    static let descriptionKey: LocalizedStringResource = "coremlDescription"

    let objectWillChange = ObservableObjectPublisher()
    let isFast = false

    let instanceID: String
    let metadata: CoreMLModelMetadata
    @MainActor private(set) var threshold: Double

    var modelID: String { metadata.id }
    var modelType: CoreMLModelMetadata.ModelType { metadata.resolvedType }
    var speed: CoreMLModelMetadata.Speed? { metadata.speed }
    var title: String { metadata.localizedName }
    var description: String { metadata.localizedDescription }

    @MainActor var configs: [Config] {
        guard modelType == .upscale else { return [] }
        return [
            try! Config(
                type: .select, key: "threshold", name: String(localized: "upscaleSensitivity"),
                description: String(localized: "upscaleSensitivityDescription"),
                defaultValue: .string(Sensitivity.balanced.localizedName),
                choices: .init(values: Sensitivity.allCases.map(\.localizedName)))
        ]
    }

    @MainActor init(
        instanceID: String = UUID().uuidString, metadata: CoreMLModelMetadata,
        threshold: Double? = nil
    ) {
        self.instanceID = instanceID
        self.metadata = metadata
        self.threshold = threshold ?? Sensitivity.balanced.threshold
    }

    @MainActor static func fromURL(_ urlString: String) async throws -> Self {
        guard let url = URL.normalizedHTTPURL(urlString, allowsQuery: true, allowsFragment: true)
        else { throw MankaiErrorCode.imageProcessingRemoteInvalidURL.makeError() }

        let (data, response) = try await URLSession.shared.data(from: url)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw MankaiErrorCode.imageProcessingRemoteInvalidResponse.makeError()
        }
        guard (200...299).contains(httpResponse.statusCode) else {
            let responseMessage = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            throw MankaiErrorCode.imageProcessingModelDownloadFailed.makeError(
                messageOverride: responseMessage?.isEmpty == false ? responseMessage : nil,
                additionalUserInfo: MankaiErrorUserInfoKey.httpResponseInfo(httpResponse))
        }

        let metadata: CoreMLModelMetadata
        do { metadata = try CoreMLModelMetadata.decoded(from: data) } catch {
            throw MankaiErrorCode.imageProcessingInvalidConfiguration.makeError(
                underlyingError: error)
        }

        return Self(metadata: metadata)
    }

    @MainActor func getConfig(_ key: String) -> Config.Value? {
        guard modelType == .upscale, key == "threshold" else { return nil }
        return .string(Sensitivity(threshold).localizedName)
    }

    @MainActor func setConfig(key: String, value: Config.Value) throws {
        guard modelType == .upscale, key == "threshold", let value = value.stringValue,
            let sensitivity = Sensitivity.allCases.first(where: { $0.localizedName == value })
        else { throw MankaiErrorCode.imageProcessingInvalidConfiguration.makeError() }

        threshold = sensitivity.threshold
        objectWillChange.send()
        ImageProcessingService.shared.update(id: instanceID, processor: self)
    }

    @MainActor func resetConfigs() throws {
        guard modelType == .upscale else { return }
        threshold = Sensitivity.balanced.threshold
        objectWillChange.send()
        ImageProcessingService.shared.update(id: instanceID, processor: self)
    }

    @MainActor func makeModel(id: String, order: Int, isEnabled: Bool) -> ImageProcessorModel {
        ImageProcessorModel(
            id: id, type: Self.type, order: order, isEnabled: isEnabled,
            configuration: .init(
                coreML: .init(
                    metadata: metadata, threshold: modelType == .upscale ? threshold : nil)))
    }

    @MainActor static func fromDataModel(_ model: ImageProcessorModel) throws -> any ImageProcessor
    {
        guard let config = model.configuration.coreML else {
            throw MankaiErrorCode.imageProcessingInvalidConfiguration.makeError()
        }

        let threshold: Double?
        if config.metadata.resolvedType == .upscale {
            guard let storedThreshold = config.threshold, storedThreshold.isFinite,
                storedThreshold > 0
            else { throw MankaiErrorCode.imageProcessingInvalidConfiguration.makeError() }
            threshold = storedThreshold
        } else {
            threshold = nil
        }

        return Self(instanceID: model.id, metadata: config.metadata, threshold: threshold)
    }

    func process(image: CIImage, pointSize: CGSize) async throws -> CIImage {
        try Task.checkCancellation()

        if modelType == .upscale {
            let threshold = await MainActor.run { self.threshold }
            guard threshold.isFinite, threshold > 0,
                let maxPixelSize = Self.maxPixelSize(for: pointSize, multiplier: CGFloat(threshold))
            else { return image }

            let sourceMaxPixelSize = Swift.max(image.extent.width, image.extent.height)
            guard sourceMaxPixelSize.isFinite, sourceMaxPixelSize > 0,
                sourceMaxPixelSize < maxPixelSize
            else { return image }
        }

        return try await CoreMLImageModel.shared(for: metadata.id)
            .process(image, metadata: metadata)
    }

    private enum Sensitivity: CaseIterable {
        case veryLow
        case low
        case balanced
        case high
        case maximum

        init(_ threshold: Double) {
            switch threshold { case ..<0.75: self = .veryLow case ..<1.25: self = .low case ..<1.75:
                self = .balanced
                case ..<2.25: self = .high
                default: self = .maximum
            }
        }

        var threshold: Double {
            switch self { case .veryLow: 0.5 case .low: 1 case .balanced: 1.5 case .high: 2
                case .maximum: 2.5
            }
        }

        var localizedName: String {
            switch self { case .veryLow: String(localized: "upscaleSensitivityVeryLow") case .low:
                String(localized: "upscaleSensitivityLow")
                case .balanced: String(localized: "upscaleSensitivityBalanced")
                case .high: String(localized: "upscaleSensitivityHigh")
                case .maximum: String(localized: "upscaleSensitivityMaximum")
            }
        }
    }
}

@MainActor extension CoreMLImageProcessor: Configurable {}
