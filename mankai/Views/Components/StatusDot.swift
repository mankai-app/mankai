//
//  StatusDot.swift
//  mankai
//
//  Created by Travis XU on 3/12/2026.
//

import SwiftUI

struct StatusDot: View {
    let isActive: Bool
    let activeLabel: LocalizedStringKey
    let inactiveLabel: LocalizedStringKey

    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(isActive ? Color.green : Color.red).frame(width: 8, height: 8)

            Text(isActive ? activeLabel : inactiveLabel).foregroundStyle(.secondary)
        }
    }
}
