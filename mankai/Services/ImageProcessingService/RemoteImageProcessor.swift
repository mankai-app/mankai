//
//  RemoteImageProcessor.swift
//  mankai
//
//  Created by Travis XU on 28/9/2026.
//

import Combine
import CoreImage
import Foundation
import ReerCodable

@Codable struct RemoteMetadata {
    let id: String
    let name: String?
    let version: String?
    let description: String?
    @DecodingDefault([]) let authors: [String]
    let repository: String?
    @DecodingDefault(false) let authenticationEnabled: Bool
    @DecodingDefault([]) let configs: [Config]
    let localizations: [String: RemoteLocalization]?
}

struct RemoteLocalization: Codable {
    var name: String?
    var description: String?
    var authors: [String]?
    var repository: String?
}

final class RemoteImageProcessor: ImageProcessor, @unchecked Sendable {
    static let type = "remote"
    static let titleKey: LocalizedStringResource = "remoteImageProcessor"
    static let descriptionKey: LocalizedStringResource = "remoteImageProcessorDescription"

    let objectWillChange = ObservableObjectPublisher()
    let isFast = false

    let instanceID: String
    let serverURL: String
    private let metadata: RemoteMetadata
    @MainActor private var storedConfigValues: [ConfigValue]
    @MainActor private var storedCredentials: JWTAuthSession.Credentials?
    @MainActor private var storedTokens: JWTAuthSession.Tokens?

    @MainActor private lazy var authManager: AuthManager = {
        let session: JWTAuthSession? =
            if authenticationEnabled, let storedCredentials, let storedTokens {
                JWTAuthSession(credentials: storedCredentials, tokens: storedTokens)
            } else { nil }

        return AuthManager(serverURL: serverURL, session: session) { [weak self] session, _ in
            self?.sessionDidChange(session as? JWTAuthSession)
        }
    }()

    private var localization: RemoteLocalization? {
        metadata.localizations?.localization(for: Bundle.main.preferredLocalizations.first)
    }

    var title: String { (localization?.name ?? metadata.name ?? metadata.id).pluginLocalized }
    var description: String {
        (localization?.description ?? metadata.description)?.pluginLocalized
            ?? String(localized: Self.descriptionKey)
    }

    var remoteID: String { metadata.id }
    var version: String? { metadata.version }
    var authors: [String] { (localization?.authors ?? metadata.authors).map(\.pluginLocalized) }
    var repository: String? { localization?.repository ?? metadata.repository }
    var authenticationEnabled: Bool { metadata.authenticationEnabled }

    @MainActor var username: String? {
        (authManager.session as? JWTAuthSession)?.credentials.identifier
    }

    @MainActor var configs: [Config] {
        metadata.configs.localized(for: Bundle.main.preferredLocalizations.first)
    }

    @MainActor private init(
        instanceID: String, serverURL: String, metadata: RemoteMetadata,
        configValues: [ConfigValue], credentials: JWTAuthSession.Credentials? = nil,
        tokens: JWTAuthSession.Tokens? = nil
    ) {
        self.instanceID = instanceID
        self.serverURL = serverURL
        self.metadata = metadata
        storedConfigValues = configValues
        storedCredentials = credentials
        storedTokens = credentials == nil ? nil : tokens
    }

    /// Fetches and validates the server metadata at the supplied URL.
    @MainActor static func fromURL(_ urlString: String) async throws -> Self {
        guard
            let metadataURL = URL.normalizedHTTPURL(
                urlString, allowsQuery: true, allowsFragment: true)
        else { throw MankaiErrorCode.imageProcessingRemoteInvalidURL.makeError() }

        let (data, response) = try await URLSession.shared.data(from: metadataURL)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw MankaiErrorCode.imageProcessingRemoteInvalidResponse.makeError()
        }
        guard (200...299).contains(httpResponse.statusCode) else {
            let responseMessage = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            throw MankaiErrorCode.imageProcessingRemoteRequestFailed.makeError(
                messageOverride: responseMessage?.isEmpty == false ? responseMessage : nil,
                additionalUserInfo: [MankaiErrorUserInfoKey.httpStatusCode: httpResponse.statusCode]
            )
        }

        let metadata: RemoteMetadata
        do { metadata = try RemoteMetadata.decoded(from: data) } catch {
            throw MankaiErrorCode.imageProcessingRemoteInvalidMetadata.makeError(
                underlyingError: error)
        }
        let id = metadata.id.trimmingCharacters(in: .whitespacesAndNewlines)
        let controls = metadata.configs.controls
        let configKeys = controls.map(\.key)
        let rootKeys = metadata.configs.map(\.key)
        guard !id.isEmpty, configKeys.allSatisfy({ !$0.isEmpty }),
            Set(configKeys).count == configKeys.count, Set(rootKeys).count == rootKeys.count
        else { throw MankaiErrorCode.imageProcessingRemoteInvalidMetadata.makeError() }

        var components = URLComponents(url: metadataURL, resolvingAgainstBaseURL: false)
        let queryItems = components?.queryItems ?? []
        components?.queryItems = nil
        components?.fragment = nil
        guard var baseURL = components?.string else {
            throw MankaiErrorCode.imageProcessingRemoteInvalidURL.makeError()
        }
        while baseURL.hasSuffix("/") { baseURL.removeLast() }

        let configByKey = Dictionary(uniqueKeysWithValues: controls.map { ($0.key, $0) })
        let queryValues = queryItems.compactMap { item -> ConfigValue? in
            guard let config = configByKey[item.name],
                let parsedValue = Config.Value(string: item.value ?? "", for: config.type)
            else { return nil }
            return ConfigValue(key: config.key, value: parsedValue)
        }

        return Self(
            instanceID: UUID().uuidString, serverURL: baseURL, metadata: metadata,
            configValues: queryValues)
    }

    @MainActor func makeModel(id: String, order: Int, isEnabled: Bool) -> ImageProcessorModel {
        ImageProcessorModel(
            id: id, type: Self.type, order: order, isEnabled: isEnabled,
            configuration: .init(
                remote: .init(
                    serverURL: serverURL, metadata: metadata, configValues: storedConfigValues,
                    username: storedCredentials?.identifier, password: storedCredentials?.password,
                    authTokens: storedTokens)))
    }

    @MainActor static func fromDataModel(_ model: ImageProcessorModel) throws -> any ImageProcessor
    {
        guard let config = model.configuration.remote else {
            throw MankaiErrorCode.imageProcessingInvalidConfiguration.makeError()
        }
        let credentials: JWTAuthSession.Credentials? =
            if let username = config.username, !username.isEmpty, let password = config.password,
                !password.isEmpty
            { .init(identifier: username, password: password) } else { nil }
        return Self(
            instanceID: model.id, serverURL: config.serverURL, metadata: config.metadata,
            configValues: config.configValues, credentials: credentials, tokens: config.authTokens)
    }

    @MainActor func getConfig(_ key: String) -> Config.Value? {
        return storedConfigValues.first(where: { $0.key == key })?.value
    }

    @MainActor func setConfig(key: String, value: Config.Value) throws {
        guard metadata.configs.controls.contains(where: { $0.key == key }) else {
            throw MankaiErrorCode.imageProcessingInvalidConfiguration.makeError()
        }

        storedConfigValues.removeAll { $0.key == key }
        storedConfigValues.append(ConfigValue(key: key, value: value))
        objectWillChange.send()
        ImageProcessingService.shared.update(id: instanceID, processor: self)
    }

    @MainActor func resetConfigs() throws {
        storedConfigValues = []
        objectWillChange.send()
        ImageProcessingService.shared.update(id: instanceID, processor: self)
    }

    @MainActor func login(username: String, password: String) async throws {
        guard authenticationEnabled else {
            throw MankaiErrorCode.imageProcessingInvalidConfiguration.makeError()
        }

        let credentials = JWTAuthSession.Credentials(identifier: username, password: password)
        let session = try await JWTAuthSession.signIn(credentials, serverURL: serverURL)
        try Task.checkCancellation()

        try saveAuthentication(credentials: credentials, tokens: session.tokens)
        authManager.setSession(session)
    }

    @MainActor func logout() {
        do {
            try saveAuthentication(credentials: nil, tokens: nil)
            authManager.clearAuthentication()
        } catch { ImageProcessingService.shared.errorMessage = error.localizedDescription }
    }

    @MainActor private func sessionDidChange(_ session: JWTAuthSession?) {
        let tokens = session?.tokens
        if tokens != storedTokens {
            do { try saveAuthentication(credentials: storedCredentials, tokens: tokens) } catch {
                ImageProcessingService.shared.errorMessage = error.localizedDescription
            }
        }

        objectWillChange.send()
    }

    @MainActor private func saveAuthentication(
        credentials: JWTAuthSession.Credentials?, tokens: JWTAuthSession.Tokens?
    ) throws {
        let previousCredentials = storedCredentials
        let previousTokens = storedTokens
        storedCredentials = credentials
        storedTokens = tokens
        do { try ImageProcessingService.shared.saveProcessor(self, id: instanceID) } catch {
            storedCredentials = previousCredentials
            storedTokens = previousTokens
            throw error
        }
    }

    func process(image: CIImage, pointSize: CGSize) async throws -> CIImage {
        try Task.checkCancellation()
        let imageData = try Self.pngData(for: image)
        let multipartForm = try await MainActor.run {
            let context = ProcessContext(
                pointSize: .init(width: Double(pointSize.width), height: Double(pointSize.height)))

            var form = MultipartFormData()
            try form.addJSON(storedConfigValues, name: "configs")
            try form.addJSON(context, name: "context")
            form.addFile(imageData, name: "image", filename: "image.png", contentType: "image/png")
            return form
        }

        let result = try await request(
            body: multipartForm.encodedData(), contentType: multipartForm.contentType)

        try Task.checkCancellation()
        guard
            result.1.value(forHTTPHeaderField: "Content-Type")?.lowercased().hasPrefix("image/")
                == true,
            let processedImage = CIImage(data: result.0, options: [.applyOrientationProperty: true])
        else { throw MankaiErrorCode.imageProcessingRemoteInvalidResponse.makeError() }
        return processedImage
    }

    @MainActor private func request(body: Data, contentType: String) async throws -> (
        Data, HTTPURLResponse
    ) {
        if authenticationEnabled && !authManager.loggedIn {
            guard let storedCredentials else {
                throw MankaiErrorCode.authMissingCredentialsOrServerUrl.makeError()
            }
            try await JWTAuthSession.signIn(storedCredentials, using: authManager)
        }

        return try await authManager.request(
            method: "POST", path: "/process", body: body, contentType: contentType)
    }

    private static func pngData(for image: CIImage) throws -> Data {
        let extent = image.extent.integral
        guard !extent.isEmpty, !extent.isInfinite, !extent.isNull,
            let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
            let data = renderingContext.pngRepresentation(
                of: image, format: .RGBA8, colorSpace: colorSpace)
        else { throw MankaiErrorCode.imageProcessingFailedToRender.makeError() }
        return data
    }

    private static let renderingContext = CIContext(options: [.cacheIntermediates: false])

    private struct ProcessContext: Codable {
        let pointSize: PointSize

        struct PointSize: Codable {
            let width: Double
            let height: Double
        }
    }
}

@MainActor extension RemoteImageProcessor: Configurable {}
