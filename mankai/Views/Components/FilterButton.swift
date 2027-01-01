//
//  FilterButton.swift
//  mankai
//
//  Created by Travis XU on 4/10/2026.
//

import SwiftUI

struct FilterButton<MenuContent: View>: View {
    private enum Mode {
        case menu(MenuContent)
        case action(() -> Void)
    }

    let hasActiveFilters: Bool
    private let mode: Mode

    init(hasActiveFilters: Bool, menu: MenuContent) {
        self.hasActiveFilters = hasActiveFilters
        mode = .menu(menu)
    }

    init(hasActiveFilters: Bool, action: @escaping () -> Void) where MenuContent == EmptyView {
        self.hasActiveFilters = hasActiveFilters
        mode = .action(action)
    }

    var body: some View {
        switch mode { case .menu(let menu):
            if #available(iOS 26.0, *) {
                Toggle(isOn: .constant(hasActiveFilters)) {
                    Image(systemName: "line.3.horizontal.decrease")
                        .foregroundStyle(hasActiveFilters ? .white : .primary)
                }
                .overlay {
                    Menu {
                        menu
                    } label: {
                        Color.clear.contentShape(Rectangle())
                    }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                }
            } else {
                Menu {
                    menu
                } label: {
                    Image(
                        systemName: hasActiveFilters
                            ? "line.3.horizontal.decrease.circle.fill"
                            : "line.3.horizontal.decrease.circle")
                }
                .menuIndicator(.hidden)
            }
            case .action(let action):
                if #available(iOS 26.0, *) {
                    Toggle(isOn: Binding(get: { hasActiveFilters }, set: { _ in action() })) {
                        Image(systemName: "line.3.horizontal.decrease")
                            .foregroundStyle(hasActiveFilters ? .white : .primary)
                    }
                } else {
                    Button(action: action) {
                        Image(
                            systemName: hasActiveFilters
                                ? "line.3.horizontal.decrease.circle.fill"
                                : "line.3.horizontal.decrease.circle")
                    }
                }
        }
    }
}
