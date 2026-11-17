//
//  RemoteDeleteTracker.swift
//  PadReaderCore
//
//  The bookkeeping around `RemoteDeletePolicy`: which sources are waiting
//  for CloudKit to confirm a deletion, which have already been checked since
//  the last import, and what a CloudKit answer means for each of them.
//
//  Why: a metadata row that vanished is not evidence of a remote delete (a
//  mirror reset purges every row and re-imports the zone afterwards), so a
//  source may only be deleted locally after CloudKit itself has said that
//  the record the app wrote for it is gone. That confirmation is a network
//  call, and it can end three ways: the record is there, the record is
//  gone, or CloudKit could not be asked. Folding "could not be asked" into
//  "gone" would delete every source of a device that happens to be offline
//  during a reset, so the three answers are kept apart as a type
//  (`RemoteExistence`) and exactly one of them can produce
//  `Verdict.applyDelete`.
//
//  The tracker also remembers, per source, the import that was current when
//  it was last checked, so that a source whose record is still in CloudKit
//  is asked about once per completed import instead of on every pass, and a
//  source that could not be checked is asked about again on the next pass.
//
//  The tracker performs no I/O. The caller owns the passes:
//
//      let pass = tracker.beginPass(…)
//      if let importEnd = pass.importEnd {
//          for id in pass.toVerify {
//              tracker.willVerify(id, importEnd: importEnd)
//              let answer = await remoteRecordExists(id)      // Bool?
//              switch tracker.resolve(id, RemoteExistence(answer)) {
//              case .applyDelete:    // remove the source locally
//              case .keep:           // record still in CloudKit
//              case .retryNextPass:  // CloudKit unreachable
//              }
//          }
//      }
//

import Foundation

/// What CloudKit said about the record that proves a source still exists
/// remotely.
public enum RemoteExistence: Equatable, Sendable {
    /// The record is in CloudKit: the source was not deleted remotely.
    case present
    /// CloudKit answered and the record is gone: a real remote delete.
    case absent
    /// CloudKit could not be asked, or did not give a usable answer.
    case unknown

    /// Maps the usual optional answer of an existence check.
    ///
    /// `true` is `.present`, `false` is `.absent`, and `nil` — the check
    /// could not be made — is `.unknown`. `nil` never maps to `.absent`.
    public init(_ answer: Bool?) {
        switch answer {
        case .some(true): self = .present
        case .some(false): self = .absent
        case .none: self = .unknown
        }
    }
}

public struct RemoteDeleteTracker: Sendable {

    /// What one pass found, in the order the caller acts on it.
    public struct Pass: Equatable, Sendable {
        /// Previously pending sources that are no longer missing (their row
        /// is back, or they are no longer loaded). Their bookkeeping has
        /// been dropped.
        public var reappeared: Set<String>
        /// Sources that became pending in this pass, with the time their
        /// absence was first seen.
        public var newlyPending: [String: Date]
        /// `true` when every missing source was held back because a
        /// mirroring reset is in progress. `newlyReportedUnrecoverable` and
        /// `toVerify` are then empty.
        public var heldForReset: Bool
        /// Number of pending sources after this pass.
        public var pendingCount: Int
        /// Missing sources that CloudKit cannot restore and that had not
        /// been reported yet. Each is reported once until it reappears
        /// or the tracker is reset; a confirmed deletion does not clear it.
        public var newlyReportedUnrecoverable: Set<String>
        /// Sources to verify against CloudKit now, in ascending id order.
        public var toVerify: [String]
        /// The import end to hand to `willVerify` for every id in
        /// `toVerify`. `nil` exactly when `toVerify` is empty.
        public var importEnd: Date?

        public init(
            reappeared: Set<String> = [],
            newlyPending: [String: Date] = [:],
            heldForReset: Bool = false,
            pendingCount: Int = 0,
            newlyReportedUnrecoverable: Set<String> = [],
            toVerify: [String] = [],
            importEnd: Date? = nil
        ) {
            self.reappeared = reappeared
            self.newlyPending = newlyPending
            self.heldForReset = heldForReset
            self.pendingCount = pendingCount
            self.newlyReportedUnrecoverable = newlyReportedUnrecoverable
            self.toVerify = toVerify
            self.importEnd = importEnd
        }
    }

    /// What to do with a source after CloudKit was asked about it.
    public enum Verdict: Equatable, Sendable {
        /// CloudKit confirmed the deletion: remove the source locally.
        case applyDelete
        /// The record is still in CloudKit: keep the source. It is not
        /// asked about again until a newer import has completed.
        case keep
        /// CloudKit could not be asked: keep the source and ask again on
        /// the next pass.
        case retryNextPass
    }

    /// Loaded sources whose metadata row is missing, with the time the
    /// absence was first seen. They stay loaded and on disk until CloudKit
    /// confirms the deletion.
    public private(set) var pending: [String: Date]

    /// Per source: the import end that was current when it was last
    /// verified against CloudKit, so each is re-verified at most once per
    /// completed import.
    public private(set) var verifiedAfter: [String: Date]

    /// Sources already reported as kept because they were never uploaded.
    public private(set) var reportedUnrecoverable: Set<String>

    public init() {
        pending = [:]
        verifiedAfter = [:]
        reportedUnrecoverable = []
    }

    /// Evaluates the loaded sources against the metadata rows that exist
    /// now and updates the bookkeeping.
    ///
    /// Sources that reappeared are forgotten and the pending set is
    /// replaced before anything else, so both happen even when the pass is
    /// held for a reset.
    ///
    /// - Parameters:
    ///   - loaded: Sources currently loaded in memory.
    ///   - known: Sources that currently have a metadata row.
    ///   - recoverableFromCloud: Sources whose last known sync status said
    ///     their files are in CloudKit.
    ///   - lastSuccessfulImportEnd: End time of the most recent successful
    ///     CloudKit import, if any was observed in this process.
    ///   - resetSuspected: A mirroring reset has been detected and no
    ///     successful import has completed since.
    ///   - now: Current time.
    public mutating func beginPass(
        loaded: Set<String>,
        known: Set<String>,
        recoverableFromCloud: Set<String>,
        lastSuccessfulImportEnd: Date?,
        resetSuspected: Bool,
        now: Date
    ) -> Pass {
        let evaluation = RemoteDeletePolicy.evaluate(
            loadedIds: loaded,
            metadataIds: known,
            previousPending: pending,
            recoverableFromCloud: recoverableFromCloud,
            lastSuccessfulImportEnd: lastSuccessfulImportEnd,
            resetSuspected: resetSuspected,
            lastVerifiedAfter: verifiedAfter,
            now: now
        )

        var pass = Pass(reappeared: evaluation.reappeared)

        for id in evaluation.reappeared {
            verifiedAfter.removeValue(forKey: id)
            reportedUnrecoverable.remove(id)
        }
        for (id, firstSeen) in evaluation.pending where pending[id] == nil {
            pass.newlyPending[id] = firstSeen
        }
        pending = evaluation.pending
        pass.pendingCount = evaluation.pending.count

        if evaluation.heldForReset {
            pass.heldForReset = true
            return pass
        }

        for id in evaluation.unrecoverable where !reportedUnrecoverable.contains(id) {
            reportedUnrecoverable.insert(id)
            pass.newlyReportedUnrecoverable.insert(id)
        }

        guard !evaluation.candidates.isEmpty, let importEnd = lastSuccessfulImportEnd else {
            return pass
        }
        pass.toVerify = evaluation.candidates.sorted()
        pass.importEnd = importEnd
        return pass
    }

    /// Records that `id` is about to be verified against CloudKit.
    ///
    /// Call this before awaiting the remote check, so that a pass which
    /// starts while the check is in flight does not nominate the source
    /// again for the same import.
    public mutating func willVerify(_ id: String, importEnd: Date) {
        verifiedAfter[id] = importEnd
    }

    /// Applies CloudKit's answer for `id`.
    ///
    /// Only `.absent` returns `.applyDelete`; the source then stops being
    /// pending. `.present` leaves the bookkeeping as `willVerify` set it.
    /// `.unknown` forgets the verification so the next pass asks again.
    public mutating func resolve(_ id: String, _ existence: RemoteExistence) -> Verdict {
        switch existence {
        case .absent:
            pending.removeValue(forKey: id)
            verifiedAfter.removeValue(forKey: id)
            return .applyDelete
        case .present:
            return .keep
        case .unknown:
            verifiedAfter.removeValue(forKey: id)
            return .retryNextPass
        }
    }

    /// Forgets everything, for when all local state is discarded.
    public mutating func reset() {
        pending.removeAll()
        verifiedAfter.removeAll()
        reportedUnrecoverable.removeAll()
    }
}
