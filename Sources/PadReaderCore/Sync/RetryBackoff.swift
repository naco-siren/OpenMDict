//
//  RetryBackoff.swift
//  PadReaderCore
//
//  Decides when a repeatedly failing operation may be tried again: after
//  each consecutive failure of a key the wait doubles, starting at `base`
//  and never exceeding `ceiling`.
//
//  Why: a sync pass runs every time remote data changes, which can be many
//  times a minute. An operation that failed (a transfer on a bad network, a
//  record that is not on the server yet) should be retried, because the
//  failure is usually transient and nothing else will ever retry it; but
//  retrying on every pass hammers the network and the battery, and giving
//  up after a fixed number of failures strands the item until the next
//  launch. Exponential backoff with a ceiling keeps retrying forever at a
//  bounded cost.
//
//  The state lives in memory only and is owned by the caller: a new process
//  starts with a clean slate, and the caller decides when to `reset()`.
//

import Foundation

public struct RetryBackoff: Equatable, Sendable {

    /// What is remembered about a key that has failed.
    public struct Failure: Equatable, Sendable {
        /// Consecutive failures since the last success or reset (1 or more).
        public var count: Int
        /// The key is waiting while the current time is before this.
        public var retryAfter: Date

        public init(count: Int, retryAfter: Date) {
            self.count = count
            self.retryAfter = retryAfter
        }
    }

    /// Wait after the first failure, in seconds.
    public let base: TimeInterval
    /// Longest wait, in seconds.
    public let ceiling: TimeInterval

    private var failures: [String: Failure] = [:]

    /// - Parameters:
    ///   - base: Wait after the first failure; doubled by each further one.
    ///   - ceiling: The wait never grows beyond this.
    public init(base: TimeInterval, ceiling: TimeInterval) {
        self.base = base
        self.ceiling = ceiling
    }

    /// The wait that follows the `count`-th consecutive failure:
    /// `base`, `2·base`, `4·base`, … capped at `ceiling`. `count` is 1 or
    /// more; the store never asks for less.
    public func delay(afterFailures count: Int) -> TimeInterval {
        min(base * pow(2, Double(count - 1)), ceiling)
    }

    /// `true` while `key` has failed and its retry time is still in the
    /// future. At the retry time itself the key is no longer waiting. A key
    /// that never failed, or succeeded since, is never waiting.
    public func isWaiting(_ key: String, now: Date) -> Bool {
        if let failure = failures[key], failure.retryAfter > now { return true }
        return false
    }

    /// Counts one more failure of `key` and schedules its next attempt
    /// `delay(afterFailures:)` after `now`.
    ///
    /// The failure is counted whether or not the key was waiting.
    /// - Returns: The updated record, for a log line.
    @discardableResult
    public mutating func recordFailure(_ key: String, now: Date) -> Failure {
        let count = (failures[key]?.count ?? 0) + 1
        let failure = Failure(count: count,
                              retryAfter: now.addingTimeInterval(delay(afterFailures: count)))
        failures[key] = failure
        return failure
    }

    /// Forgets every failure of `key`: it may be tried at once, and a later
    /// failure starts again from `base`.
    public mutating func recordSuccess(_ key: String) {
        failures.removeValue(forKey: key)
    }

    /// Forgets every failure of every key.
    public mutating func reset() {
        failures.removeAll()
    }

    /// Consecutive failures recorded for `key`; 0 when there are none.
    public func failureCount(_ key: String) -> Int {
        failures[key]?.count ?? 0
    }

    /// When `key` may next be tried; `nil` when it has no recorded failure.
    public func retryTime(_ key: String) -> Date? {
        failures[key]?.retryAfter
    }

    /// The record kept for `key`; `nil` when it has no recorded failure.
    public func failure(_ key: String) -> Failure? {
        failures[key]
    }

    /// `true` when no key has a recorded failure.
    public var isEmpty: Bool { failures.isEmpty }
}
