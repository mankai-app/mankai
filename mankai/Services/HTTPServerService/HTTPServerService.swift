//
//  HTTPServerService.swift
//  mankai
//
//  Created by Travis XU on 20/12/2026.
//

import Combine
import Darwin
import FlyingFox
import Foundation
import Network
import SwiftUI
import UIKit

@MainActor final class HTTPServerService: ObservableObject {
    enum State: Equatable {
        case stopped
        case starting
        case running
        case stopping
        case retrying
    }

    typealias UploadCallback = @MainActor @Sendable (_ succeeded: Int, _ failed: Int) -> Void

    private struct Configuration: Sendable {
        let id = UUID()
        let port: UInt16
        let credentials: Data?
        let onUpload: UploadCallback
    }

    static let shared = HTTPServerService()

    @Published private(set) var state: State = .stopped
    @Published private(set) var successfulUploads = 0
    @Published private(set) var uploadAddress: String?
    @Published private(set) var startError: String?

    private var configuration: Configuration?
    private var serverTask: Task<Void, Never>?
    private var addressMonitorTask: Task<Void, Never>?
    private var failedUploads = 0

    private init() {}

    /// Starts or reconfigures the listener. The callback receives cumulative upload counts.
    func start(
        port: UInt16 = 80, credentials: (username: String, password: String)? = nil,
        onUpload: @escaping UploadCallback = { _, _ in }
    ) throws {
        let encodedCredentials = try credentials.map { credentials in
            guard !credentials.username.contains(":"),
                credentials.username.rangeOfCharacter(from: .controlCharacters) == nil,
                credentials.password.rangeOfCharacter(from: .controlCharacters) == nil
            else { throw MankaiErrorCode.authInvalidCredentials.makeError() }

            let userPass = "\(credentials.username):\(credentials.password)"
            return Data(userPass.precomposedStringWithCanonicalMapping.utf8)
        }

        if configuration?.port != port {
            addressMonitorTask?.cancel()
            uploadAddress = nil
            addressMonitorTask = Task { await monitorUploadAddress(port: port) }
        }

        startError = nil
        configuration = Configuration(
            port: port, credentials: encodedCredentials, onUpload: onUpload)
        if let serverTask {
            serverTask.cancel()
            if state != .stopping { state = .stopping }
        } else {
            startServerIfNeeded()
        }
    }

    func stop() {
        let onUpload = configuration?.onUpload
        configuration = nil
        startError = nil

        addressMonitorTask?.cancel()
        addressMonitorTask = nil
        uploadAddress = nil

        successfulUploads = 0
        failedUploads = 0

        let task = serverTask
        task?.cancel()
        let stoppedState: State = task == nil ? .stopped : .stopping
        if state != stoppedState { state = stoppedState }
        onUpload?(0, 0)
    }

    private func startServerIfNeeded() {
        guard serverTask == nil, let configuration else { return }
        serverTask = Task { await run(configuration) }
        state = .starting
    }

    private func run(_ settings: Configuration) async {
        let server = HTTPServer(port: settings.port, timeout: 300)

        do {
            try Task.checkCancellation()
            await server.appendRoute("GET /") { (request: HTTPRequest) in
                await self.handleUploadPage(request, settings: settings)
            }
            await server.appendRoute("POST /upload") { (request: HTTPRequest) in
                await self.handleUpload(request, settings: settings)
            }

            try await withThrowingTaskGroup(of: Void.self) { group in
                group.addTask {
                    try Task.checkCancellation()
                    try await server.run()
                }

                try await server.waitUntilListening()
                try Task.checkCancellation()
                startError = nil
                state = .running
                try await group.waitForAll()
            }
        } catch {
            if !Task.isCancelled {
                if state == .starting, startError == nil { startError = error.localizedDescription }
                Logger.httpServerService.error(
                    "HTTP upload server stopped unexpectedly", error: error)
            }
        }

        if !Task.isCancelled {
            state = .retrying
            try? await Task.sleep(for: .seconds(2))
        }

        serverTask = nil
        if configuration == nil { state = .stopped } else { startServerIfNeeded() }
    }
}

extension HTTPServerService {
    private func monitorUploadAddress(port: UInt16) async {
        guard !Task.isCancelled else { return }
        let portSuffix = port == 80 ? "" : ":\(port)"

        let monitor = NWPathMonitor()
        let (interfaces, continuation) = AsyncStream.makeStream(
            of: Set<String>.self, bufferingPolicy: .bufferingNewest(1))
        monitor.pathUpdateHandler = { path in
            let localInterfaces = path.availableInterfaces.filter {
                $0.type == .wifi || $0.type == .wiredEthernet
            }
            continuation.yield(Set(localInterfaces.map(\.name)))
        }
        monitor.start(queue: .global(qos: .utility))
        defer { monitor.cancel() }

        for await names in interfaces {
            guard !Task.isCancelled else { return }
            let address = Self.localUploadHost(interfaceNames: names)
                .map { "http://\($0)\(portSuffix)" }
            if address != uploadAddress { uploadAddress = address }
        }
    }

    private static func localUploadHost(interfaceNames: Set<String>) -> String? {
        var addresses: UnsafeMutablePointer<ifaddrs>?
        guard !interfaceNames.isEmpty, getifaddrs(&addresses) == 0, let addresses else {
            return nil
        }
        defer { freeifaddrs(addresses) }

        var ipv6Address: String?
        var nextAddress: UnsafeMutablePointer<ifaddrs>? = addresses
        while let currentAddress = nextAddress {
            let interface = currentAddress.pointee
            nextAddress = interface.ifa_next
            guard let address = interface.ifa_addr,
                interface.ifa_flags & UInt32(IFF_UP | IFF_RUNNING) == UInt32(IFF_UP | IFF_RUNNING),
                interfaceNames.contains(String(cString: interface.ifa_name))
            else { continue }

            let family = Int32(address.pointee.sa_family)
            guard family == AF_INET || family == AF_INET6 else { continue }
            var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard
                getnameinfo(
                    address, socklen_t(address.pointee.sa_len), &buffer, socklen_t(NI_MAXHOST), nil,
                    0, NI_NUMERICHOST) == 0
            else { continue }

            let host = String(
                decoding: buffer.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) },
                as: UTF8.self)
            if family == AF_INET { return host }
            if ipv6Address == nil, !host.hasPrefix("fe80:"), !host.contains("%") {
                ipv6Address = "[\(host)]"
            }
        }

        return ipv6Address
    }
}

extension HTTPServerService {
    private func handleUploadPage(_ request: HTTPRequest, settings: Configuration) -> HTTPResponse {
        if let rejection = requestRejection(request, settings: settings) { return rejection }

        guard let url = Bundle.main.url(forResource: "upload", withExtension: "html"),
            let template = try? String(contentsOf: url, encoding: .utf8)
        else { return HTTPResponse(statusCode: .internalServerError) }

        let extensions = AppDirBrowsablePlugin.shared.supportedExtensions.map { ".\($0)" }
            .joined(separator: ",")
        let iconName = UIApplication.shared.alternateIconName ?? "SakuraIcon"
        let iconData = UIImage(named: "\(iconName)Preview")?
            .preparingThumbnail(of: CGSize(width: 128, height: 128))?
            .pngData()
        let iconURL = iconData.map { "data:image/png;base64,\($0.base64EncodedString())" }

        let storedAccent = UserDefaults.standard.string(forKey: SettingsKey.accentColor.rawValue)
        let accent =
            storedAccent.flatMap { AppAccentColor(rawValue: $0) } ?? SettingsDefaults.accentColor

        let language = Bundle.main.preferredLocalizations.first ?? "en"
        let page = template.replacingOccurrences(of: "{{UPLOAD_LANGUAGE}}", with: language)
            .replacingOccurrences(of: "{{UPLOAD_EXTENSIONS}}", with: extensions)
            .replacingOccurrences(of: "{{UPLOAD_ICON_DATA_URL}}", with: iconURL ?? "")
            .replacingOccurrences(of: "{{UPLOAD_ACCENT_COLOR}}", with: accent.color.hex ?? "")

        let headers: HTTPHeaders = [
            .contentType: "text/html; charset=utf-8", .cacheControl: "no-store"
        ]
        return HTTPResponse(statusCode: .ok, headers: headers, body: Data(page.utf8))
    }

    /// POST one file as application/octet-stream with its name in the filename query parameter.
    private func handleUpload(_ request: HTTPRequest, settings: Configuration) async -> HTTPResponse
    {
        if let rejection = requestRejection(request, settings: settings) { return rejection }

        let headers: HTTPHeaders = [.connection: "close"]
        let status = await importUpload(request, configurationID: settings.id)
        guard configuration?.id == settings.id else {
            return HTTPResponse(statusCode: .serviceUnavailable, headers: headers)
        }

        if status == .created { successfulUploads += 1 } else { failedUploads += 1 }
        settings.onUpload(successfulUploads, failedUploads)
        return HTTPResponse(statusCode: status, headers: headers)
    }

    private func requestRejection(_ request: HTTPRequest, settings: Configuration) -> HTTPResponse?
    {
        let headers: HTTPHeaders = [.connection: "close"]
        guard configuration?.id == settings.id, !Task.isCancelled else {
            return HTTPResponse(statusCode: .serviceUnavailable, headers: headers)
        }
        if let credentials = settings.credentials,
            !Self.isAuthorized(request.headers[.authorization], credentials: credentials)
        {
            var challenge = headers
            let authenticationChallenge = "Basic realm=\"Mankai Uploads\", charset=\"UTF-8\""
            challenge[HTTPHeader("WWW-Authenticate")] = authenticationChallenge
            return HTTPResponse(statusCode: .unauthorized, headers: challenge)
        }
        return nil
    }

    private func importUpload(_ request: HTTPRequest, configurationID: UUID) async -> HTTPStatusCode
    {
        let contentType = request.headers[.contentType]?.split(separator: ";", maxSplits: 1).first?
            .trimmingCharacters(in: .whitespaces).lowercased()
        guard contentType == "application/octet-stream" else { return .unsupportedMediaType }
        guard let filename = request.query["filename"], !filename.isEmpty,
            filename.rangeOfCharacter(
                from: CharacterSet(charactersIn: "/\\").union(.controlCharacters)) == nil
        else { return .badRequest }

        let original = filename as NSString
        let plugin = AppDirBrowsablePlugin.shared
        guard plugin.supportedExtensions.contains(original.pathExtension.lowercased()) else {
            return .unsupportedMediaType
        }
        let sanitized = FileUtilities.filename(
            for: original.deletingPathExtension, fileExtension: original.pathExtension)
        let name = sanitized.hasPrefix(".") ? "_\(sanitized)" : sanitized

        let file: URL
        do {
            guard let stagedFile = try await Self.stageUpload(request.bodySequence, named: name)
            else { return .badRequest }
            file = stagedFile
        } catch is CancellationError { return .serviceUnavailable } catch {
            Logger.httpServerService.error("Failed to stage HTTP upload", error: error)
            return .internalServerError
        }
        defer { try? FileUtilities.removeIfPresent(at: file.deletingLastPathComponent()) }

        guard configuration?.id == configurationID, !Task.isCancelled else {
            return .serviceUnavailable
        }
        do {
            try await plugin.importFile(from: file, movingSource: true)
            return .created
        } catch is CancellationError { return .serviceUnavailable } catch {
            Logger.httpServerService.error("Failed to import HTTP upload", error: error)
            return .unprocessableContent
        }
    }

    @concurrent private nonisolated static func stageUpload(
        _ body: HTTPBodySequence, named name: String
    ) async throws -> URL? {
        let fileManager = FileManager.default
        let directory = fileManager.temporaryDirectory.appendingPathComponent(
            UUID().uuidString, isDirectory: true)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: false)

        var completed = false
        defer { if !completed { try? fileManager.removeItem(at: directory) } }

        let file = directory.appendingPathComponent(name, isDirectory: false)
        try Data().write(to: file)
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }

        var written = 0
        for try await chunk in body {
            try Task.checkCancellation()
            try handle.write(contentsOf: chunk)
            written += chunk.count
        }
        guard written > 0, body.count.map({ $0 == written }) ?? true else { return nil }

        completed = true
        return file
    }

    private static func isAuthorized(_ authorization: String?, credentials: Data) -> Bool {
        guard let authorization else { return false }
        let parts = authorization.split(separator: " ")
        guard parts.count == 2, parts[0].lowercased() == "basic",
            let data = Data(base64Encoded: String(parts[1])),
            let decoded = String(data: data, encoding: .utf8)
        else { return false }

        let supplied = Data(decoded.precomposedStringWithCanonicalMapping.utf8)
        guard supplied.count == credentials.count else { return false }
        return supplied.withUnsafeBytes { suppliedBytes in
            credentials.withUnsafeBytes { expectedBytes in
                guard let suppliedAddress = suppliedBytes.baseAddress,
                    let expectedAddress = expectedBytes.baseAddress
                else { return false }
                return timingsafe_bcmp(suppliedAddress, expectedAddress, suppliedBytes.count) == 0
            }
        }
    }
}
