//
//  StatusDot.swift
//  mankai
//
//  Created by Travis XU on 3/12/2026.
//

import SwiftUI

struct StatusDot: View {
    let color: Color
    let label: LocalizedStringKey

    init(color: Color, label: LocalizedStringKey) {
        self.color = color
        self.label = label
    }

    init(isActive: Bool, activeLabel: LocalizedStringKey, inactiveLabel: LocalizedStringKey) {
        self.init(color: isActive ? .green : .red, label: isActive ? activeLabel : inactiveLabel)
    }

    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(color).frame(width: 8, height: 8)

            Text(label).foregroundStyle(.secondary)
        }
    }
}
