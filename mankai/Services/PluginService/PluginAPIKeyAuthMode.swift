//
//  PluginAPIKeyAuthMode.swift
//  mankai
//
//  Created by Travis XU on 2/12/2026.
//

import Foundation

enum PluginAPIKeyAuthMode: String, Sendable {
    case password
    case apiKey = "api_key"

    /// Selects the mode for a setup link that omits it.
    init(apiKey: String) {
        self = apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .password : .apiKey
    }
}
