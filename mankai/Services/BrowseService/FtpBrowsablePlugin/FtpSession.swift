//
//  FtpSession.swift
//  mankai
//
//  Created by Travis XU on 26/11/2026.
//

import Foundation
import SwiftFTP
import os

enum FtpTransferProtocol: String, CaseIterable, Codable, Sendable {
    case ftp
    case sftp
    case ftpsExplicit = "ftps-explicit"
    case ftps

    var defaultPort: Int {
        switch self { case .ftp, .ftpsExplicit: 21 case .sftp: 22 case .ftps: 990
        }
    }

    var scheme: String { self == .ftpsExplicit ? "ftp" : rawValue }

    var usesTLS: Bool { self == .ftpsExplicit || self == .ftps }

    var tag: String { usesTLS ? "FTPS" : rawValue.uppercased() }
}

struct FtpConnectionConfiguration: Sendable {
    let transferProtocol: FtpTransferProtocol
    let host: String
    let port: Int
    let username: String
    let password: String

    init(
        transferProtocol: FtpTransferProtocol, host: String, port: Int, username: String,
        password: String
    ) throws {
        let username = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let invalidCharacters = CharacterSet(charactersIn: "\0\r\n")
        guard let host = URL.normalizedHost(host), URL.isValidPort(port),
            transferProtocol != .sftp || !username.isEmpty,
            username.rangeOfCharacter(from: invalidCharacters) == nil,
            password.rangeOfCharacter(from: invalidCharacters) == nil
        else { throw MankaiErrorCode.browseFtpInvalidConnectionConfiguration.makeError() }

        self.transferProtocol = transferProtocol
        self.host = host
        self.port = port
        self.username = username
        self.password = password
    }

    var baseURL: URL {
        get throws {
            var components = URLComponents()
            components.scheme = transferProtocol.scheme
            components.host = host.contains(":") ? "[\(host)]" : host
            components.port = port
            // Keep SFTP paths relative to the login directory, like FTP paths.
            components.path = transferProtocol == .sftp ? "/~/" : "/"
            guard let url = components.url, url.host?.isEmpty == false else {
                throw MankaiErrorCode.browseFtpInvalidConnectionConfiguration.makeError()
            }
            return url
        }
    }
}

/// Runs SwiftFTP's synchronous operations on a dedicated queue.
final class FtpSession: BrowsableSession {
    static let backendName = "ftp"
    static let logger = Logger.ftpBrowsablePlugin

    let configuration: FtpConnectionConfiguration

    private let queue = DispatchQueue(label: "app.mankai.browse.ftp", qos: .userInitiated)

    // SwiftFTP reports libcurl failures as integer codes.
    private enum CurlCode: Int {
        case accessDenied = 9
        case couldNotRetrieve = 19
        case fileNotFound = 78
        case ssh = 79
    }

    init(configuration: FtpConnectionConfiguration) { self.configuration = configuration }

    // SwiftFTP closes each connection when its transfer returns.
    func disconnect() async {}

    func list(path: String) async throws -> [BrowsableSessionEntry] {
        try Self.validate(path, allowsRoot: true)
        return try await withClient { client, cancelled in
            let details: [FTPEntry]?
            do { details = try client.listDetails(path) } catch FTPClientError.transferFailed(
                let code, _) where code == CurlCode.couldNotRetrieve.rawValue
            {
                // Some FTP servers reject MLSD.
                details = nil
            } catch FTPClientError.invalidServerReply { details = nil }

            try Self.checkCancellation(cancelled)

            let candidates: [(name: String, facts: [String: String])]
            if let details {
                candidates = details.map { ($0.name, $0.facts) }
            } else {
                candidates = try client.list(path).map { ($0, [:]) }
            }

            let isSFTP = self.configuration.transferProtocol == .sftp
            return try candidates.compactMap { name, facts in
                guard Self.isValidComponent(name) else { return nil }
                let type = facts["type"]?.lowercased()
                switch type { case "dir":
                    return BrowsableSessionEntry(
                        name: name, isDirectory: true, isRegularFile: false,
                        modificationDate: Self.modificationDate(from: facts))
                    case "file":
                        return BrowsableSessionEntry(
                            name: name, isDirectory: false, isRegularFile: true,
                            fileSize: Self.fileSize(from: facts),
                            modificationDate: Self.modificationDate(from: facts))
                    case nil where details == nil || isSFTP, "slink" where isSFTP: break
                    default: return nil
                }

                try Self.checkCancellation(cancelled)
                let entryPath = PathUtilities.appending(name, to: path)
                do {
                    _ = try client.list(entryPath)
                    return BrowsableSessionEntry(
                        name: name, isDirectory: true, isRegularFile: false,
                        modificationDate: Self.modificationDate(from: facts))
                } catch let error as FTPClientError where Self.isEntryProbeFailure(error) {}

                // SFTP itemInfo reports a link's metadata without resolving its target.
                guard type != "slink" else { return nil }
                try Self.checkCancellation(cancelled)
                do {
                    let item = try client.itemInfo(entryPath)
                    let itemType = item.facts["type"]?.lowercased()
                    guard itemType == nil || itemType == "file" else { return nil }
                    return BrowsableSessionEntry(
                        name: name, isDirectory: false, isRegularFile: true,
                        fileSize: Self.fileSize(from: item.facts) ?? Self.fileSize(from: facts),
                        modificationDate: Self.modificationDate(from: item.facts)
                            ?? Self.modificationDate(from: facts))
                } catch let error as FTPClientError where Self.isEntryProbeFailure(error) {
                    return nil
                }
            }
        }
    }

    func fileIfExists(path: String) async throws -> Data? {
        try Self.validate(path)
        return try await withClient { client, cancelled in
            // A direct read also finds dotfiles omitted from FTP directory listings.
            do { return try client.download(path) } catch FTPClientError.transferFailed(let code, _)
                where code == CurlCode.fileNotFound.rawValue
            { return nil } catch let error as FTPClientError where Self.isEntryProbeFailure(error) {
                try Self.checkCancellation(cancelled)
                if (try? client.list(path)) != nil { return nil }
                throw error
            }
        }
    }

    func download(path: String) async throws -> Data {
        try Self.validate(path)
        return try await withClient { client, _ in try client.download(path) }
    }

    func upload(data: Data, path: String) async throws {
        try Self.validate(path)
        try await withClient { client, _ in try client.upload(data, to: path) }
    }

    private func withClient<Value: Sendable>(
        _ operation: @escaping @Sendable (FTPClient, OSAllocatedUnfairLock<Bool>) throws -> Value
    ) async throws -> Value {
        try Task.checkCancellation()
        let cancelled = OSAllocatedUnfairLock(initialState: false)
        let result: Result<Value, Error> = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                queue.async {
                    continuation.resume(
                        returning: Result {
                            try Self.checkCancellation(cancelled)
                            let configuration = self.configuration
                            let anonymous = configuration.username.isEmpty
                            let client = try FTPClient(
                                baseURL: configuration.baseURL,
                                username: anonymous ? nil : configuration.username,
                                password: anonymous && configuration.password.isEmpty
                                    ? nil : configuration.password,
                                explicitTLS: configuration.transferProtocol == .ftpsExplicit,
                                allowUnverifiedSSHHost: configuration.transferProtocol == .sftp)
                            return try operation(client, cancelled)
                        })
                }
            }
        } onCancel: {
            cancelled.withLock { $0 = true }
        }
        try Task.checkCancellation()
        return try result.get()
    }

    private static func checkCancellation(_ cancelled: OSAllocatedUnfairLock<Bool>) throws {
        if cancelled.withLock({ $0 }) { throw CancellationError() }
    }

    private static func isEntryProbeFailure(_ error: FTPClientError) -> Bool {
        guard case .transferFailed(let code, _) = error else { return false }
        return CurlCode(rawValue: code) != nil
    }

    private static func validate(_ path: String, allowsRoot: Bool = false) throws {
        if allowsRoot && path.isEmpty { return }
        guard !path.isEmpty,
            path.split(separator: "/", omittingEmptySubsequences: false)
                .allSatisfy({ isValidComponent(String($0)) })
        else { throw MankaiErrorCode.browseFtpInvalidPlugin.makeError() }
    }

    private static func isValidComponent(_ name: String) -> Bool {
        PathUtilities.isValidComponent(name) && name.rangeOfCharacter(from: .newlines) == nil
    }

    private static func fileSize(from facts: [String: String]) -> Int64? {
        facts["size"].flatMap { Int64($0) }
    }

    private static func modificationDate(from facts: [String: String]) -> Date? {
        if let modify = facts["modify"] {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            for format in ["yyyyMMddHHmmss.SSS", "yyyyMMddHHmmss"] {
                formatter.dateFormat = format
                if let date = formatter.date(from: modify) { return date }
            }
        }

        if let mtime = facts["sftp.mtime"] {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "MMM d yyyy"
            if let date = formatter.date(from: mtime) { return date }
            let year = Calendar.current.component(.year, from: Date())
            formatter.dateFormat = "MMM d HH:mm yyyy"
            if let date = formatter.date(from: "\(mtime) \(year)") { return date }
        }

        return nil
    }
}
