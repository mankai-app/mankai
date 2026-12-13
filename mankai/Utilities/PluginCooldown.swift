//
//  PluginCooldown.swift
//  mankai
//
//  Created by Travis XU on 6/8/2026.
//

import Foundation

private actor CooldownScheduler {
    private struct Waiter {
        let id: UUID
        let continuation: CheckedContinuation<Void, Error>
    }

    private let clock = ContinuousClock()
    private var nextExecutionTime: ContinuousClock.Instant?
    private var waiters: [Waiter] = []
    private var pendingWaiterId: UUID?
    private var wakeTask: Task<Void, Never>?

    func wait(milliseconds: Int) async throws -> Bool {
        try Task.checkCancellation()
        guard milliseconds > 0 else { return false }

        let now = clock.now
        if pendingWaiterId == nil, waiters.isEmpty, nextExecutionTime.map({ $0 <= now }) ?? true {
            nextExecutionTime = now.advanced(by: .milliseconds(milliseconds))
            return false
        }

        let id = UUID()

        do {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    waiters.append(Waiter(id: id, continuation: continuation))
                    scheduleNextWaiter()
                }
            } onCancel: {
                Task { await self.cancelWaiter(id: id) }
            }

            try Task.checkCancellation()
            confirmWaiter(id: id, milliseconds: milliseconds)
            return true
        } catch {
            cancelWaiter(id: id)
            throw error
        }
    }

    private func scheduleNextWaiter(clearingWakeTask: Bool = false) {
        if clearingWakeTask { wakeTask = nil }

        guard pendingWaiterId == nil, !waiters.isEmpty else { return }

        let now = clock.now
        if let nextExecutionTime, nextExecutionTime > now {
            guard wakeTask == nil else { return }

            let clock = clock
            wakeTask = Task { [weak self] in
                do { try await clock.sleep(until: nextExecutionTime) } catch { return }
                await self?.scheduleNextWaiter(clearingWakeTask: true)
            }
            return
        }

        let waiter = waiters.removeFirst()
        pendingWaiterId = waiter.id
        waiter.continuation.resume()
    }

    private func confirmWaiter(id: UUID, milliseconds: Int) {
        guard pendingWaiterId == id else { return }

        pendingWaiterId = nil
        nextExecutionTime = clock.now.advanced(by: .milliseconds(milliseconds))
        scheduleNextWaiter()
    }

    private func cancelWaiter(id: UUID) {
        if let index = waiters.firstIndex(where: { $0.id == id }) {
            waiters.remove(at: index).continuation.resume(throwing: CancellationError())
            return
        }

        guard pendingWaiterId == id else { return }
        pendingWaiterId = nil
        scheduleNextWaiter()
    }
}

private actor AsyncSemaphore {
    private struct Waiter {
        let id: UUID
        let continuation: CheckedContinuation<Void, Error>
    }

    private var availablePermits: Int
    private var waiters: [Waiter] = []

    init(permits: Int) { availablePermits = permits }

    func withPermit(_ load: @MainActor @Sendable () async throws -> Data) async throws -> Data {
        try await acquire()
        defer { release() }
        return try await load()
    }

    private func acquire() async throws {
        try Task.checkCancellation()
        let id = UUID()

        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if availablePermits > 0 {
                    availablePermits -= 1
                    continuation.resume()
                } else {
                    waiters.append(Waiter(id: id, continuation: continuation))
                }
            }
        } onCancel: {
            Task { await self.cancelWaiter(id: id) }
        }
    }

    private func release() {
        if waiters.isEmpty {
            availablePermits += 1
        } else {
            waiters.removeFirst().continuation.resume()
        }
    }

    private func cancelWaiter(id: UUID) {
        guard let index = waiters.firstIndex(where: { $0.id == id }) else { return }
        waiters.remove(at: index).continuation.resume(throwing: CancellationError())
    }
}

@MainActor final class PluginCooldown {
    private let configuration: Cooldown
    private let pluginID: String
    private let pluginScheduler = CooldownScheduler()
    private let imageScheduler = CooldownScheduler()
    private let imageSemaphore: AsyncSemaphore?

    init(_ configuration: Cooldown, pluginID: String) {
        self.configuration = configuration
        self.pluginID = pluginID
        if let concurrency = configuration.getImageConcurrency, concurrency > 0 {
            imageSemaphore = AsyncSemaphore(permits: concurrency)
        } else {
            imageSemaphore = nil
        }
    }

    func wait(before operation: String) async throws {
        try await wait(
            milliseconds: configuration.default, using: pluginScheduler, before: operation)
    }

    func loadImage(_ load: @escaping @MainActor @Sendable () async throws -> Data) async throws
        -> Data
    {
        let request: @MainActor @Sendable () async throws -> Data = { [self] in
            try await wait(
                milliseconds: configuration.getImage, using: imageScheduler, before: "getImage")
            return try await load()
        }
        if let imageSemaphore { return try await imageSemaphore.withPermit(request) }
        return try await request()
    }

    private func wait(
        milliseconds: Int?, using scheduler: CooldownScheduler, before operation: String
    ) async throws {
        guard let milliseconds, milliseconds > 0 else { return }

        Logger.cooldownWrapper.debug(
            "Checking cooldown (\(milliseconds)ms) before \(operation) for plugin: \(pluginID)")
        let didWait = try await scheduler.wait(milliseconds: milliseconds)

        if didWait {
            Logger.cooldownWrapper.debug(
                "Cooldown wait completed before \(operation) for plugin: \(pluginID)")
        }
    }
}
