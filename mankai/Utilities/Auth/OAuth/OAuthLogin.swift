//
//  OAuthLogin.swift
//  mankai
//
//  Created by Travis XU on 10/12/2026.
//

import CryptoKit
import Foundation
import Security

struct OAuthLogin: Sendable {
    struct Configuration: Sendable {
        let url: URL
        let callbackScheme: String
        let tokenURL: URL?
    }

    struct Result: Sendable {
        let callbackURL: URL
        let token: String
    }

    private struct PKCE: Sendable {
        let tokenURL: URL
        let verifier: String
        let clientID: String?
        let redirectURI: String?
    }

    let url: URL
    let callbackScheme: String
    private let state: String?
    private let redirectURL: URL?
    private let pkce: PKCE?

    init(configuration: Configuration) throws {
        guard var components = URLComponents(url: configuration.url, resolvingAgainstBaseURL: false)
        else { throw MankaiErrorCode.authInvalidUrl.makeError() }

        let items = components.queryItems ?? []
        let redirectURI = items.first { $0.name == "redirect_uri" }?.value
        callbackScheme = configuration.callbackScheme
        redirectURL = redirectURI.flatMap { URL(string: $0) }
            .flatMap { $0.scheme?.lowercased() == configuration.callbackScheme ? $0 : nil }

        if let tokenURL = configuration.tokenURL {
            let verifier = try Self.randomValue()
            let state = try Self.randomValue()
            let challenge = Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
            let parameters = [
                URLQueryItem(name: "response_type", value: "code"),
                URLQueryItem(name: "state", value: state),
                URLQueryItem(name: "code_challenge", value: challenge),
                URLQueryItem(name: "code_challenge_method", value: "S256")
            ]
            let names = Set(parameters.map(\.name))
            var encodedParameters = URLComponents()
            encodedParameters.queryItems = parameters
            components.percentEncodedQueryItems =
                (components.percentEncodedQueryItems ?? [])
                .filter { !names.contains($0.name.removingPercentEncoding ?? $0.name) }
                + (encodedParameters.percentEncodedQueryItems ?? [])

            self.state = state
            pkce = PKCE(
                tokenURL: tokenURL, verifier: verifier,
                clientID: items.first { $0.name == "client_id" }?.value, redirectURI: redirectURI)
        } else {
            state = items.first { $0.name == "state" }?.value
            pkce = nil
        }

        guard let url = components.url else { throw MankaiErrorCode.authInvalidUrl.makeError() }
        self.url = url
    }

    func capture(_ callbackURL: URL) async throws -> Result {
        guard callbackURL.scheme?.lowercased() == callbackScheme,
            let components = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false),
            matchesRedirect(components)
        else { throw MankaiErrorCode.authInvalidResponse.makeError() }

        var fragment = URLComponents()
        fragment.percentEncodedQuery = components.percentEncodedFragment
        let parameters = (components.queryItems ?? []) + (fragment.queryItems ?? [])
        if let state,
            parameters.filter({ $0.name == "state" }) != [URLQueryItem(name: "state", value: state)]
        {
            throw MankaiErrorCode.authInvalidResponse.makeError()
        }
        guard !parameters.contains(where: { $0.name == "error" }) else {
            throw MankaiErrorCode.authInvalidCredentials.makeError()
        }

        let token: String
        if let pkce {
            let codes = parameters.filter { $0.name == "code" }
            guard codes.count == 1, let code = codes.first?.value, !code.isEmpty else {
                throw MankaiErrorCode.authInvalidResponse.makeError()
            }
            token = try await Self.exchange(code: code, pkce: pkce)
        } else {
            let tokens = parameters.filter { Self.tokenKeys.contains($0.name) }
            guard tokens.count == 1, let value = tokens.first?.value, Self.isValidToken(value)
            else { throw MankaiErrorCode.authNoAccessTokenInResponse.makeError() }
            token = value
        }

        try Task.checkCancellation()
        return Result(callbackURL: callbackURL, token: token)
    }

    private func matchesRedirect(_ callback: URLComponents) -> Bool {
        guard let redirectURL else { return true }
        guard let expected = URLComponents(url: redirectURL, resolvingAgainstBaseURL: false) else {
            return false
        }

        return callback.host?.lowercased() == expected.host?.lowercased()
            && callback.port == expected.port
            && callback.percentEncodedPath == expected.percentEncodedPath
            && callback.user == expected.user && callback.password == expected.password
            && (expected.queryItems ?? []).allSatisfy { callback.queryItems?.contains($0) == true }
    }

    private static let tokenKeys = ["access_token", "accessToken", "token"]

    static func isValidToken(_ token: String) -> Bool {
        !token.isEmpty
            && token.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters))
                == nil
    }

    private static func exchange(code: String, pkce: PKCE) async throws -> String {
        let parameters = [
            URLQueryItem(name: "grant_type", value: "authorization_code"),
            URLQueryItem(name: "code", value: code),
            URLQueryItem(name: "code_verifier", value: pkce.verifier),
            URLQueryItem(name: "client_id", value: pkce.clientID),
            URLQueryItem(name: "redirect_uri", value: pkce.redirectURI)
        ]
        let formAllowed = CharacterSet(
            charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789*-._")
        let body =
            parameters.compactMap { parameter -> String? in
                guard
                    let value = parameter.value?
                        .addingPercentEncoding(withAllowedCharacters: formAllowed)
                else { return nil }
                return "\(parameter.name)=\(value.replacingOccurrences(of: "%20", with: "+"))"
            }
            .joined(separator: "&")

        var request = URLRequest(url: pkce.tokenURL)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = Data(body.utf8)

        let session = URLSession(
            configuration: .ephemeral, delegate: TokenExchangeDelegate(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else {
            throw MankaiErrorCode.authInvalidResponse.makeError()
        }
        guard (200...299).contains(response.statusCode) else {
            throw MankaiErrorCode.authRequestFailed.makeError(
                additionalUserInfo: MankaiErrorUserInfoKey.httpResponseInfo(response))
        }
        guard let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw MankaiErrorCode.authInvalidJsonResponse.makeError()
        }
        guard let token = tokenKeys.lazy.compactMap({ payload[$0] as? String }).first,
            isValidToken(token)
        else { throw MankaiErrorCode.authNoAccessTokenInResponse.makeError() }

        return token
    }

    private static func randomValue() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        guard status == errSecSuccess else { throw MankaiErrorCode.authInvalidResponse.makeError() }
        return base64URL(Data(bytes))
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}

private final class TokenExchangeDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) { completionHandler(nil) }
}
