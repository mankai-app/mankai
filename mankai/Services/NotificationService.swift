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

struct AppNotification: Identifiable, Equatable {
    let id = UUID()
    let type: NotificationType
    let message: String
    let duration: TimeInterval
    let sourceSignInID: String?

    init(
        type: NotificationType, message: String, duration: TimeInterval = 5.0,
        sourceSignInID: String? = nil
    ) {
        self.type = type
        self.message = message
        self.duration = duration
        self.sourceSignInID = sourceSignInID
    }
}

@MainActor final class NotificationService: ObservableObject {
    /// The shared singleton instance of NotificationService.
    static let shared = NotificationService()

    /// The list of active notifications.
    @Published var notifications: [AppNotification] = []
    private var dismissTasks: [UUID: Task<Void, Never>] = [:]
    private var dismissedSourceSignInIDs: Set<String> = []

    private init() {}

    /// Shows a notification with a custom type and message.
    /// - Parameters:
    ///   - type: The type of notification (error, warning, success, info).
    ///   - message: The message to display.
    ///   - duration: The duration in seconds before the notification auto-dismisses.
    ///   - sourceSignInID: The source to sign in to when the notification is tapped.
    func show(
        type: NotificationType, message: String, duration: TimeInterval = 5.0,
        sourceSignInID: String? = nil
    ) {
        if let sourceSignInID {
            guard !dismissedSourceSignInIDs.contains(sourceSignInID),
                !notifications.contains(where: { $0.sourceSignInID == sourceSignInID })
            else { return }
        }

        let notification = AppNotification(
            type: type, message: message, duration: duration, sourceSignInID: sourceSignInID)

        notifications.append(notification)

        // Auto dismiss after duration
        let task = Task {
            do { try await Task.sleep(for: .seconds(duration)) } catch { return }
            dismiss(notification.id)
        }
        dismissTasks[notification.id] = task
    }

    func showSourceSignIn(id: String, name: String) {
        show(
            type: .warning,
            message: String(format: String(localized: "sourceSignInRequiredFormat"), name),
            sourceSignInID: id)
    }

    func sourceDidSignIn(_ id: String) {
        if let notification = notifications.first(where: { $0.sourceSignInID == id }) {
            dismiss(notification.id)
        }
        dismissedSourceSignInIDs.remove(id)
    }

    /// Shows an error notification.
    /// - Parameters:
    ///   - message: The error message.
    ///   - duration: The duration in seconds.
    func showError(_ message: String, duration: TimeInterval = 5.0) {
        show(type: .error, message: message, duration: duration)
    }

    /// Shows a warning notification.
    /// - Parameters:
    ///   - message: The warning message.
    ///   - duration: The duration in seconds.
    func showWarning(_ message: String, duration: TimeInterval = 5.0) {
        show(type: .warning, message: message, duration: duration)
    }

    /// Shows a success notification.
    /// - Parameters:
    ///   - message: The success message.
    ///   - duration: The duration in seconds.
    func showSuccess(_ message: String, duration: TimeInterval = 5.0) {
        show(type: .success, message: message, duration: duration)
    }

    /// Shows an informational notification.
    /// - Parameters:
    ///   - message: The info message.
    ///   - duration: The duration in seconds.
    func showInfo(_ message: String, duration: TimeInterval = 5.0) {
        show(type: .info, message: message, duration: duration)
    }

    /// Dismisses a notification by its ID.
    /// - Parameter id: The UUID of the notification to dismiss.
    func dismiss(_ id: UUID) {
        if let sourceID = notifications.first(where: { $0.id == id })?.sourceSignInID {
            dismissedSourceSignInIDs.insert(sourceID)
        }

        notifications.removeAll { $0.id == id }
        dismissTasks[id]?.cancel()
        dismissTasks.removeValue(forKey: id)
    }

    /// Dismisses all active notifications.
    func dismissAll() {
        dismissedSourceSignInIDs.formUnion(notifications.compactMap(\.sourceSignInID))
        notifications.removeAll()
        dismissTasks.values.forEach { $0.cancel() }
        dismissTasks.removeAll()
    }
}
