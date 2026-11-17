import Testing
import Foundation
@testable import PadReaderCore

@Suite
struct RemoteDeleteTrackerTests {

    static let t0 = Date(timeIntervalSince1970: 1_759_900_000)
    static func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

    static let eleven: Set<String> = Set((1...11).map { "source-\($0)" })

    /// A pass where nothing is held back and an import has completed.
    static func pass(
        _ tracker: inout RemoteDeleteTracker,
        loaded: Set<String>,
        known: Set<String> = [],
        recoverable: Set<String>? = nil,
        importEnd: Date? = at(-1),
        reset: Bool = false,
        now: Date = t0
    ) -> RemoteDeleteTracker.Pass {
        tracker.beginPass(
            loaded: loaded,
            known: known,
            recoverableFromCloud: recoverable ?? loaded,
            lastSuccessfulImportEnd: importEnd,
            resetSuspected: reset,
            now: now
        )
    }

    // MARK: - RemoteExistence

    @Test("RemoteExistence.init is exhaustive: nil is unknown, never absent")
    func existenceMapping() {
        let table: [(Bool?, RemoteExistence)] = [
            (true, .present),
            (false, .absent),
            (nil, .unknown),
        ]
        for (answer, expected) in table {
            #expect(RemoteExistence(answer) == expected)
        }
        #expect(RemoteExistence(nil) != .absent)
        #expect(RemoteExistence(Optional<Bool>.none) == .unknown)
    }

    @Test("Only a confirmed-absent answer yields applyDelete, whatever the tracker holds")
    func onlyAbsentDeletes() {
        let answers: [(Bool?, RemoteDeleteTracker.Verdict)] = [
            (true, .keep),
            (false, .applyDelete),
            (nil, .retryNextPass),
        ]
        for (answer, expected) in answers {
            // Fresh tracker, id never seen.
            var empty = RemoteDeleteTracker()
            let outcome1 = empty.resolve("a", RemoteExistence(answer))
            #expect(outcome1 == expected)

            // Pending and about to be verified.
            var tracking = RemoteDeleteTracker()
            let p = Self.pass(&tracking, loaded: ["a"])
            #expect(p.toVerify == ["a"])
            tracking.willVerify("a", importEnd: Self.at(-1))
            let outcome2 = tracking.resolve("a", RemoteExistence(answer))
            #expect(outcome2 == expected)
        }
    }

    // MARK: - Incident replay

    @Test("Incident replay: every loaded source missing during a reset gives nothing to verify")
    func incidentReplayHeld() {
        var tracker = RemoteDeleteTracker()
        let first = Self.pass(&tracker, loaded: Self.eleven, reset: true)

        #expect(first.heldForReset)
        #expect(first.toVerify.isEmpty)
        #expect(first.importEnd == nil)
        #expect(first.newlyReportedUnrecoverable.isEmpty)
        #expect(first.pendingCount == 11)
        #expect(Set(first.newlyPending.keys) == Self.eleven)
        #expect(first.newlyPending.values.allSatisfy { $0 == Self.t0 })
        #expect(tracker.pending.count == 11)
        #expect(tracker.verifiedAfter.isEmpty)
        #expect(tracker.reportedUnrecoverable.isEmpty)

        // Still resetting on the next notification: held again, nothing new.
        let second = Self.pass(&tracker, loaded: Self.eleven, reset: true, now: Self.at(5))
        #expect(second.heldForReset)
        #expect(second.toVerify.isEmpty)
        #expect(second.newlyPending.isEmpty)
        #expect(second.pendingCount == 11)
        #expect(tracker.pending.values.allSatisfy { $0 == Self.t0 }, "first-seen time is kept")

        // The re-import brings every row back.
        let third = Self.pass(&tracker, loaded: Self.eleven, known: Self.eleven,
                              importEnd: Self.at(10), now: Self.at(11))
        #expect(third.reappeared == Self.eleven)
        #expect(!third.heldForReset)
        #expect(third.toVerify.isEmpty)
        #expect(third.pendingCount == 0)
        #expect(tracker.pending.isEmpty)
        #expect(tracker.verifiedAfter.isEmpty)
    }

    @Test("Incident without the reset latch: all are verified, and a present record keeps every one")
    func incidentReplayWithoutLatch() {
        var tracker = RemoteDeleteTracker()
        let first = Self.pass(&tracker, loaded: Self.eleven)

        #expect(!first.heldForReset)
        #expect(first.toVerify == Self.eleven.sorted())
        #expect(first.importEnd == Self.at(-1))

        for id in first.toVerify {
            tracker.willVerify(id, importEnd: Self.at(-1))
            let outcome3 = tracker.resolve(id, RemoteExistence(true))
            #expect(outcome3 == .keep)
        }
        #expect(tracker.pending.count == 11)
        #expect(tracker.verifiedAfter.count == 11)

        // Same import: not asked again.
        let second = Self.pass(&tracker, loaded: Self.eleven, now: Self.at(5))
        #expect(second.toVerify.isEmpty)
        #expect(second.importEnd == nil)
        #expect(second.newlyPending.isEmpty)

        // A newer import has completed: asked once more.
        let third = Self.pass(&tracker, loaded: Self.eleven, importEnd: Self.at(20), now: Self.at(21))
        #expect(third.toVerify == Self.eleven.sorted())
        #expect(third.importEnd == Self.at(20))
    }

    @Test("Incident while offline: unknown answers delete nothing and are retried on the next pass")
    func incidentReplayOffline() {
        var tracker = RemoteDeleteTracker()
        let first = Self.pass(&tracker, loaded: Self.eleven)
        for id in first.toVerify {
            tracker.willVerify(id, importEnd: Self.at(-1))
            let outcome4 = tracker.resolve(id, RemoteExistence(nil))
            #expect(outcome4 == .retryNextPass)
        }
        #expect(tracker.pending.count == 11)
        #expect(tracker.verifiedAfter.isEmpty)

        let second = Self.pass(&tracker, loaded: Self.eleven, now: Self.at(5))
        #expect(second.toVerify == Self.eleven.sorted(), "same import, asked again")
    }

    // MARK: - Branches

    @Test("Steady state with nothing missing is an empty pass")
    func steadyState() {
        var tracker = RemoteDeleteTracker()
        let p = Self.pass(&tracker, loaded: ["a"], known: ["a", "b"])
        #expect(p == RemoteDeleteTracker.Pass())
        #expect(tracker.pending.isEmpty)
    }

    @Test("A confirmed remote delete stops being pending and clears its verification")
    func confirmedDelete() {
        var tracker = RemoteDeleteTracker()
        let p = Self.pass(&tracker, loaded: ["a", "b", "c"], known: ["a", "c"])
        #expect(p.toVerify == ["b"])
        #expect(p.newlyPending == ["b": Self.t0])
        #expect(p.pendingCount == 1)

        tracker.willVerify("b", importEnd: Self.at(-1))
        #expect(tracker.verifiedAfter == ["b": Self.at(-1)])
        let outcome5 = tracker.resolve("b", .absent)
        #expect(outcome5 == .applyDelete)
        #expect(tracker.pending.isEmpty)
        #expect(tracker.verifiedAfter.isEmpty)

        // The source is unloaded afterwards: nothing left to report.
        let next = Self.pass(&tracker, loaded: ["a", "c"], known: ["a", "c"])
        #expect(next == RemoteDeleteTracker.Pass())
    }

    @Test("A present record keeps the source pending and verified for this import")
    func presentKeeps() {
        var tracker = RemoteDeleteTracker()
        _ = Self.pass(&tracker, loaded: ["a"])
        tracker.willVerify("a", importEnd: Self.at(-1))
        let outcome6 = tracker.resolve("a", .present)
        #expect(outcome6 == .keep)
        #expect(tracker.pending == ["a": Self.t0])
        #expect(tracker.verifiedAfter == ["a": Self.at(-1)])
    }

    @Test("An unknown answer forgets the verification only")
    func unknownRetries() {
        var tracker = RemoteDeleteTracker()
        _ = Self.pass(&tracker, loaded: ["a", "b"])
        tracker.willVerify("a", importEnd: Self.at(-1))
        tracker.willVerify("b", importEnd: Self.at(-1))
        let outcome7 = tracker.resolve("a", .unknown)
        #expect(outcome7 == .retryNextPass)
        #expect(tracker.pending.count == 2)
        #expect(tracker.verifiedAfter == ["b": Self.at(-1)])
    }

    @Test("No import observed yet: sources become pending but nothing is verified")
    func noImport() {
        var tracker = RemoteDeleteTracker()
        let p = Self.pass(&tracker, loaded: ["a"], importEnd: nil)
        #expect(p.toVerify.isEmpty)
        #expect(p.importEnd == nil)
        #expect(!p.heldForReset)
        #expect(p.newlyPending == ["a": Self.t0])
        #expect(tracker.pending == ["a": Self.t0])
    }

    @Test("Never-uploaded sources are reported once and never verified")
    func unrecoverableReportedOnce() {
        var tracker = RemoteDeleteTracker()
        let first = Self.pass(&tracker, loaded: ["local", "cloud"], recoverable: ["cloud"])
        #expect(first.newlyReportedUnrecoverable == ["local"])
        #expect(first.toVerify == ["cloud"])
        #expect(tracker.reportedUnrecoverable == ["local"])

        let second = Self.pass(&tracker, loaded: ["local", "cloud"], recoverable: ["cloud"],
                               importEnd: Self.at(30), now: Self.at(31))
        #expect(second.newlyReportedUnrecoverable.isEmpty)
        #expect(second.toVerify == ["cloud"])

        // Row comes back, then goes missing again: reported again.
        let third = Self.pass(&tracker, loaded: ["local", "cloud"], known: ["local"],
                              recoverable: ["cloud"], importEnd: Self.at(30), now: Self.at(32))
        #expect(third.reappeared == ["local"])
        #expect(tracker.reportedUnrecoverable.isEmpty)

        let fourth = Self.pass(&tracker, loaded: ["local", "cloud"], recoverable: ["cloud"],
                               importEnd: Self.at(30), now: Self.at(33))
        #expect(fourth.newlyReportedUnrecoverable == ["local"])
        #expect(fourth.newlyPending == ["local": Self.at(33)])
    }

    @Test("Unrecoverable sources with no import: reported, nothing to verify")
    func unrecoverableWithoutImport() {
        var tracker = RemoteDeleteTracker()
        let p = Self.pass(&tracker, loaded: ["local"], recoverable: [], importEnd: nil)
        #expect(p.newlyReportedUnrecoverable == ["local"])
        #expect(p.toVerify.isEmpty)
        #expect(p.importEnd == nil)
    }

    @Test("A held pass still forgets reappeared sources and replaces pending, but reports nothing else")
    func heldPassAppliesWhatPrecedesTheEarlyReturn() {
        var tracker = RemoteDeleteTracker()
        // a: verified and kept; b: never uploaded.
        let first = Self.pass(&tracker, loaded: ["a", "b"], recoverable: ["a"])
        #expect(first.toVerify == ["a"])
        tracker.willVerify("a", importEnd: Self.at(-1))
        let outcome8 = tracker.resolve("a", .present)
        #expect(outcome8 == .keep)
        #expect(tracker.verifiedAfter == ["a": Self.at(-1)])
        #expect(tracker.reportedUnrecoverable == ["b"])

        // Both rows are back, c and d vanish, and a reset is suspected.
        let held = Self.pass(&tracker, loaded: ["a", "b", "c", "d"], known: ["a", "b"],
                             recoverable: ["a", "c"], reset: true, now: Self.at(9))
        #expect(held.heldForReset)
        #expect(held.reappeared == ["a", "b"])
        #expect(held.newlyPending == ["c": Self.at(9), "d": Self.at(9)])
        #expect(held.pendingCount == 2)
        #expect(held.newlyReportedUnrecoverable.isEmpty, "d is not reported while held")
        #expect(held.toVerify.isEmpty)
        #expect(held.importEnd == nil)
        #expect(tracker.pending == ["c": Self.at(9), "d": Self.at(9)])
        #expect(tracker.verifiedAfter.isEmpty)
        #expect(tracker.reportedUnrecoverable.isEmpty)

        // Reset over: d is reported now, c is verified.
        let after = Self.pass(&tracker, loaded: ["a", "b", "c", "d"], known: ["a", "b"],
                              recoverable: ["a", "c"], importEnd: Self.at(20), now: Self.at(21))
        #expect(!after.heldForReset)
        #expect(after.newlyReportedUnrecoverable == ["d"])
        #expect(after.toVerify == ["c"])
        #expect(after.newlyPending.isEmpty)
    }

    @Test("A reset suspected with nothing missing is not a held pass")
    func resetWithNothingMissing() {
        var tracker = RemoteDeleteTracker()
        let p = Self.pass(&tracker, loaded: ["a"], known: ["a"], reset: true)
        #expect(!p.heldForReset)
        #expect(p == RemoteDeleteTracker.Pass())
    }

    @Test("Ids to verify are in ascending string order")
    func verifyOrder() {
        var tracker = RemoteDeleteTracker()
        let p = Self.pass(&tracker, loaded: ["b", "source-10", "a", "source-2", "c"])
        #expect(p.toVerify == ["a", "b", "c", "source-10", "source-2"])
    }

    @Test("A pending source that is no longer loaded counts as reappeared and is forgotten")
    func unloadedWhilePending() {
        var tracker = RemoteDeleteTracker()
        _ = Self.pass(&tracker, loaded: ["a"])
        tracker.willVerify("a", importEnd: Self.at(-1))
        let outcome9 = tracker.resolve("a", .present)
        #expect(outcome9 == .keep)

        let p = Self.pass(&tracker, loaded: [], known: [])
        #expect(p.reappeared == ["a"])
        #expect(p.pendingCount == 0)
        #expect(tracker.pending.isEmpty)
        #expect(tracker.verifiedAfter.isEmpty)
    }

    @Test("willVerify is what suppresses a second nomination for the same import")
    func willVerifyPrecedesTheAnswer() {
        var tracker = RemoteDeleteTracker()
        let first = Self.pass(&tracker, loaded: ["a"])
        #expect(first.toVerify == ["a"])
        tracker.willVerify("a", importEnd: Self.at(-1))
        // No answer yet; a pass that ran now would not ask again.
        let second = Self.pass(&tracker, loaded: ["a"], now: Self.at(1))
        #expect(second.toVerify.isEmpty)
    }

    @Test("reset forgets everything; answers that arrive afterwards keep their meaning")
    func resetClearsAll() {
        var tracker = RemoteDeleteTracker()
        let p = Self.pass(&tracker, loaded: ["a", "b", "local"], recoverable: ["a", "b"])
        #expect(p.toVerify == ["a", "b"])
        tracker.willVerify("a", importEnd: Self.at(-1))
        #expect(!tracker.pending.isEmpty)
        #expect(!tracker.verifiedAfter.isEmpty)
        #expect(!tracker.reportedUnrecoverable.isEmpty)

        tracker.reset()
        #expect(tracker.pending.isEmpty)
        #expect(tracker.verifiedAfter.isEmpty)
        #expect(tracker.reportedUnrecoverable.isEmpty)

        // The check for "a" was in flight during the reset.
        let outcome10 = tracker.resolve("a", .absent)
        #expect(outcome10 == .applyDelete)
        let outcome11 = tracker.resolve("b", .present)
        #expect(outcome11 == .keep)
        let outcome12 = tracker.resolve("b", .unknown)
        #expect(outcome12 == .retryNextPass)
        #expect(tracker.pending.isEmpty)
        #expect(tracker.verifiedAfter.isEmpty)
    }

    // MARK: - Differential test against the original code

    /// One call of the original function with everything it reads.
    struct Step {
        var loaded: Set<String>
        var known: Set<String>
        var recoverable: Set<String>
        var importEnd: Date?
        var resetSuspected: Bool
        var now: Date
        /// Remote answers: ids whose record is gone, ids that cannot be asked.
        var absent: Set<String>
        var unreachable: Set<String>
        /// Whether all state is discarded before this step (the app's reset).
        var resetBefore: Bool

        func remoteExists(_ id: String) -> Bool? {
            if unreachable.contains(id) { return nil }
            return !absent.contains(id)
        }
    }

    /// Everything observable from one call: what is logged, what is asked,
    /// what is deleted, and the bookkeeping afterwards.
    struct Trace: Equatable {
        var reappeared: Set<String> = []
        var newlyPending: [String: Date] = [:]
        /// The count in the "held" log line; nil when the pass was not held.
        var heldCount: Int?
        var loggedUnrecoverable: Set<String> = []
        /// In order: "<id>|<verifiedAfter seen while the check is awaited>|<outcome>".
        var checks: [String] = []
        /// In order: ids handed to the local delete.
        var deleted: [String] = []
        var pendingAfter: [String: Date] = [:]
        var verifiedAfterAfter: [String: Date] = [:]
        var reportedAfter: Set<String> = []
    }

    static func describe(_ date: Date?) -> String {
        date.map { "\($0.timeIntervalSince1970)" } ?? "nil"
    }

    /// Transcription of the original `handleMissingMetadata` and of the
    /// three stored properties it uses, over plain ids. Property and local
    /// names are the original's; logging is replaced by writes to `trace`.
    private final class Reference {
        // Original lines 111, 116, 119.
        var pendingRemoteDeletes: [String: Date] = [:]
        var remoteDeleteVerifiedAfter: [String: Date] = [:]
        var loggedUnrecoverable: Set<String> = []

        // Original lines 229-231 (inside the app's full reset).
        func resetAllState() {
            pendingRemoteDeletes.removeAll()
            remoteDeleteVerifiedAfter.removeAll()
            loggedUnrecoverable.removeAll()
        }

        // Original lines 584-638.
        func handleMissingMetadata(_ step: Step) -> Trace {
            var trace = Trace()
            // 586: `recoverable` is derived from the last known sync status.
            let recoverable = step.recoverable

            // 588-597
            let evaluation = RemoteDeletePolicy.evaluate(
                loadedIds: step.loaded,
                metadataIds: step.known,
                previousPending: pendingRemoteDeletes,
                recoverableFromCloud: recoverable,
                lastSuccessfulImportEnd: step.importEnd,
                resetSuspected: step.resetSuspected,
                lastVerifiedAfter: remoteDeleteVerifiedAfter,
                now: step.now
            )

            // 599-603
            for id in evaluation.reappeared {
                trace.reappeared.insert(id)
                remoteDeleteVerifiedAfter.removeValue(forKey: id)
                loggedUnrecoverable.remove(id)
            }
            // 604-606
            for (id, firstSeen) in evaluation.pending where pendingRemoteDeletes[id] == nil {
                trace.newlyPending[id] = firstSeen
            }
            // 607
            pendingRemoteDeletes = evaluation.pending

            // 609-612
            if evaluation.heldForReset {
                trace.heldCount = evaluation.pending.count
                return finish(trace)
            }

            // 614-618
            for id in evaluation.unrecoverable where !loggedUnrecoverable.contains(id) {
                loggedUnrecoverable.insert(id)
                trace.loggedUnrecoverable.insert(id)
            }

            // 620
            guard !evaluation.candidates.isEmpty, let importEnd = step.importEnd else {
                return finish(trace)
            }

            // 622-637
            for id in evaluation.candidates.sorted() {
                remoteDeleteVerifiedAfter[id] = importEnd
                // 624: the await. What a concurrent reader would see here:
                let seen = RemoteDeleteTrackerTests.describe(remoteDeleteVerifiedAfter[id])
                let exists = step.remoteExists(id)
                switch exists {
                case .some(false):
                    trace.checks.append("\(id)|\(seen)|confirmed")
                    pendingRemoteDeletes.removeValue(forKey: id)
                    remoteDeleteVerifiedAfter.removeValue(forKey: id)
                    trace.deleted.append(id) // 630: applyRemoteDelete(id)
                case .some(true):
                    trace.checks.append("\(id)|\(seen)|rejected")
                case .none:
                    // CloudKit unreachable — try again on the next pass.
                    trace.checks.append("\(id)|\(seen)|unreachable")
                    remoteDeleteVerifiedAfter.removeValue(forKey: id)
                }
            }
            return finish(trace)
        }

        private func finish(_ trace: Trace) -> Trace {
            var trace = trace
            trace.pendingAfter = pendingRemoteDeletes
            trace.verifiedAfterAfter = remoteDeleteVerifiedAfter
            trace.reportedAfter = loggedUnrecoverable
            return trace
        }
    }

    /// The same call made the way the app is meant to use the tracker.
    static func drive(_ tracker: inout RemoteDeleteTracker, _ step: Step) -> Trace {
        var trace = Trace()
        let pass = tracker.beginPass(
            loaded: step.loaded,
            known: step.known,
            recoverableFromCloud: step.recoverable,
            lastSuccessfulImportEnd: step.importEnd,
            resetSuspected: step.resetSuspected,
            now: step.now
        )
        trace.reappeared = pass.reappeared
        trace.newlyPending = pass.newlyPending
        if pass.heldForReset {
            trace.heldCount = pass.pendingCount
        }
        trace.loggedUnrecoverable = pass.newlyReportedUnrecoverable

        if let importEnd = pass.importEnd {
            for id in pass.toVerify {
                tracker.willVerify(id, importEnd: importEnd)
                let seen = describe(tracker.verifiedAfter[id])
                switch tracker.resolve(id, RemoteExistence(step.remoteExists(id))) {
                case .applyDelete:
                    trace.checks.append("\(id)|\(seen)|confirmed")
                    trace.deleted.append(id)
                case .keep:
                    trace.checks.append("\(id)|\(seen)|rejected")
                case .retryNextPass:
                    trace.checks.append("\(id)|\(seen)|unreachable")
                }
            }
        } else {
            #expect(pass.toVerify.isEmpty, "importEnd is nil exactly when there is nothing to verify")
        }

        trace.pendingAfter = tracker.pending
        trace.verifiedAfterAfter = tracker.verifiedAfter
        trace.reportedAfter = tracker.reportedUnrecoverable
        return trace
    }

    /// Small deterministic generator (64-bit linear congruential).
    struct Generator {
        var state: UInt64

        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state >> 33
        }

        /// Uniform-ish value in `0..<bound`.
        mutating func below(_ bound: Int) -> Int {
            Int(next() % UInt64(bound))
        }

        /// `true` with probability `percent` / 100.
        mutating func chance(_ percent: Int) -> Bool {
            below(100) < percent
        }

        mutating func subset(of ids: [String], percent: Int) -> Set<String> {
            var result: Set<String> = []
            for id in ids where chance(percent) {
                result.insert(id)
            }
            return result
        }
    }

    @Test("Differential: the tracker matches the original code over generated histories")
    func differential() {
        let universe = ["s-01", "s-02", "s-03", "s-04", "s-05", "s-06", "s-10", "s-2"]
        var generator = Generator(state: 0x5EED_CAFE_F00D_0001)

        var steps = 0
        var held = 0
        var checks = 0
        var deletes = 0
        var unreachable = 0

        for history in 0..<300 {
            let reference = Reference()
            var tracker = RemoteDeleteTracker()

            // Each history has its own flavour so that all branches get
            // sustained coverage, not only a uniform mix.
            let knownPercent = [15, 50, 85][generator.below(3)]
            let resetPercent = [0, 20, 60][generator.below(3)]
            let importPercent = [40, 90][generator.below(2)]

            var loaded = generator.subset(of: universe, percent: 80)
            var importEnd: Date? = generator.chance(importPercent) ? Self.at(0) : nil
            var clock: TimeInterval = 100

            for index in 0..<12 {
                clock += TimeInterval(1 + generator.below(50))
                // Imports complete (monotonically), occasionally the latest
                // one is forgotten, as after a store reload.
                if generator.chance(35) {
                    importEnd = Self.at(clock - 1)
                } else if generator.chance(5) {
                    importEnd = nil
                }
                // Sources come and go locally.
                if generator.chance(20) {
                    loaded.insert(universe[generator.below(universe.count)])
                }
                if generator.chance(10) {
                    loaded.remove(universe[generator.below(universe.count)])
                }

                let step = Step(
                    loaded: loaded,
                    known: generator.subset(of: universe, percent: knownPercent),
                    recoverable: generator.subset(of: universe, percent: 75),
                    importEnd: importEnd,
                    resetSuspected: generator.chance(resetPercent),
                    now: Self.at(clock),
                    absent: generator.subset(of: universe, percent: 30),
                    unreachable: generator.subset(of: universe, percent: 25),
                    resetBefore: generator.chance(4)
                )

                if step.resetBefore {
                    reference.resetAllState()
                    tracker.reset()
                }

                let expected = reference.handleMissingMetadata(step)
                let actual = Self.drive(&tracker, step)
                #expect(actual == expected, "history \(history), step \(index)")
                if actual != expected { return }

                // The app unloads what was deleted.
                for id in expected.deleted {
                    loaded.remove(id)
                }

                steps += 1
                if expected.heldCount != nil { held += 1 }
                checks += expected.checks.count
                deletes += expected.deleted.count
                unreachable += expected.checks.filter { $0.hasSuffix("unreachable") }.count
            }
        }

        // The generator must actually reach every branch.
        #expect(steps == 300 * 12)
        #expect(held > 100)
        #expect(checks > 300)
        #expect(deletes > 50)
        #expect(unreachable > 50)
    }

    @Test("Differential: the incident, step by step, against the original code")
    func differentialIncident() {
        let reference = Reference()
        var tracker = RemoteDeleteTracker()
        let ids = Self.eleven
        let history = [
            // Reset detected, every row purged, device offline.
            Step(loaded: ids, known: [], recoverable: ids, importEnd: Self.at(-1),
                 resetSuspected: true, now: Self.t0, absent: [], unreachable: ids, resetBefore: false),
            // Latch dropped too early (import reported, rows not back yet), still offline.
            Step(loaded: ids, known: [], recoverable: ids, importEnd: Self.at(5),
                 resetSuspected: false, now: Self.at(6), absent: [], unreachable: ids, resetBefore: false),
            // Online: every record is still in CloudKit.
            Step(loaded: ids, known: [], recoverable: ids, importEnd: Self.at(5),
                 resetSuspected: false, now: Self.at(7), absent: [], unreachable: [], resetBefore: false),
            // Rows re-imported.
            Step(loaded: ids, known: ids, recoverable: ids, importEnd: Self.at(9),
                 resetSuspected: false, now: Self.at(10), absent: [], unreachable: [], resetBefore: false),
        ]
        for (index, step) in history.enumerated() {
            let expected = reference.handleMissingMetadata(step)
            let actual = Self.drive(&tracker, step)
            #expect(actual == expected, "step \(index)")
            #expect(actual.deleted.isEmpty, "step \(index)")
        }
        #expect(tracker.pending.isEmpty)
    }
}
