//
//  PluginStatusRow.swift
//  mankai
//
//  Created by Travis XU on 10/12/2026.
//

import SwiftUI

struct PluginStatusRow: View {
    let plugin: Plugin

    @State private var isOnline: Bool?

    var body: some View {
        LabeledContent("status") {
            if !plugin.supports(.onlineCheck) {
                Text("unknown").foregroundStyle(.secondary)
            } else if let isOnline {
                StatusDot(isActive: isOnline, activeLabel: "online", inactiveLabel: "offline")
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .task(id: ObjectIdentifier(plugin)) {
            guard plugin.supports(.onlineCheck) else { return }

            isOnline = nil
            let result = (try? await plugin.isOnline()) ?? false
            guard !Task.isCancelled else { return }
            isOnline = result
        }
    }
}
