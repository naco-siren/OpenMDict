//
//  DeferredFlush.swift
//  PadReaderData
//
//  Decides when a store that keeps its truth in memory writes to disk.
//
//  A store reports how many entries are waiting each time one changes. The
//  flush then happens at the first of:
//
//    1. the backlog reaching a threshold — a burst of activity is written
//       promptly instead of growing without bound;
//    2. a quiet period after the last change — occasional changes are
//       coalesced into one write;
//    3. the app going to the background, receiving a memory warning or
//       terminating — nothing is left behind.
//
//  A flush that could not be written is tried again after a delay that
//  doubles with every consecutive failure, up to a minute. Without that, a
//  store that fails every time would be retried as fast as it can fail.
//

import Foundation
#if canImport(UIKit)
import UIKit
#endif

@MainActor
final class DeferredFlush {

    private let threshold: Int
    private let quietPeriod: TimeInterval
    private let flush: @MainActor () -> Void

    private var pending: Task<Void, Never>?
    private var lifecycle: LifecycleObserver?
    private var consecutiveFailures = 0

    /// The longest wait between two attempts to write a failing flush.
    static let maximumRetryDelay: TimeInterval = 60

    /// - Parameters:
    ///   - threshold: Backlog size that triggers an immediate flush.
    ///   - quietPeriod: Seconds without a change before a flush.
    ///   - flush: Writes the backlog. Should not retain the store strongly.
    init(threshold: Int = 10, quietPeriod: TimeInterval = 2.0, flush: @escaping @MainActor () -> Void) {
        self.threshold = threshold
        self.quietPeriod = quietPeriod
        self.flush = flush
        self.lifecycle = LifecycleObserver(flush)
    }

    /// Call after every change, with the number of entries now waiting.
    func schedule(backlog: Int) {
        if backlog >= threshold {
            fire()
            return
        }

        fire(after: quietPeriod)
    }

    /// Call when a flush could not be written and its entries are waiting
    /// again. Tries once more after a growing delay, whatever the backlog.
    func scheduleRetry() {
        consecutiveFailures += 1
        let delay = quietPeriod * pow(2, Double(consecutiveFailures - 1))
        fire(after: min(delay, Self.maximumRetryDelay))
    }

    /// Call when a flush was written.
    func flushSucceeded() {
        consecutiveFailures = 0
    }

    private func fire(after delay: TimeInterval) {
        pending?.cancel()
        let nanoseconds = UInt64(delay * 1_000_000_000)
        pending = Task { [weak self] in
            try? await Task.sleep(nanoseconds: nanoseconds)
            guard !Task.isCancelled else { return }
            self?.fire()
        }
    }

    /// Drop a scheduled flush, e.g. because the store flushed on its own or
    /// discarded its backlog.
    func cancel() {
        pending?.cancel()
        pending = nil
    }

    private func fire() {
        cancel()
        flush()
    }
}

/// Runs a handler when the app is about to lose the chance to save.
private final class LifecycleObserver {

    private var tokens: [any NSObjectProtocol] = []

    @MainActor
    init(_ handler: @escaping @MainActor () -> Void) {
        #if canImport(UIKit)
        let names: [Notification.Name] = [
            UIScene.didEnterBackgroundNotification,
            UIApplication.didReceiveMemoryWarningNotification,
            UIApplication.willTerminateNotification,
        ]
        for name in names {
            // These are posted on the main thread, and `queue: .main` runs
            // the block synchronously there: the flush starts before, say,
            // termination proceeds.
            let token = NotificationCenter.default.addObserver(
                forName: name, object: nil, queue: .main
            ) { _ in
                MainActor.assumeIsolated { handler() }
            }
            tokens.append(token)
        }
        #endif
    }

    deinit {
        for token in tokens {
            NotificationCenter.default.removeObserver(token)
        }
    }
}
