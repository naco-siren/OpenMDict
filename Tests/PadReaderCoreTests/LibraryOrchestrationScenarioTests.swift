//
//  LibraryOrchestrationScenarioTests.swift
//  PadReaderCoreTests
//
//  Multi-step scenarios that drive the sync policy types in the order the
//  app's library orchestrator calls them. Each harness below is a small
//  model of one part of that orchestrator: it owns the same policy value,
//  makes the same calls in the same order, and replaces every await and
//  side effect with a step the test controls. A remote check that is
//  "in flight" is the gap between two harness calls.
//
//  The scenarios pin what the policy types do today, including a few
//  interleavings whose outcome is surprising; those are marked "today".
//

import Testing
import Foundation
@testable import PadReaderCore

// MARK: - Time

private let orchT0 = Date(timeIntervalSince1970: 1_760_000_000)
private func orchAt(_ seconds: TimeInterval) -> Date { orchT0.addingTimeInterval(seconds) }

// MARK: - Remote-delete harness

/// One remote-delete pass that may be suspended at a remote check.
private final class OrchDeleteFlight {
    let pass: RemoteDeleteTracker.Pass
    /// The import end captured when the pass began; used for every check.
    let importEnd: Date?
    var remaining: [String]
    var inFlight: String?

    init(pass: RemoteDeleteTracker.Pass, importEnd: Date?, remaining: [String]) {
        self.pass = pass
        self.importEnd = importEnd
        self.remaining = remaining
    }
}

private struct OrchDeletePassResult {
    var pass: RemoteDeleteTracker.Pass
    var verdicts: [String: RemoteDeleteTracker.Verdict]
}

/// Models the orchestrator's "loaded sources without a metadata row" step:
/// beginPass, return when held, then for every id willVerify → (await the
/// remote check) → resolve → apply the delete.
private final class OrchDeleteHarness {
    var tracker = RemoteDeleteTracker()
    var loaded: Set<String>
    var known: Set<String>
    var recoverable: Set<String>
    var importEnd: Date?
    var resetSuspected = false
    var now: Date = orchT0

    private(set) var deleted: [String] = []
    private(set) var checksStarted: [String] = []

    init(loaded: Set<String>, known: Set<String>, recoverable: Set<String>, importEnd: Date?) {
        self.loaded = loaded
        self.known = known
        self.recoverable = recoverable
        self.importEnd = importEnd
    }

    /// The synchronous head of a pass, up to the first remote check.
    func startPass() -> OrchDeleteFlight {
        let pass = tracker.beginPass(
            loaded: loaded,
            known: known,
            recoverableFromCloud: recoverable,
            lastSuccessfulImportEnd: importEnd,
            resetSuspected: resetSuspected,
            now: now
        )
        if pass.heldForReset {
            return OrchDeleteFlight(pass: pass, importEnd: nil, remaining: [])
        }
        guard let captured = pass.importEnd else {
            return OrchDeleteFlight(pass: pass, importEnd: nil, remaining: [])
        }
        return OrchDeleteFlight(pass: pass, importEnd: captured, remaining: pass.toVerify)
    }

    /// Marks the next id as about to be verified and "suspends" on its
    /// remote check. `nil` when the pass has nothing left to check.
    func startNextCheck(_ flight: OrchDeleteFlight) -> String? {
        guard flight.inFlight == nil, !flight.remaining.isEmpty, let importEnd = flight.importEnd else {
            return nil
        }
        let id = flight.remaining.removeFirst()
        tracker.willVerify(id, importEnd: importEnd)
        checksStarted.append(id)
        flight.inFlight = id
        return id
    }

    /// The remote check of `flight` returns `answer`.
    func completeCheck(_ flight: OrchDeleteFlight, answer: Bool?) -> RemoteDeleteTracker.Verdict {
        guard let id = flight.inFlight else {
            preconditionFailure("no remote check is in flight")
        }
        flight.inFlight = nil
        let verdict = tracker.resolve(id, RemoteExistence(answer))
        if verdict == .applyDelete {
            applyRemoteDelete(id)
        }
        return verdict
    }

    /// A whole pass with no interleaving.
    func runPass(answer: (String) -> Bool?) -> OrchDeletePassResult {
        let flight = startPass()
        var verdicts: [String: RemoteDeleteTracker.Verdict] = [:]
        while let id = startNextCheck(flight) {
            verdicts[id] = completeCheck(flight, answer: answer(id))
        }
        return OrchDeletePassResult(pass: flight.pass, verdicts: verdicts)
    }

    /// What the orchestrator's "discard all state" does to this step.
    func resetAllState() {
        tracker.reset()
        loaded.removeAll()
        recoverable.removeAll()
    }

    private func applyRemoteDelete(_ id: String) {
        deleted.append(id)
        loaded.remove(id)
        recoverable.remove(id)
    }
}

// MARK: - Single-flight harness

/// Models the orchestrator's remote-change entry point: a trigger starts a
/// pass only when `begin()` grants it; the end of a pass calls `finish()`
/// and, when that asks for a follow-up, triggers once more.
private final class OrchFlightHarness {
    var gate = SingleFlightGate()
    private(set) var passesStarted = 0
    private(set) var inFlight = 0
    private(set) var maxInFlight = 0

    func trigger() {
        guard gate.begin() else { return }
        passesStarted += 1
        inFlight += 1
        maxInFlight = max(maxInFlight, inFlight)
    }

    func passEnds() {
        inFlight -= 1
        if gate.finish() {
            trigger()
        }
    }
}

// MARK: - Remote-add harness

private final class OrchAddSource {
    var isLoaded = false
    var folderExists = false
    var isComplete = false
    var isAbandoned = false
    var isSynced = true
    var isDownloading = false
    var downloadSucceeds = false
}

private enum OrchAddOutcome: Equatable {
    case notMissing
    case skipped
    case loadedLocal
    case notUploadedYet
    case transferInFlight
    case backingOff
    case downloadFailed
    case downloaded
}

/// Models the orchestrator's "metadata row without a loaded source" step
/// for one source: local decision, then fetch decision, then the download
/// and its report to the back-off.
private final class OrchAddHarness {
    var backoff = RetryBackoff(base: 30, ceiling: 1800)
    var now: Date = orchT0
    /// How long a download runs before it reports its result.
    var downloadDuration: TimeInterval = 0

    private(set) var downloadStarts: [String: [Date]] = [:]
    private(set) var leftoversCleared: [String] = []
    private(set) var backoffQueries = 0

    func pass(_ id: String, _ source: OrchAddSource) -> OrchAddOutcome {
        guard !source.isLoaded else { return .notMissing }

        switch RemoteAddGate.local(
            folderExists: source.folderExists,
            isComplete: source.isComplete,
            isAbandoned: source.isAbandoned
        ) {
        case .skip:
            return .skipped
        case .loadLocal:
            source.isLoaded = true
            return .loadedLocal
        case .clearLeftoversThenConsiderFetch:
            leftoversCleared.append(id)
            source.folderExists = false
        case .considerFetch:
            break
        }

        switch RemoteAddGate.fetch(
            isRecoverableFromCloud: source.isSynced,
            transferInFlight: source.isDownloading,
            backingOff: self.isWaiting(id)
        ) {
        case .notUploadedYet:
            return .notUploadedYet
        case .transferInFlight:
            return .transferInFlight
        case .backingOff:
            return .backingOff
        case .fetch:
            break
        }

        downloadStarts[id, default: []].append(now)
        now = now.addingTimeInterval(downloadDuration)
        if source.downloadSucceeds {
            backoff.recordSuccess(id)
            source.folderExists = true
            source.isComplete = true
            source.isLoaded = true
            return .downloaded
        }
        backoff.recordFailure(id, now: now)
        return .downloadFailed
    }

    /// Seconds after `orchT0` at which each download of `id` started.
    func startOffsets(_ id: String) -> [TimeInterval] {
        (downloadStarts[id] ?? []).map { $0.timeIntervalSince(orchT0) }
    }

    private func isWaiting(_ id: String) -> Bool {
        backoffQueries += 1
        return backoff.isWaiting(id, now: now)
    }
}

// MARK: - Reconcile harness

private struct OrchCounts: Equatable {
    var resources: Int
    var css: Int
    var js: Int
    var fonts: Int
}

/// Models the orchestrator's "resource counts differ" step for one source:
/// skip unless synced, skip when the counts match, then spend one attempt
/// for (source, advertised counts).
private final class OrchReconcileHarness {
    var budget = AttemptBudget(limit: 3)
    private(set) var attempts: [String] = []

    static func key(_ id: String, _ advertised: OrchCounts) -> String {
        "\(id)|\(advertised.resources),\(advertised.css),\(advertised.js),\(advertised.fonts)"
    }

    /// - Returns: `true` when a reconcile was started in this pass.
    func pass(_ id: String, synced: Bool = true, local: OrchCounts, advertised: OrchCounts) -> Bool {
        guard synced else { return false }
        guard local != advertised else { return false }
        let memoKey = Self.key(id, advertised)
        guard budget.spend(memoKey) else { return false }
        attempts.append(memoKey)
        return true
    }
}

// MARK: - Remote-delete scenarios

@Suite
struct OrchRemoteDeleteScenarioTests {

    private static let eleven: Set<String> = Set((1...11).map { "source-\($0)" })

    private static func twoMissing() -> OrchDeleteHarness {
        OrchDeleteHarness(loaded: ["a", "b"], known: [], recoverable: ["a", "b"], importEnd: orchAt(-10))
    }

    @Test("A second pass during an in-flight check does not nominate that source again for the same import")
    func overlappingPassSameImport() {
        let h = Self.twoMissing()

        let first = h.startPass()
        #expect(first.pass.newlyPending == ["a": orchT0, "b": orchT0])
        #expect(first.pass.toVerify == ["a", "b"])
        #expect(first.pass.importEnd == orchAt(-10))
        #expect(first.pass.pendingCount == 2)

        let firstId = h.startNextCheck(first)
        #expect(firstId == "a")
        #expect(h.tracker.verifiedAfter == ["a": orchAt(-10)])

        // A second pass begins while the check of "a" is in flight.
        h.now = orchAt(1)
        let second = h.startPass()
        #expect(second.pass.reappeared.isEmpty)
        #expect(second.pass.newlyPending.isEmpty)
        #expect(second.pass.pendingCount == 2)
        // "a" is protected by willVerify. "b" has not been marked yet, so
        // today the overlapping pass nominates it as well.
        #expect(second.pass.toVerify == ["b"])
        #expect(second.pass.importEnd == orchAt(-10))

        let secondId = h.startNextCheck(second)
        #expect(secondId == "b")

        let verdictA = h.completeCheck(first, answer: true)
        #expect(verdictA == .keep)

        // The first pass walks its own captured list: "b" is checked twice.
        let firstNext = h.startNextCheck(first)
        #expect(firstNext == "b")
        let verdictB2 = h.completeCheck(second, answer: true)
        let verdictB1 = h.completeCheck(first, answer: true)
        #expect(verdictB2 == .keep)
        #expect(verdictB1 == .keep)
        let firstDone = h.startNextCheck(first)
        let secondDone = h.startNextCheck(second)
        #expect(firstDone == nil)
        #expect(secondDone == nil)

        #expect(h.checksStarted == ["a", "b", "b"])
        #expect(h.deleted.isEmpty)
        #expect(h.loaded == ["a", "b"])
        #expect(h.tracker.verifiedAfter == ["a": orchAt(-10), "b": orchAt(-10)])

        // Nothing is asked again until a newer import completes.
        h.now = orchAt(2)
        let third = h.runPass { _ in false }
        #expect(third.pass.toVerify.isEmpty)
        #expect(third.pass.importEnd == nil)
        #expect(third.pass.pendingCount == 2)
        #expect(third.verdicts.isEmpty)
        #expect(h.deleted.isEmpty)
        #expect(h.tracker.pending == ["a": orchT0, "b": orchT0])
    }

    @Test("Import advances during a check: the stale check's unknown answer forgets the newer check's mark (today)")
    func staleUnknownClobbersNewerMark() {
        let h = OrchDeleteHarness(loaded: ["a"], known: [], recoverable: ["a"], importEnd: orchAt(-10))

        let stale = h.startPass()
        let staleId = h.startNextCheck(stale)
        #expect(staleId == "a")

        // A newer import completes and a second pass starts mid-check.
        h.importEnd = orchAt(5)
        h.now = orchAt(6)
        let fresh = h.startPass()
        #expect(fresh.pass.toVerify == ["a"])
        #expect(fresh.pass.importEnd == orchAt(5))
        let freshId = h.startNextCheck(fresh)
        #expect(freshId == "a")
        #expect(h.tracker.verifiedAfter == ["a": orchAt(5)])

        // The older check could not reach CloudKit.
        let staleVerdict = h.completeCheck(stale, answer: nil)
        #expect(staleVerdict == .retryNextPass)
        #expect(h.tracker.verifiedAfter.isEmpty)

        // The newer check says the record is there; the mark stays forgotten.
        let freshVerdict = h.completeCheck(fresh, answer: true)
        #expect(freshVerdict == .keep)
        #expect(h.tracker.verifiedAfter.isEmpty)
        #expect(h.deleted.isEmpty)

        // So the next pass asks again for the same import…
        h.now = orchAt(7)
        let third = h.runPass { _ in true }
        #expect(third.pass.toVerify == ["a"])
        #expect(third.verdicts == ["a": .keep])
        #expect(h.tracker.verifiedAfter == ["a": orchAt(5)])

        // …and only then is the source left alone.
        h.now = orchAt(8)
        let fourth = h.runPass { _ in false }
        #expect(fourth.pass.toVerify.isEmpty)
        #expect(h.checksStarted == ["a", "a", "a"])
        #expect(h.deleted.isEmpty)
        #expect(h.tracker.pending == ["a": orchT0])
    }

    @Test("Two overlapping checks that both find the record gone each return applyDelete (today)")
    func overlappingChecksBothAbsent() {
        let h = OrchDeleteHarness(loaded: ["a"], known: [], recoverable: ["a"], importEnd: orchAt(-10))

        let stale = h.startPass()
        let staleId = h.startNextCheck(stale)
        h.importEnd = orchAt(5)
        h.now = orchAt(6)
        let fresh = h.startPass()
        let freshId = h.startNextCheck(fresh)
        #expect(staleId == "a")
        #expect(freshId == "a")

        let staleVerdict = h.completeCheck(stale, answer: false)
        #expect(staleVerdict == .applyDelete)
        #expect(h.deleted == ["a"])
        #expect(h.loaded.isEmpty)
        #expect(h.tracker.pending.isEmpty)
        #expect(h.tracker.verifiedAfter.isEmpty)

        // The tracker does not remember that "a" was already resolved.
        let freshVerdict = h.completeCheck(fresh, answer: false)
        #expect(freshVerdict == .applyDelete)
        #expect(h.deleted == ["a", "a"])

        h.now = orchAt(7)
        let after = h.runPass { _ in false }
        #expect(after.pass.reappeared.isEmpty)
        #expect(after.pass.newlyPending.isEmpty)
        #expect(after.pass.pendingCount == 0)
        #expect(after.pass.toVerify.isEmpty)
        #expect(h.deleted == ["a", "a"])
    }

    @Test("Every check of a pass is recorded against the import end captured when the pass began")
    func capturedImportEndIsUsedForTheWholePass() {
        let h = Self.twoMissing()

        let flight = h.startPass()
        let firstId = h.startNextCheck(flight)
        #expect(firstId == "a")

        // A newer import completes while "a" is being checked.
        h.importEnd = orchAt(5)
        let verdictA = h.completeCheck(flight, answer: true)
        #expect(verdictA == .keep)

        let secondId = h.startNextCheck(flight)
        #expect(secondId == "b")
        #expect(h.tracker.verifiedAfter == ["a": orchAt(-10), "b": orchAt(-10)])
        let verdictB = h.completeCheck(flight, answer: true)
        #expect(verdictB == .keep)

        // Both are therefore asked about again for the newer import.
        h.now = orchAt(6)
        let next = h.runPass { _ in true }
        #expect(next.pass.toVerify == ["a", "b"])
        #expect(next.pass.importEnd == orchAt(5))
        #expect(next.verdicts == ["a": .keep, "b": .keep])
        #expect(h.tracker.verifiedAfter == ["a": orchAt(5), "b": orchAt(5)])

        h.now = orchAt(7)
        let last = h.runPass { _ in false }
        #expect(last.pass.toVerify.isEmpty)
        #expect(h.deleted.isEmpty)
        #expect(h.checksStarted == ["a", "b", "a", "b"])
    }

    @Test("Import ends advancing between passes: one check per completed import while the record is present")
    func oneCheckPerImport() {
        let h = OrchDeleteHarness(loaded: ["a"], known: [], recoverable: ["a"], importEnd: orchAt(0))

        for round in 0..<5 {
            h.importEnd = orchAt(Double(round) * 100)
            for step in 0..<4 {
                h.now = orchAt(Double(round) * 100 + Double(step) + 1)
                let result = h.runPass { _ in true }
                if step == 0 {
                    #expect(result.pass.toVerify == ["a"])
                    #expect(result.pass.importEnd == orchAt(Double(round) * 100))
                    #expect(result.verdicts == ["a": .keep])
                } else {
                    #expect(result.pass.toVerify.isEmpty)
                    #expect(result.pass.importEnd == nil)
                    #expect(result.verdicts.isEmpty)
                }
                #expect(result.pass.pendingCount == 1)
            }
        }
        #expect(h.checksStarted.count == 5)
        #expect(h.deleted.isEmpty)
        // First seen is kept from the very first pass.
        #expect(h.tracker.pending == ["a": orchAt(1)])

        // An import end that moves backwards or stays equal asks nothing.
        h.importEnd = orchAt(300)
        h.now = orchAt(500)
        let older = h.runPass { _ in false }
        #expect(older.pass.toVerify.isEmpty)
        #expect(h.deleted.isEmpty)

        // The next import finds the record gone: one delete.
        h.importEnd = orchAt(600)
        h.now = orchAt(601)
        let gone = h.runPass { _ in false }
        #expect(gone.pass.toVerify == ["a"])
        #expect(gone.verdicts == ["a": .applyDelete])
        #expect(h.deleted == ["a"])
        #expect(h.loaded.isEmpty)
        #expect(h.tracker.pending.isEmpty)
        #expect(h.tracker.verifiedAfter.isEmpty)
    }

    @Test("Reset during a check: an absent answer still returns applyDelete and the pass carries on (today)")
    func resetDuringCheckThenAbsent() {
        let h = Self.twoMissing()

        let flight = h.startPass()
        let firstId = h.startNextCheck(flight)
        #expect(firstId == "a")

        h.resetAllState()
        #expect(h.tracker.pending.isEmpty)
        #expect(h.tracker.verifiedAfter.isEmpty)
        #expect(h.tracker.reportedUnrecoverable.isEmpty)

        // The check that was in flight returns after the reset.
        let verdictA = h.completeCheck(flight, answer: false)
        #expect(verdictA == .applyDelete)
        #expect(h.deleted == ["a"])
        #expect(h.tracker.pending.isEmpty)
        #expect(h.tracker.verifiedAfter.isEmpty)

        // The suspended pass continues with its captured list and writes a
        // mark for "b" into the freshly reset tracker.
        let secondId = h.startNextCheck(flight)
        #expect(secondId == "b")
        #expect(h.tracker.verifiedAfter == ["b": orchAt(-10)])
        let verdictB = h.completeCheck(flight, answer: true)
        #expect(verdictB == .keep)
        #expect(h.tracker.verifiedAfter == ["b": orchAt(-10)])
        #expect(h.tracker.pending.isEmpty)
        #expect(h.deleted == ["a"])

        // That leftover mark keeps "b" from being asked about for the same
        // import if it is loaded and missing again…
        h.loaded = ["b"]
        h.recoverable = ["b"]
        h.now = orchAt(100)
        let sameImport = h.runPass { _ in false }
        #expect(sameImport.pass.newlyPending == ["b": orchAt(100)])
        #expect(sameImport.pass.toVerify.isEmpty)
        #expect(h.deleted == ["a"])

        // …until a newer import completes.
        h.importEnd = orchAt(200)
        h.now = orchAt(201)
        let newerImport = h.startPass()
        #expect(newerImport.pass.toVerify == ["b"])
        #expect(newerImport.pass.importEnd == orchAt(200))
    }

    @Test("Reset during a check: present and unknown answers leave the reset tracker empty")
    func resetDuringCheckThenPresentOrUnknown() {
        for answer in [Bool?.some(true), Bool?.none] {
            let h = OrchDeleteHarness(loaded: ["a"], known: [], recoverable: ["a"], importEnd: orchAt(-10))
            let flight = h.startPass()
            let id = h.startNextCheck(flight)
            #expect(id == "a")

            h.resetAllState()
            let verdict = h.completeCheck(flight, answer: answer)
            let expected: RemoteDeleteTracker.Verdict = (answer == true) ? .keep : .retryNextPass
            #expect(verdict == expected)
            #expect(h.deleted.isEmpty)
            #expect(h.tracker.pending.isEmpty)
            #expect(h.tracker.verifiedAfter.isEmpty)
            let more = h.startNextCheck(flight)
            #expect(more == nil)

            // A fresh start afterwards: loaded and missing again, the
            // source is new to the tracker and is asked about at once.
            h.loaded = ["a"]
            h.recoverable = ["a"]
            h.now = orchAt(50)
            let next = h.startPass()
            #expect(next.pass.newlyPending == ["a": orchAt(50)])
            #expect(next.pass.toVerify == ["a"])
        }
    }

    @Test("Mirroring reset: passes are held, nothing is checked, and every source survives when the rows return")
    func heldForResetThenRowsReturn() {
        let ids = Self.eleven
        let h = OrchDeleteHarness(loaded: ids, known: ids, recoverable: ids, importEnd: orchAt(-100))

        let calm = h.runPass { _ in false }
        #expect(calm.pass == RemoteDeleteTracker.Pass())

        // The mirror resets: every row is purged.
        h.known = []
        h.resetSuspected = true
        h.now = orchAt(10)
        let held = h.runPass { _ in false }
        #expect(held.pass.heldForReset)
        #expect(held.pass.pendingCount == 11)
        #expect(Set(held.pass.newlyPending.keys) == ids)
        #expect(Set(held.pass.newlyPending.values) == [orchAt(10)])
        #expect(held.pass.toVerify.isEmpty)
        #expect(held.pass.importEnd == nil)
        #expect(held.pass.newlyReportedUnrecoverable.isEmpty)
        #expect(held.verdicts.isEmpty)

        // More notifications while the reset is still in progress.
        for step in 1...5 {
            h.now = orchAt(10 + Double(step) * 2)
            let again = h.runPass { _ in false }
            #expect(again.pass.heldForReset)
            #expect(again.pass.pendingCount == 11)
            #expect(again.pass.newlyPending.isEmpty)
            #expect(again.pass.toVerify.isEmpty)
        }
        #expect(h.checksStarted.isEmpty)
        #expect(h.tracker.verifiedAfter.isEmpty)
        #expect(Set(h.tracker.pending.values) == [orchAt(10)])

        // The zone is imported again: rows are back, the reset is over.
        h.known = ids
        h.resetSuspected = false
        h.importEnd = orchAt(30)
        h.now = orchAt(31)
        let recovered = h.runPass { _ in false }
        #expect(recovered.pass.reappeared == ids)
        #expect(recovered.pass.heldForReset == false)
        #expect(recovered.pass.pendingCount == 0)
        #expect(recovered.pass.toVerify.isEmpty)
        #expect(recovered.pass.importEnd == nil)

        #expect(h.checksStarted.isEmpty)
        #expect(h.deleted.isEmpty)
        #expect(h.loaded == ids)
        #expect(h.tracker.pending.isEmpty)
    }

    @Test("Mirroring reset over, rows not back yet: every source is checked once, CloudKit says present, none is deleted")
    func heldForResetThenCheckedPresent() {
        let ids = Self.eleven
        let h = OrchDeleteHarness(loaded: ids, known: [], recoverable: ids, importEnd: orchAt(-100))
        h.resetSuspected = true
        h.now = orchAt(10)
        let held = h.runPass { _ in false }
        #expect(held.pass.heldForReset)
        #expect(h.checksStarted.isEmpty)

        h.resetSuspected = false
        h.importEnd = orchAt(30)
        h.now = orchAt(31)
        let checked = h.runPass { _ in true }
        #expect(checked.pass.heldForReset == false)
        #expect(checked.pass.newlyPending.isEmpty)
        #expect(checked.pass.toVerify == ids.sorted())
        #expect(checked.pass.importEnd == orchAt(30))
        #expect(checked.verdicts.count == 11)
        #expect(checked.verdicts.values.allSatisfy { $0 == .keep })
        #expect(h.checksStarted == ids.sorted())

        h.now = orchAt(32)
        let quiet = h.runPass { _ in false }
        #expect(quiet.pass.toVerify.isEmpty)
        #expect(quiet.pass.pendingCount == 11)
        #expect(h.checksStarted.count == 11)

        h.known = ids
        h.now = orchAt(40)
        let back = h.runPass { _ in false }
        #expect(back.pass.reappeared == ids)
        #expect(back.pass.pendingCount == 0)
        #expect(h.tracker.verifiedAfter.isEmpty)
        #expect(h.deleted.isEmpty)
        #expect(h.loaded == ids)
    }

    @Test("Mirroring reset followed by recovery: only the source CloudKit confirms gone is deleted")
    func heldForResetThenOneRealDelete() {
        let ids = Self.eleven
        let gone = "source-7"
        let h = OrchDeleteHarness(loaded: ids, known: [], recoverable: ids, importEnd: orchAt(-100))
        h.resetSuspected = true
        h.now = orchAt(10)
        let held = h.runPass { _ in false }
        #expect(held.pass.heldForReset)

        h.known = ids.subtracting([gone])
        h.resetSuspected = false
        h.importEnd = orchAt(30)
        h.now = orchAt(31)
        let recovered = h.runPass { $0 == gone ? false : true }
        #expect(recovered.pass.reappeared == ids.subtracting([gone]))
        #expect(recovered.pass.newlyPending.isEmpty)
        #expect(recovered.pass.pendingCount == 1)
        #expect(recovered.pass.toVerify == [gone])
        #expect(recovered.verdicts == [gone: .applyDelete])

        #expect(h.checksStarted == [gone])
        #expect(h.deleted == [gone])
        #expect(h.loaded == ids.subtracting([gone]))
        #expect(h.tracker.pending.isEmpty)

        h.now = orchAt(32)
        let after = h.runPass { _ in false }
        #expect(after.pass == RemoteDeleteTracker.Pass())
        #expect(h.deleted == [gone])
    }

    @Test("Offline: unknown answers never delete, however many passes run, and the source is asked about again each pass")
    func offlineNeverDeletes() {
        let h = OrchDeleteHarness(
            loaded: ["a", "b", "c"], known: [], recoverable: ["a", "b"], importEnd: orchAt(-10)
        )

        for pass in 0..<20 {
            h.now = orchAt(Double(pass) * 60)
            let result = h.runPass { _ in nil }
            #expect(result.pass.toVerify == ["a", "b"])
            #expect(result.pass.importEnd == orchAt(-10))
            #expect(result.verdicts == ["a": .retryNextPass, "b": .retryNextPass])
            #expect(result.pass.pendingCount == 3)
            let expectedNewlyPending: Int = (pass == 0) ? 3 : 0
            let expectedReported: Set<String> = (pass == 0) ? ["c"] : []
            #expect(result.pass.newlyPending.count == expectedNewlyPending)
            #expect(result.pass.newlyReportedUnrecoverable == expectedReported)
            #expect(h.tracker.verifiedAfter.isEmpty)
        }
        #expect(h.deleted.isEmpty)
        #expect(h.loaded == ["a", "b", "c"])
        #expect(h.checksStarted.count == 40)
        #expect(h.checksStarted.contains("c") == false)
        #expect(h.tracker.pending == ["a": orchT0, "b": orchT0, "c": orchT0])

        // No completed import known: nothing is even asked.
        h.importEnd = nil
        h.now = orchAt(2000)
        let noImport = h.runPass { _ in false }
        #expect(noImport.pass.toVerify.isEmpty)
        #expect(noImport.pass.importEnd == nil)
        #expect(noImport.pass.pendingCount == 3)
        #expect(h.checksStarted.count == 40)
        #expect(h.deleted.isEmpty)

        // Back online: "a" is really gone, "b" is still there.
        h.importEnd = orchAt(-10)
        h.now = orchAt(2100)
        let online = h.runPass { $0 == "a" ? false : true }
        #expect(online.pass.toVerify == ["a", "b"])
        #expect(online.verdicts == ["a": .applyDelete, "b": .keep])
        #expect(h.deleted == ["a"])
        #expect(h.loaded == ["b", "c"])

        h.now = orchAt(2200)
        let settled = h.runPass { _ in false }
        #expect(settled.pass.reappeared.isEmpty)
        #expect(settled.pass.toVerify.isEmpty)
        #expect(settled.pass.pendingCount == 2)
        #expect(h.deleted == ["a"])

        // A newer import while offline again: asked, not deleted, asked again.
        h.importEnd = orchAt(5000)
        for step in 0..<3 {
            h.now = orchAt(5001 + Double(step))
            let result = h.runPass { _ in nil }
            #expect(result.pass.toVerify == ["b"])
            #expect(result.verdicts == ["b": .retryNextPass])
        }
        #expect(h.deleted == ["a"])
        #expect(h.loaded == ["b", "c"])
        #expect(h.tracker.pending == ["b": orchT0, "c": orchT0])
    }

    @Test("A never-uploaded source is never checked or deleted, and is reported once per disappearance")
    func neverUploadedSourceIsKept() {
        let h = OrchDeleteHarness(loaded: ["c", "d"], known: ["d"], recoverable: ["d"], importEnd: orchAt(-10))

        let first = h.runPass { _ in false }
        #expect(first.pass.newlyPending == ["c": orchT0])
        #expect(first.pass.newlyReportedUnrecoverable == ["c"])
        #expect(first.pass.toVerify.isEmpty)
        #expect(first.pass.importEnd == nil)
        #expect(first.pass.pendingCount == 1)

        h.importEnd = orchAt(5)
        h.now = orchAt(6)
        let second = h.runPass { _ in false }
        #expect(second.pass.newlyReportedUnrecoverable.isEmpty)
        #expect(second.pass.toVerify.isEmpty)

        h.known = ["c", "d"]
        h.now = orchAt(7)
        let back = h.runPass { _ in false }
        #expect(back.pass.reappeared == ["c"])
        #expect(back.pass.pendingCount == 0)
        #expect(h.tracker.reportedUnrecoverable.isEmpty)

        h.known = ["d"]
        h.now = orchAt(50)
        let again = h.runPass { _ in false }
        #expect(again.pass.newlyPending == ["c": orchAt(50)])
        #expect(again.pass.newlyReportedUnrecoverable == ["c"])
        #expect(again.pass.toVerify.isEmpty)

        #expect(h.checksStarted.isEmpty)
        #expect(h.deleted.isEmpty)
        #expect(h.loaded == ["c", "d"])
    }
}

// MARK: - Single-flight scenarios

@Suite
struct OrchSingleFlightScenarioTests {

    @Test("A burst of triggers during a pass produces exactly one follow-up pass")
    func burstYieldsOneRerun() {
        let h = OrchFlightHarness()

        h.trigger()
        #expect(h.passesStarted == 1)
        #expect(h.gate.isRunning)
        #expect(h.gate.hasPendingRerun == false)

        for _ in 0..<25 { h.trigger() }
        #expect(h.passesStarted == 1)
        #expect(h.gate.isRunning)
        #expect(h.gate.hasPendingRerun)

        h.passEnds()
        #expect(h.passesStarted == 2)
        #expect(h.inFlight == 1)
        #expect(h.gate.isRunning)
        #expect(h.gate.hasPendingRerun == false)

        h.passEnds()
        #expect(h.passesStarted == 2)
        #expect(h.inFlight == 0)
        #expect(h.gate == SingleFlightGate())
        #expect(h.maxInFlight == 1)
    }

    @Test("Bursts during successive passes: one follow-up per pass that saw triggers, never two passes at once")
    func burstsInEveryPass() {
        let h = OrchFlightHarness()
        h.trigger()

        for round in 1...5 {
            for _ in 0..<(round * 3) { h.trigger() }
            #expect(h.passesStarted == round)
            h.passEnds()
            #expect(h.passesStarted == round + 1)
            #expect(h.inFlight == 1)
            #expect(h.gate.isRunning)
            #expect(h.gate.hasPendingRerun == false)
        }

        // The last follow-up sees no trigger: the chain stops.
        h.passEnds()
        #expect(h.passesStarted == 6)
        #expect(h.inFlight == 0)
        #expect(h.gate == SingleFlightGate())
        #expect(h.maxInFlight == 1)
    }

    @Test("A pass that saw no trigger is not followed up; the next trigger starts a new pass")
    func quietPassHasNoRerun() {
        let h = OrchFlightHarness()

        for expected in 1...4 {
            h.trigger()
            #expect(h.passesStarted == expected)
            h.passEnds()
            #expect(h.passesStarted == expected)
            #expect(h.gate == SingleFlightGate())
        }
        #expect(h.maxInFlight == 1)
    }

    @Test("A single trigger during the follow-up pass asks for one more, and only one")
    func triggerDuringFollowUp() {
        let h = OrchFlightHarness()
        h.trigger()
        h.trigger()
        h.passEnds()
        #expect(h.passesStarted == 2)

        h.trigger()
        #expect(h.passesStarted == 2)
        h.passEnds()
        #expect(h.passesStarted == 3)
        h.passEnds()
        #expect(h.passesStarted == 3)
        #expect(h.gate == SingleFlightGate())
        #expect(h.maxInFlight == 1)
    }

    @Test("Reset during a pass forgets the pending mark and lets the next trigger overlap the running pass (today)")
    func resetDuringPass() {
        let h = OrchFlightHarness()
        h.trigger()
        for _ in 0..<3 { h.trigger() }
        #expect(h.gate.hasPendingRerun)

        h.gate.reset()
        #expect(h.gate == SingleFlightGate())
        #expect(h.inFlight == 1)

        // The first pass is still in flight, but the gate grants another.
        h.trigger()
        #expect(h.passesStarted == 2)
        #expect(h.inFlight == 2)
        #expect(h.maxInFlight == 2)

        // The first pass ends: no follow-up (its mark was forgotten), and
        // the gate reads idle although the second pass is still running.
        h.passEnds()
        #expect(h.passesStarted == 2)
        #expect(h.inFlight == 1)
        #expect(h.gate.isRunning == false)

        h.trigger()
        #expect(h.passesStarted == 3)
        #expect(h.inFlight == 2)

        h.passEnds()
        h.passEnds()
        #expect(h.passesStarted == 3)
        #expect(h.inFlight == 0)
        #expect(h.gate == SingleFlightGate())
    }
}

// MARK: - Remote-add scenarios

@Suite
struct OrchRemoteAddScenarioTests {

    @Test("A download that keeps failing is retried at 30 s doubling to a 30 min ceiling, whatever the pass rate")
    func failingDownloadFollowsBackoffSchedule() {
        let h = OrchAddHarness()
        let source = OrchAddSource()
        var outcomes: [OrchAddOutcome: Int] = [:]

        // A remote-change pass every 10 s for three hours.
        for step in 0...1080 {
            h.now = orchAt(Double(step) * 10)
            let outcome = h.pass("src", source)
            outcomes[outcome, default: 0] += 1
        }

        let starts = h.startOffsets("src")
        #expect(starts == [0, 30, 90, 210, 450, 930, 1890, 3690, 5490, 7290, 9090])
        let gaps = zip(starts.dropFirst(), starts).map { $0 - $1 }
        #expect(gaps == [30, 60, 120, 240, 480, 960, 1800, 1800, 1800, 1800])

        #expect(outcomes == [.downloadFailed: 11, .backingOff: 1070])
        #expect(h.backoffQueries == 1081)
        #expect(h.backoff.failureCount("src") == 11)
        #expect(h.backoff.retryTime("src") == orchAt(10890))
        #expect(source.isLoaded == false)
        #expect(h.leftoversCleared.isEmpty)
    }

    @Test("The wait is measured from when the download gave up, and ends exactly at the retry time")
    func backoffMeasuredFromFailureTime() {
        let h = OrchAddHarness()
        h.downloadDuration = 20
        let source = OrchAddSource()

        let first = h.pass("src", source)
        #expect(first == .downloadFailed)
        #expect(h.now == orchAt(20))
        #expect(h.backoff.retryTime("src") == orchAt(50))

        h.now = orchAt(49)
        let early = h.pass("src", source)
        #expect(early == .backingOff)
        #expect(h.startOffsets("src") == [0])

        h.now = orchAt(50)
        let second = h.pass("src", source)
        #expect(second == .downloadFailed)
        #expect(h.startOffsets("src") == [0, 50])
        #expect(h.backoff.failure("src") == RetryBackoff.Failure(count: 2, retryAfter: orchAt(130)))

        h.now = orchAt(129.5)
        let stillEarly = h.pass("src", source)
        #expect(stillEarly == .backingOff)
        #expect(h.startOffsets("src") == [0, 50])
    }

    @Test("A successful download clears the back-off; a later failure starts again from 30 s")
    func successClearsBackoff() {
        let h = OrchAddHarness()
        let source = OrchAddSource()

        for offset in [0.0, 30, 90] {
            h.now = orchAt(offset)
            let outcome = h.pass("src", source)
            #expect(outcome == .downloadFailed)
        }
        #expect(h.backoff.failure("src") == RetryBackoff.Failure(count: 3, retryAfter: orchAt(210)))

        h.now = orchAt(209)
        let waiting = h.pass("src", source)
        #expect(waiting == .backingOff)

        // The network is back.
        source.downloadSucceeds = true
        h.now = orchAt(210)
        let done = h.pass("src", source)
        #expect(done == .downloaded)
        #expect(source.isLoaded)
        #expect(h.backoff.isEmpty)
        #expect(h.backoff.failureCount("src") == 0)
        #expect(h.backoff.retryTime("src") == nil)
        #expect(h.startOffsets("src") == [0, 30, 90, 210])

        // Loaded: later passes do not consider it at all.
        h.now = orchAt(220)
        let loaded = h.pass("src", source)
        #expect(loaded == .notMissing)
        #expect(h.startOffsets("src").count == 4)

        // It has to be fetched again later and fails: the wait is 30 s again.
        source.isLoaded = false
        source.folderExists = false
        source.isComplete = false
        source.downloadSucceeds = false
        h.now = orchAt(300)
        let failedAgain = h.pass("src", source)
        #expect(failedAgain == .downloadFailed)
        #expect(h.backoff.failure("src") == RetryBackoff.Failure(count: 1, retryAfter: orchAt(330)))

        h.now = orchAt(329)
        let waitingAgain = h.pass("src", source)
        #expect(waitingAgain == .backingOff)
        h.now = orchAt(330)
        let retried = h.pass("src", source)
        #expect(retried == .downloadFailed)
        #expect(h.backoff.failure("src") == RetryBackoff.Failure(count: 2, retryAfter: orchAt(390)))
    }

    @Test("What is on disk decides first: leftovers are cleared even when no fetch can start, and a complete folder loads during back-off")
    func localDecisionComesFirst() {
        let h = OrchAddHarness()
        let source = OrchAddSource()
        source.folderExists = true
        source.isSynced = false

        // Incomplete folder that may still be written to: left alone.
        let skipped = h.pass("src", source)
        #expect(skipped == .skipped)
        #expect(h.leftoversCleared.isEmpty)
        #expect(h.backoffQueries == 0)

        // Now clearly abandoned, but the origin has not uploaded yet.
        source.isAbandoned = true
        let notUploaded = h.pass("src", source)
        #expect(notUploaded == .notUploadedYet)
        #expect(h.leftoversCleared == ["src"])
        #expect(source.folderExists == false)
        #expect(h.backoffQueries == 0)
        #expect(h.startOffsets("src").isEmpty)

        // Nothing on disk any more: asking again clears nothing.
        let stillNotUploaded = h.pass("src", source)
        #expect(stillNotUploaded == .notUploadedYet)
        #expect(h.leftoversCleared == ["src"])

        // Uploaded; the first fetch fails and the back-off starts.
        source.isSynced = true
        let failed = h.pass("src", source)
        #expect(failed == .downloadFailed)
        h.now = orchAt(10)
        let waiting = h.pass("src", source)
        #expect(waiting == .backingOff)
        #expect(h.backoffQueries == 2)

        // A complete folder shows up meanwhile: it is loaded at once, the
        // back-off is neither asked nor cleared.
        source.folderExists = true
        source.isComplete = true
        h.now = orchAt(11)
        let local = h.pass("src", source)
        #expect(local == .loadedLocal)
        #expect(source.isLoaded)
        #expect(h.backoffQueries == 2)
        #expect(h.backoff.failureCount("src") == 1)
        #expect(h.backoff.retryTime("src") == orchAt(30))
        #expect(h.startOffsets("src") == [0])
    }

    @Test("A transfer already in flight is never doubled and the back-off is not consulted for it")
    func transferInFlightSkipsBackoff() {
        let h = OrchAddHarness()
        let source = OrchAddSource()

        let failed = h.pass("src", source)
        #expect(failed == .downloadFailed)
        #expect(h.backoffQueries == 1)

        // Long after the retry time, but another caller is downloading it.
        source.isDownloading = true
        h.now = orchAt(1000)
        for _ in 0..<5 {
            let outcome = h.pass("src", source)
            #expect(outcome == .transferInFlight)
        }
        #expect(h.backoffQueries == 1)
        #expect(h.startOffsets("src") == [0])
        #expect(h.backoff.failureCount("src") == 1)

        // That transfer ended without loading the source: fetch again.
        source.isDownloading = false
        source.downloadSucceeds = true
        let done = h.pass("src", source)
        #expect(done == .downloaded)
        #expect(h.startOffsets("src") == [0, 1000])
        #expect(h.backoff.isEmpty)
    }

    @Test("Back-off is per source, and discarding all state lets every source be fetched at once")
    func backoffIsPerSourceAndResettable() {
        let h = OrchAddHarness()
        let failing = OrchAddSource()
        let healthy = OrchAddSource()
        healthy.downloadSucceeds = true
        let late = OrchAddSource()

        let a0 = h.pass("failing", failing)
        let b0 = h.pass("healthy", healthy)
        #expect(a0 == .downloadFailed)
        #expect(b0 == .downloaded)
        #expect(h.backoff.failureCount("failing") == 1)
        #expect(h.backoff.failureCount("healthy") == 0)

        h.now = orchAt(10)
        let a1 = h.pass("failing", failing)
        let c1 = h.pass("late", late)
        #expect(a1 == .backingOff)
        #expect(c1 == .downloadFailed)
        #expect(h.backoff.retryTime("failing") == orchAt(30))
        #expect(h.backoff.retryTime("late") == orchAt(40))

        h.now = orchAt(30)
        let a2 = h.pass("failing", failing)
        let c2 = h.pass("late", late)
        #expect(a2 == .downloadFailed)
        #expect(c2 == .backingOff)
        #expect(h.backoff.retryTime("failing") == orchAt(90))

        // Discard all state.
        h.backoff.reset()
        #expect(h.backoff.isEmpty)
        h.now = orchAt(31)
        let a3 = h.pass("failing", failing)
        let c3 = h.pass("late", late)
        #expect(a3 == .downloadFailed)
        #expect(c3 == .downloadFailed)
        #expect(h.backoff.failure("failing") == RetryBackoff.Failure(count: 1, retryAfter: orchAt(61)))
        #expect(h.backoff.failure("late") == RetryBackoff.Failure(count: 1, retryAfter: orchAt(61)))
        #expect(h.startOffsets("failing") == [0, 30, 31])
        #expect(h.startOffsets("late") == [10, 31])
        #expect(h.startOffsets("healthy") == [0])
    }
}

// MARK: - Reconcile-budget scenarios

@Suite
struct OrchReconcileBudgetScenarioTests {

    private static let none = OrchCounts(resources: 0, css: 0, js: 0, fonts: 0)
    private static let oneResource = OrchCounts(resources: 1, css: 0, js: 0, fonts: 0)
    private static let twoResources = OrchCounts(resources: 2, css: 1, js: 0, fonts: 0)

    @Test("An advertisement that can never be satisfied is reconciled three times, then left alone")
    func hopelessAdvertisementIsCapped() {
        let h = OrchReconcileHarness()
        let key = OrchReconcileHarness.key("d1", Self.twoResources)
        #expect(key == "d1|2,1,0,0")

        var started: [Bool] = []
        for _ in 0..<50 {
            let ran = h.pass("d1", local: Self.none, advertised: Self.twoResources)
            started.append(ran)
        }
        #expect(started.prefix(3) == [true, true, true])
        #expect(started.dropFirst(3).contains(true) == false)
        #expect(h.attempts == [key, key, key])
        #expect(h.budget.attempts(key) == 3)
        #expect(h.budget.isExhausted(key))
    }

    @Test("A change in the advertised counts gets a fresh budget; the old advertisement stays spent")
    func newAdvertisementGetsFreshBudget() {
        let h = OrchReconcileHarness()
        let oldKey = OrchReconcileHarness.key("d1", Self.oneResource)
        let newKey = OrchReconcileHarness.key("d1", Self.twoResources)

        for _ in 0..<10 {
            _ = h.pass("d1", local: Self.none, advertised: Self.oneResource)
        }
        #expect(h.attempts == [oldKey, oldKey, oldKey])

        // The origin device re-saves different counts.
        for _ in 0..<10 {
            _ = h.pass("d1", local: Self.none, advertised: Self.twoResources)
        }
        #expect(h.attempts == [oldKey, oldKey, oldKey, newKey, newKey, newKey])

        // Going back to the first advertisement: still spent.
        let back = h.pass("d1", local: Self.none, advertised: Self.oneResource)
        #expect(back == false)
        #expect(h.attempts.count == 6)
        #expect(h.budget.isExhausted(oldKey))
        #expect(h.budget.isExhausted(newKey))
    }

    @Test("Budgets are per source; passes with matching counts or an unsynced source spend nothing")
    func perSourceAndOnlyOnMismatch() {
        let h = OrchReconcileHarness()
        let key1 = OrchReconcileHarness.key("d1", Self.twoResources)
        let key2 = OrchReconcileHarness.key("d2", Self.twoResources)

        // Not synced yet: nothing is spent however often it is seen.
        for _ in 0..<10 {
            let ran = h.pass("d1", synced: false, local: Self.none, advertised: Self.twoResources)
            #expect(ran == false)
        }
        #expect(h.budget.attempts(key1) == 0)

        // d1 exhausts its budget; d2 is unaffected.
        for _ in 0..<5 {
            _ = h.pass("d1", local: Self.none, advertised: Self.twoResources)
        }
        #expect(h.budget.isExhausted(key1))
        #expect(h.budget.attempts(key2) == 0)
        let d2First = h.pass("d2", local: Self.none, advertised: Self.twoResources)
        #expect(d2First)
        #expect(h.budget.attempts(key2) == 1)
        #expect(h.budget.isExhausted(key2) == false)

        // d2's update arrives: counts match, further passes spend nothing.
        for _ in 0..<10 {
            let ran = h.pass("d2", local: Self.twoResources, advertised: Self.twoResources)
            #expect(ran == false)
        }
        #expect(h.budget.attempts(key2) == 1)
        #expect(h.attempts == [key1, key1, key1, key2])
    }

    @Test("Attempts are counted when granted: a mismatch that returns later only gets what is left of the budget")
    func remainingBudgetAfterSuccess() {
        let h = OrchReconcileHarness()
        let key = OrchReconcileHarness.key("d1", Self.twoResources)

        let first = h.pass("d1", local: Self.none, advertised: Self.twoResources)
        let second = h.pass("d1", local: Self.oneResource, advertised: Self.twoResources)
        #expect(first)
        #expect(second)

        // The second attempt brought the files: counts match for a while.
        for _ in 0..<10 {
            _ = h.pass("d1", local: Self.twoResources, advertised: Self.twoResources)
        }
        #expect(h.budget.attempts(key) == 2)

        // The same mismatch comes back (a local file went away).
        let third = h.pass("d1", local: Self.oneResource, advertised: Self.twoResources)
        let fourth = h.pass("d1", local: Self.oneResource, advertised: Self.twoResources)
        #expect(third)
        #expect(fourth == false)
        #expect(h.attempts == [key, key, key])
    }

    @Test("Discarding all state gives every advertisement its three attempts back")
    func resetRestoresBudget() {
        let h = OrchReconcileHarness()
        let key = OrchReconcileHarness.key("d1", Self.twoResources)

        for _ in 0..<10 {
            _ = h.pass("d1", local: Self.none, advertised: Self.twoResources)
        }
        #expect(h.attempts.count == 3)

        h.budget.reset()
        #expect(h.budget.attempts(key) == 0)
        #expect(h.budget.isExhausted(key) == false)

        for _ in 0..<10 {
            _ = h.pass("d1", local: Self.none, advertised: Self.twoResources)
        }
        #expect(h.attempts.count == 6)
        #expect(h.budget.isExhausted(key))
    }
}
