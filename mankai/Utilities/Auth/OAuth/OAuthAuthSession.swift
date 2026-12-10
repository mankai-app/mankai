//
//  OAuthAuthSession.swift
//  mankai
//
//  Created by Travis XU on 10/12/2026.
//

import Foundation

@MainActor final class OAuthAuthSession: AuthSession {
    let token: String
    var transport: URLSession { .shared }

    init?(token: String) {
        guard OAuthLogin.isValidToken(token) else { return nil }
        self.token = token
    }

    func prepare(_ request: inout URLRequest) {
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    }

    func handleResponse(
        _ response: HTTPURLResponse, requestState: Void, serverURL: String, canRetry: Bool,
        onChange: @escaping @MainActor (AuthSessionChange) -> Void
    ) async throws -> Bool {
        guard response.statusCode == 401 else { return false }
        onChange(.expired)
        throw MankaiErrorCode.authSignInRequired.makeError(
            additionalUserInfo: MankaiErrorUserInfoKey.httpResponseInfo(response))
    }

    func cancel() {}
}
