//
//  AttemptBudget.swift
//  PadReaderCore
//
//  Caps how many times an operation is started for one key: the first
//  `limit` requests are granted, every later one is refused until the
//  budget is reset.
//
//  Why: some work is triggered by a mismatch between what a remote record
//  advertises and what this device holds. Normally doing the work removes
//  the mismatch. When the advertisement can never be satisfied (a record
//  written under an older rule, describing files that were never uploaded)
//  the mismatch is permanent and the work would be repeated on every sync
//  pass. A small budget covers the genuine case, where the data is still
//  on its way and a second or third try succeeds, and bounds the cost of
//  the hopeless one.
//
//  Keys are opaque. A caller that wants a fresh budget whenever the
//  advertised state changes builds that state into the key. The counts
//  live in memory only: a new process starts with a full budget.
//

import Foundation

public struct AttemptBudget: Equatable, Sendable {

    /// Number of attempts granted per key.
    public let limit: Int

    private var spent: [String: Int] = [:]

    /// - Parameter limit: Attempts granted per key. With 0 or less nothing
    ///   is ever granted.
    public init(limit: Int) {
        self.limit = limit
    }

    /// Asks for one attempt for `key`.
    ///
    /// - Returns: `true`, having counted the attempt, while fewer than
    ///   `limit` were granted for `key`; `false` once the limit has been
    ///   reached, in which case nothing is recorded. The attempt is counted
    ///   when it is granted, whatever its outcome turns out to be.
    public mutating func spend(_ key: String) -> Bool {
        let attempts = spent[key, default: 0]
        guard attempts < limit else { return false }
        spent[key] = attempts + 1
        return true
    }

    /// Attempts granted for `key` so far (0 ... `limit`).
    public func attempts(_ key: String) -> Int {
        spent[key, default: 0]
    }

    /// `true` when the next `spend(key)` would be refused.
    public func isExhausted(_ key: String) -> Bool {
        spent[key, default: 0] >= limit
    }

    /// Gives every key its full budget back.
    public mutating func reset() {
        spent.removeAll()
    }
}
