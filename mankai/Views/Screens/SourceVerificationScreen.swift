//
//  SourceVerificationScreen.swift
//  mankai
//
//  Created by Travis XU on 13/12/2026.
//

import SwiftUI

struct SourceVerificationScreen: View {
    @Environment(\.presentWebLogin) private var presentWebLogin
    @ObservedObject private var service = CloudflareChallengeService.shared
    @State private var showingClearAllConfirmation = false

    var body: some View {
        TimelineView(.everyMinute) { _ in
            let challenges = service.challenges
            let sessions = service.activeVerificationSessions

            List {
                Section("verificationRequests") {
                    if challenges.isEmpty {
                        Text("noVerificationRequests").foregroundStyle(.secondary)
                    }

                    ForEach(challenges) { challenge in
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(verbatim: challenge.id.address)
                                Text(statusLabel(for: challenge.status)).font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("verify") {
                                if let request = service.verificationRequest(for: challenge.id) {
                                    presentWebLogin(request)
                                }
                            }
                            .adaptiveGlassButtonStyle()
                        }
                    }
                }

                Section("activeVerificationSessions") {
                    if sessions.isEmpty {
                        Text("noActiveVerificationSessions").foregroundStyle(.secondary)
                    }

                    ForEach(sessions) { session in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: session.scope)
                            LabeledContent("expires") {
                                if let expiresAt = session.expiresAt {
                                    Text(
                                        expiresAt,
                                        format: .dateTime.year().month().day().hour().minute())
                                } else {
                                    Text("noExpiryDate")
                                }
                            }
                            .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .onDelete { offsets in
                        do {
                            for index in offsets {
                                try service.clearVerificationSession(sessions[index].id)
                            }
                        } catch {
                            Logger.cloudflareChallengeService.error(
                                "Failed to clear verification data", error: error)
                            NotificationService.shared.showError(
                                String(localized: "failedToClearVerificationData"))
                        }
                    }
                }
            }
        }
        .navigationTitle("sourceVerification").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("clearAllVerificationSessions", systemImage: "trash", role: .destructive) {
                    showingClearAllConfirmation = true
                }
                .disabled(!service.hasSavedVerificationSessions)
                .confirmationDialog(
                    "clearAllVerificationSessions", isPresented: $showingClearAllConfirmation,
                    titleVisibility: .visible
                ) {
                    Button("clear", role: .destructive) {
                        do { try service.clearAllVerificationSessions() } catch {
                            Logger.cloudflareChallengeService.error(
                                "Failed to clear verification data", error: error)
                            NotificationService.shared.showError(
                                String(localized: "failedToClearVerificationData"))
                        }
                    }
                    Button("cancel", role: .cancel) {}
                }
            }
        }
    }

    private func statusLabel(for status: CloudflareChallengeService.ChallengeStatus)
        -> LocalizedStringKey
    {
        switch status { case .pending: "pending" case .dismissed: "dismissed" case .failed: "failed"
        }
    }
}
