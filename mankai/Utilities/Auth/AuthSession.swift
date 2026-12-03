//
//  AuthSession.swift
//  mankai
//
//  Created by Travis XU on 3/12/2026.
//

import Foundation

enum AuthSessionChange {
    case updated
    case expired
}

@MainActor protocol AuthSession: AnyObject {
    associatedtype RequestState

    var transport: URLSession { get }

    func prepare(_ request: inout URLRequest) -> RequestState

    func handleResponse(
        _ response: HTTPURLResponse, requestState: RequestState, serverURL: String, canRetry: Bool,
        onChange: @escaping @MainActor (AuthSessionChange) -> Void
    ) async throws -> Bool

    func cancel()
}
