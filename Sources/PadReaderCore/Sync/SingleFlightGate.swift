//
//  SingleFlightGate.swift
//  PadReaderCore
//
//  Decides whether a trigger may start a pass of some long-running work
//  now, or must instead be folded into one follow-up pass that starts when
//  the running pass ends.
//
//  Why: a pass that reconciles in-memory state with a synced store is
//  triggered by change notifications, and its own saves post more of them.
//  Two passes interleaving at their suspension points would each act on a
//  snapshot the other is changing. Dropping the triggers that arrive
//  mid-pass is not an option either: the running pass may already have read
//  the state they announce. So triggers that arrive while a pass is running
//  are coalesced into a single mark, and exactly one follow-up pass runs
//  after the current one, however many triggers there were.
//
//  The gate is only the bookkeeping. It owns no task and no clock: the
//  caller starts the work when `begin()` says so, calls `finish()` when the
//  work ends, and calls `begin()` again when `finish()` asks for a
//  follow-up. All calls must come from one isolation domain.
//

import Foundation

public struct SingleFlightGate: Equatable, Sendable {

    /// `true` between a `begin()` that returned `true` and the next
    /// `finish()` or `reset()`.
    public private(set) var isRunning: Bool
    /// `true` when at least one trigger arrived while a pass was running
    /// and the follow-up it asked for has not been handed out yet.
    public private(set) var hasPendingRerun: Bool

    /// An idle gate: nothing running, nothing pending.
    public init() {
        self.isRunning = false
        self.hasPendingRerun = false
    }

    /// Registers a trigger.
    ///
    /// - Returns: `true` when no pass was running: the gate is now marked
    ///   running and the caller must start a pass. `false` when a pass is
    ///   running: the trigger has been noted (any number of them collapse
    ///   into one mark) and the caller must do nothing.
    public mutating func begin() -> Bool {
        guard !isRunning else {
            hasPendingRerun = true
            return false
        }
        isRunning = true
        return true
    }

    /// Registers the end of a pass.
    ///
    /// The gate is marked idle first, and only then is the pending mark
    /// examined and cleared. It is left idle even when a follow-up is
    /// due, so the caller obtains the follow-up through an ordinary
    /// `begin()`, which is then guaranteed to return `true` as long as
    /// nothing else runs in between.
    ///
    /// - Returns: `true` when triggers arrived during the pass: the mark
    ///   has been cleared and the caller must call `begin()` once more and
    ///   start the pass it grants. `false` when there is nothing more to do.
    public mutating func finish() -> Bool {
        isRunning = false
        if hasPendingRerun {
            hasPendingRerun = false
            return true
        }
        return false
    }

    /// Returns the gate to its idle state, forgetting any pending mark.
    ///
    /// This cancels nothing. A pass that is still in flight keeps running
    /// and will call `finish()` later; until then the gate no longer knows
    /// about it, so a trigger arriving in that window is granted a second,
    /// overlapping pass, and the late `finish()` marks the gate idle even
    /// though that second pass is still running.
    public mutating func reset() {
        isRunning = false
        hasPendingRerun = false
    }
}
