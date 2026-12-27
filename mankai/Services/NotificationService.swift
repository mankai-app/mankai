//
//  NotificationService.swift
//  mankai
//
//  Created by Travis XU on 21/12/2025.
//

import Foundation
import SwiftUI

enum NotificationType {
    case error
    case warning
    case success
    case info
}

struct AppNotification: Identifiable {
    typealias DismissAction = @MainActor () -> Void
    typealias ActionHandler = @MainActor (EnvironmentValues, @escaping DismissAction) -> Void

    struct Action: Identifiable {
        let id = UUID()
        let label: String
        let role: ButtonRole?
        let action: ActionHandler

        init(label: String, role: ButtonRole? = nil, action: @escaping ActionHandler) {
            self.label = label
            self.role = role
            self.action = action
        }
    }

    let id = UUID()
    let type: NotificationType
    let message: String
    let actions: [Action]
    let onManualDismiss: DismissAction?
    let onAutomaticDismiss: DismissAction?
}

@MainActor final class NotificationService: ObservableObject {
    enum DismissalReason {
        case manual
        case automatic
    }

    /// The shared singleton instance of NotificationService.
    static let shared = NotificationService()

    /// The list of active notifications.
    @Published private(set) var notifications: [AppNotification] = []
    private var dismissTasks: [UUID: Task<Void, Never>] = [:]

    private init() {}

    /// Pass `nil` for `duration` to keep the notification visible until dismissed.
    /// Each action receives the view's environment and a closure for programmatic dismissal.
    /// Closing or swiping the notification calls `onManualDismiss`.
    /// Expiration and programmatic removal call `onAutomaticDismiss`.
    @discardableResult func show(
        type: NotificationType, message: String, duration: TimeInterval? = 5.0,
        actions: [AppNotification.Action] = [],
        onManualDismiss: AppNotification.DismissAction? = nil,
        onAutomaticDismiss: AppNotification.DismissAction? = nil
    ) -> UUID {
        let notification = AppNotification(
            type: type, message: message, actions: actions, onManualDismiss: onManualDismiss,
            onAutomaticDismiss: onAutomaticDismiss)
        let id = notification.id
        notifications.append(notification)

        if let duration {
            dismissTasks[id] = Task {
                do { try await Task.sleep(for: .seconds(duration)) } catch { return }
                dismissTasks.removeValue(forKey: id)
                dismiss(id)
            }
        }
        return id
    }

    @discardableResult func showError(
        _ message: String, duration: TimeInterval? = 5.0, actions: [AppNotification.Action] = [],
        onManualDismiss: AppNotification.DismissAction? = nil,
        onAutomaticDismiss: AppNotification.DismissAction? = nil
    ) -> UUID {
        show(
            type: .error, message: message, duration: duration, actions: actions,
            onManualDismiss: onManualDismiss, onAutomaticDismiss: onAutomaticDismiss)
    }

    @discardableResult func showWarning(
        _ message: String, duration: TimeInterval? = 5.0, actions: [AppNotification.Action] = [],
        onManualDismiss: AppNotification.DismissAction? = nil,
        onAutomaticDismiss: AppNotification.DismissAction? = nil
    ) -> UUID {
        show(
            type: .warning, message: message, duration: duration, actions: actions,
            onManualDismiss: onManualDismiss, onAutomaticDismiss: onAutomaticDismiss)
    }

    @discardableResult func showSuccess(
        _ message: String, duration: TimeInterval? = 5.0, actions: [AppNotification.Action] = [],
        onManualDismiss: AppNotification.DismissAction? = nil,
        onAutomaticDismiss: AppNotification.DismissAction? = nil
    ) -> UUID {
        show(
            type: .success, message: message, duration: duration, actions: actions,
            onManualDismiss: onManualDismiss, onAutomaticDismiss: onAutomaticDismiss)
    }

    @discardableResult func showInfo(
        _ message: String, duration: TimeInterval? = 5.0, actions: [AppNotification.Action] = [],
        onManualDismiss: AppNotification.DismissAction? = nil,
        onAutomaticDismiss: AppNotification.DismissAction? = nil
    ) -> UUID {
        show(
            type: .info, message: message, duration: duration, actions: actions,
            onManualDismiss: onManualDismiss, onAutomaticDismiss: onAutomaticDismiss)
    }

    func dismiss(_ id: UUID, reason: DismissalReason = .automatic) {
        guard let index = notifications.firstIndex(where: { $0.id == id }) else { return }
        let notification = notifications.remove(at: index)
        dismissTasks.removeValue(forKey: id)?.cancel()
        switch reason { case .manual: notification.onManualDismiss?() case .automatic:
            notification.onAutomaticDismiss?()
        }
    }
}
