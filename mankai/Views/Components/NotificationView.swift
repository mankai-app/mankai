//
//  NotificationView.swift
//  mankai
//
//  Created by Travis XU on 21/12/2025.
//

import SwiftUI

struct NotificationView: View {
    let notification: AppNotification
    let dismiss: @MainActor (NotificationService.DismissalReason) -> Void

    @Environment(\.self) private var environment
    @State private var dragOffset: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: iconName).foregroundStyle(iconColor)
                    .font(.system(size: 18, weight: .semibold))

                Text(notification.message).font(.system(size: 14)).lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if notification.actions.count == 1, let action = notification.actions.first {
                    Button(action.label, role: action.role) {
                        action.action(environment) { dismiss(.automatic) }
                    }
                } else {
                    Button {
                        dismiss(.manual)
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                            .font(.system(size: 18)).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }

            if notification.actions.count > 1 {
                HStack(spacing: 12) {
                    ForEach(notification.actions) { action in
                        Button(role: action.role) {
                            action.action(environment) { dismiss(.automatic) }
                        } label: {
                            Text(action.label).frame(maxWidth: .infinity)
                        }
                        .adaptiveGlassButtonStyle(prominent: isProminent(role: action.role))
                        .buttonBorderShape(.roundedRectangle)
                    }
                }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .adaptiveGlassBackground(in: RoundedRectangle(cornerRadius: 12)).padding(.horizontal, 16)
        .offset(y: dragOffset).opacity(1 - Double(abs(dragOffset) / 200)).contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 10)
                .onChanged { gesture in
                    if gesture.translation.height > 0 { dragOffset = gesture.translation.height }
                }
                .onEnded { gesture in
                    if gesture.translation.height > 50 {
                        dismiss(.manual)
                    } else {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                            dragOffset = 0
                        }
                    }
                })
    }

    private func isProminent(role: ButtonRole?) -> Bool {
        if #available(iOS 26.0, *) {
            return role != .cancel && role != .close
        } else {
            return role != .cancel
        }
    }

    private var iconName: String {
        switch notification.type { case .error: return "exclamationmark.circle.fill" case .warning:
            return "exclamationmark.triangle.fill"
            case .success: return "checkmark.circle.fill"
            case .info: return "info.circle.fill"
        }
    }

    private var iconColor: Color {
        switch notification.type { case .error: return .red case .warning: return .orange
            case .success: return .green
            case .info: return .blue
        }
    }
}

struct NotificationContainerView: View {
    @ObservedObject var notificationService = NotificationService.shared
    @Environment(\.horizontalSizeClass) var horizontalSizeClass

    var body: some View {
        VStack(spacing: 8) {
            ForEach(notificationService.notifications) { notification in
                NotificationView(notification: notification) { reason in
                    withAnimation(.easeOut(duration: 0.3)) {
                        notificationService.dismiss(notification.id, reason: reason)
                    }
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, alignment: .bottom).padding(.bottom)
        .animation(
            .spring(response: 0.3, dampingFraction: 0.8),
            value: notificationService.notifications.map(\.id))
    }
}
