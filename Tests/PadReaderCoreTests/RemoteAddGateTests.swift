import Testing
import Foundation
@testable import PadReaderCore

// MARK: - Fixtures

/// Sync status of a metadata row as the app stores it (raw values match the
/// app's own enum: 0 pending, 1 synced, 2 too large, 3 error).
private enum AddStatus: Int16 {
    case pending = 0, synced = 1, tooLarge = 2, error = 3
}

/// One not-loaded source as a remote-change pass sees it.
private struct AddScenario: CustomStringConvertible {
    var folderExists: Bool
    var complete: Bool
    var abandoned: Bool
    /// Raw status of the metadata row; `nil` when no row is found.
    var statusRaw: Int16?
    var inFlight: Bool
    /// Retry time of a recorded fetch failure, if any.
    var retryAfter: Date?
    var now: Date

    var description: String {
        "folder=\(folderExists) complete=\(complete) abandoned=\(abandoned) "
            + "status=\(statusRaw.map { "\($0)" } ?? "nil") inFlight=\(inFlight) "
            + "retryAfter=\(retryAfter.map { String($0.timeIntervalSince(now)) } ?? "nil")"
    }
}

/// Everything observable about handling one source: which predicates were
/// asked, in which order, and which effects followed.
private enum AddEvent: Equatable {
    case askedComplete, askedAbandoned, askedInFlight, askedFailure
    case removedFolder, invalidatedCache
    case loadedLocal
    case skippedIncomplete, skippedNotUploaded, skippedInFlight, skippedBackingOff
    case startedFetch
}

/// Answers the predicates from a scenario and records every question and
/// effect in order.
private final class AddProbe {
    let scenario: AddScenario
    private(set) var events: [AddEvent] = []

    init(_ scenario: AddScenario) { self.scenario = scenario }

    func record(_ event: AddEvent) { events.append(event) }

    func isComplete() -> Bool { record(.askedComplete); return scenario.complete }
    func isAbandoned() -> Bool { record(.askedAbandoned); return scenario.abandoned }
    func isInFlight() -> Bool { record(.askedInFlight); return scenario.inFlight }
    func failureRetryAfter() -> Date? { record(.askedFailure); return scenario.retryAfter }

    func count(_ event: AddEvent) -> Int { events.filter { $0 == event }.count }
}

/// Faithful transcription of the app's remote-add loop body
/// (DictionaryService.swift, `processRemoteChange`, step 2, lines 447-499),
/// over plain values. `return` stands for the loop's `continue`.
private func referenceRemoteAdd(_ s: AddScenario, _ p: AddProbe) {
    var hasLocalFiles = s.folderExists                                  // 449
    if hasLocalFiles && !p.isComplete() {                               // 450
        if p.isAbandoned() {                                            // 454
            p.record(.removedFolder)                                    // 456
            p.record(.invalidatedCache)                                 // 457
            hasLocalFiles = false                                       // 458
        } else {
            p.record(.skippedIncomplete)                                // 460
            return
        }
    }

    if hasLocalFiles {                                                  // 464
        p.record(.loadedLocal)                                          // 467
    } else {
        let syncStatus = s.statusRaw.flatMap {                          // 473-476
            AddStatus(rawValue: $0)
        } ?? .pending

        guard syncStatus == .synced else {                              // 478
            p.record(.skippedNotUploaded)                               // 480
            return
        }
        guard !p.isInFlight() else {                                    // 482
            p.record(.skippedInFlight)
            return
        }
        if let retryAfter = p.failureRetryAfter(), retryAfter > s.now { // 483
            p.record(.skippedBackingOff)
            return
        }
        p.record(.startedFetch)                                         // 486-488
    }
}

/// The same loop body written the way the app is meant to call the gate.
private func gatedRemoteAdd(_ s: AddScenario, _ p: AddProbe) {
    let local = RemoteAddGate.local(
        folderExists: s.folderExists,
        isComplete: p.isComplete(),
        isAbandoned: p.isAbandoned()
    )
    switch local {
    case .skip:
        p.record(.skippedIncomplete)
        return
    case .loadLocal:
        p.record(.loadedLocal)
        return
    case .clearLeftoversThenConsiderFetch:
        p.record(.removedFolder)
        p.record(.invalidatedCache)
    case .considerFetch:
        break
    }

    let syncStatus = s.statusRaw.flatMap { AddStatus(rawValue: $0) } ?? .pending
    let decision = RemoteAddGate.fetch(
        isRecoverableFromCloud: syncStatus == .synced,
        transferInFlight: p.isInFlight(),
        backingOff: RemoteAddGate.isBackingOff(retryAfter: p.failureRetryAfter(), now: s.now)
    )
    switch decision {
    case .notUploadedYet: p.record(.skippedNotUploaded)
    case .transferInFlight: p.record(.skippedInFlight)
    case .backingOff: p.record(.skippedBackingOff)
    case .fetch: p.record(.startedFetch)
    }
}

/// Small deterministic generator (64-bit linear congruential, constant seed).
private struct AddLCG {
    var state: UInt64

    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state >> 33
    }

    mutating func bool() -> Bool { next() % 2 == 0 }

    mutating func pick<T>(_ values: [T]) -> T {
        values[Int(next() % UInt64(values.count))]
    }
}

// MARK: - Tests

@Suite
struct RemoteAddGateTests {

    static let t0 = Date(timeIntervalSince1970: 1_759_900_000)

    private static func scenario(
        folderExists: Bool = false, complete: Bool = false, abandoned: Bool = false,
        statusRaw: Int16? = 1, inFlight: Bool = false, retryAfter: Date? = nil
    ) -> AddScenario {
        AddScenario(folderExists: folderExists, complete: complete, abandoned: abandoned,
                 statusRaw: statusRaw, inFlight: inFlight, retryAfter: retryAfter, now: t0)
    }

    // MARK: local

    @Test("local: every combination returns the expected decision and asks only what it needs")
    func localTable() {
        // (folderExists, complete, abandoned, decision, complete asked, abandoned asked)
        let table: [(Bool, Bool, Bool, RemoteAddGate.LocalDecision, Int, Int)] = [
            (false, false, false, .considerFetch, 0, 0),
            (false, false, true, .considerFetch, 0, 0),
            (false, true, false, .considerFetch, 0, 0),
            (false, true, true, .considerFetch, 0, 0),
            (true, true, false, .loadLocal, 1, 0),
            (true, true, true, .loadLocal, 1, 0),
            (true, false, true, .clearLeftoversThenConsiderFetch, 1, 1),
            (true, false, false, .skip, 1, 1),
        ]
        for (folderExists, complete, abandoned, expected, completeAsked, abandonedAsked) in table {
            let p = AddProbe(Self.scenario(folderExists: folderExists, complete: complete, abandoned: abandoned))
            let decision = RemoteAddGate.local(
                folderExists: folderExists,
                isComplete: p.isComplete(),
                isAbandoned: p.isAbandoned()
            )
            #expect(decision == expected, "\(p.scenario)")
            #expect(p.count(.askedComplete) == completeAsked, "\(p.scenario)")
            #expect(p.count(.askedAbandoned) == abandonedAsked, "\(p.scenario)")
        }
    }

    @Test("local: completeness is asked before abandonment")
    func localOrder() {
        let p = AddProbe(Self.scenario(folderExists: true, complete: false, abandoned: true))
        _ = RemoteAddGate.local(folderExists: true, isComplete: p.isComplete(), isAbandoned: p.isAbandoned())
        #expect(p.events == [.askedComplete, .askedAbandoned])
    }

    @Test("local: only the two fetch-bound decisions go on to the fetch question")
    func considersFetch() {
        #expect(RemoteAddGate.LocalDecision.considerFetch.considersFetch)
        #expect(RemoteAddGate.LocalDecision.clearLeftoversThenConsiderFetch.considersFetch)
        #expect(!RemoteAddGate.LocalDecision.loadLocal.considersFetch)
        #expect(!RemoteAddGate.LocalDecision.skip.considersFetch)
    }

    // MARK: fetch

    @Test("fetch: every combination returns the expected decision and asks only what it needs")
    func fetchTable() {
        // (recoverable, inFlight, backingOff, decision, inFlight asked, backoff asked)
        let table: [(Bool, Bool, Bool, RemoteAddGate.FetchDecision, Int, Int)] = [
            (false, false, false, .notUploadedYet, 0, 0),
            (false, false, true, .notUploadedYet, 0, 0),
            (false, true, false, .notUploadedYet, 0, 0),
            (false, true, true, .notUploadedYet, 0, 0),
            (true, true, false, .transferInFlight, 1, 0),
            (true, true, true, .transferInFlight, 1, 0),
            (true, false, true, .backingOff, 1, 1),
            (true, false, false, .fetch, 1, 1),
        ]
        for (recoverable, inFlight, backingOff, expected, inFlightAsked, backoffAsked) in table {
            let p = AddProbe(Self.scenario(
                inFlight: inFlight,
                retryAfter: backingOff ? Self.t0.addingTimeInterval(60) : nil
            ))
            let decision = RemoteAddGate.fetch(
                isRecoverableFromCloud: recoverable,
                transferInFlight: p.isInFlight(),
                backingOff: RemoteAddGate.isBackingOff(retryAfter: p.failureRetryAfter(), now: Self.t0)
            )
            #expect(decision == expected, "recoverable=\(recoverable) \(p.scenario)")
            #expect(p.count(.askedInFlight) == inFlightAsked, "recoverable=\(recoverable) \(p.scenario)")
            #expect(p.count(.askedFailure) == backoffAsked, "recoverable=\(recoverable) \(p.scenario)")
        }
    }

    @Test("fetch: the in-flight check comes before the backoff check")
    func fetchOrder() {
        let p = AddProbe(Self.scenario())
        _ = RemoteAddGate.fetch(
            isRecoverableFromCloud: true,
            transferInFlight: p.isInFlight(),
            backingOff: RemoteAddGate.isBackingOff(retryAfter: p.failureRetryAfter(), now: Self.t0)
        )
        #expect(p.events == [.askedInFlight, .askedFailure])
    }

    // MARK: isBackingOff

    @Test("isBackingOff: the window is open strictly before the retry time")
    func backoffBoundary() {
        #expect(!RemoteAddGate.isBackingOff(retryAfter: nil, now: Self.t0))
        #expect(RemoteAddGate.isBackingOff(retryAfter: Self.t0.addingTimeInterval(0.001), now: Self.t0))
        #expect(RemoteAddGate.isBackingOff(retryAfter: Self.t0.addingTimeInterval(1800), now: Self.t0))
        #expect(!RemoteAddGate.isBackingOff(retryAfter: Self.t0, now: Self.t0))
        #expect(!RemoteAddGate.isBackingOff(retryAfter: Self.t0.addingTimeInterval(-1), now: Self.t0))
    }

    // MARK: the two steps together

    @Test("Abandoned leftovers are cleared before, and regardless of, the fetch guards")
    func leftoversClearedWhateverTheFetchSays() {
        let later = Self.t0.addingTimeInterval(60)
        let blocked: [(AddScenario, AddEvent)] = [
            (Self.scenario(folderExists: true, abandoned: true, statusRaw: 0), .skippedNotUploaded),
            (Self.scenario(folderExists: true, abandoned: true, statusRaw: nil), .skippedNotUploaded),
            (Self.scenario(folderExists: true, abandoned: true, inFlight: true), .skippedInFlight),
            (Self.scenario(folderExists: true, abandoned: true, retryAfter: later), .skippedBackingOff),
            (Self.scenario(folderExists: true, abandoned: true), .startedFetch),
        ]
        for (s, outcome) in blocked {
            let p = AddProbe(s)
            gatedRemoteAdd(s, p)
            #expect(Array(p.events.prefix(4)) == [.askedComplete, .askedAbandoned, .removedFolder, .invalidatedCache],
                    "\(s)")
            #expect(p.events.last == outcome, "\(s)")
        }
    }

    @Test("A complete folder is loaded without consulting status, transfers or backoff")
    func completeFolderLoads() {
        let s = Self.scenario(folderExists: true, complete: true, abandoned: true, statusRaw: 0,
                              inFlight: true, retryAfter: Self.t0.addingTimeInterval(60))
        let p = AddProbe(s)
        gatedRemoteAdd(s, p)
        #expect(p.events == [.askedComplete, .loadedLocal])
    }

    @Test("An incomplete folder that may still be in use blocks everything in this pass")
    func liveIncompleteFolderSkips() {
        let s = Self.scenario(folderExists: true)
        let p = AddProbe(s)
        gatedRemoteAdd(s, p)
        #expect(p.events == [.askedComplete, .askedAbandoned, .skippedIncomplete])
    }

    @Test("Only a synced status allows a fetch; unknown and missing statuses count as not uploaded")
    func statusGate() {
        for raw in [nil, 0, 2, 3, 7, -1] as [Int16?] {
            let s = Self.scenario(statusRaw: raw)
            let p = AddProbe(s)
            gatedRemoteAdd(s, p)
            #expect(p.events == [.skippedNotUploaded], "\(s)")
        }
        let s = Self.scenario(statusRaw: 1)
        let p = AddProbe(s)
        gatedRemoteAdd(s, p)
        #expect(p.events == [.askedInFlight, .askedFailure, .startedFetch])
    }

    // MARK: differential

    @Test("Differential: exhaustive over every flag, status and retry time")
    func differentialExhaustive() {
        let bools = [false, true]
        let statuses: [Int16?] = [nil, 0, 1, 2, 3, 7]
        let retries: [Date?] = [
            nil, Self.t0.addingTimeInterval(-1), Self.t0,
            Self.t0.addingTimeInterval(1), Self.t0.addingTimeInterval(1800),
        ]
        var checked = 0
        for folderExists in bools {
            for complete in bools {
                for abandoned in bools {
                    for status in statuses {
                        for inFlight in bools {
                            for retry in retries {
                                let s = AddScenario(folderExists: folderExists, complete: complete,
                                                 abandoned: abandoned, statusRaw: status,
                                                 inFlight: inFlight, retryAfter: retry, now: Self.t0)
                                let expected = AddProbe(s)
                                referenceRemoteAdd(s, expected)
                                let actual = AddProbe(s)
                                gatedRemoteAdd(s, actual)
                                #expect(actual.events == expected.events, "\(s)")
                                checked += 1
                            }
                        }
                    }
                }
            }
        }
        #expect(checked == 480)
    }

    @Test("Differential: generated inputs match the original, event for event")
    func differentialGenerated() {
        var rng = AddLCG(state: 0x5EED_CAFE_F00D_1234)
        let statuses: [Int16?] = [nil, 0, 1, 1, 1, 2, 3, 4, -1, Int16.max]
        var outcomes: Set<String> = []

        for _ in 0..<600 {
            let now = Self.t0.addingTimeInterval(Double(rng.next() % 100_000))
            let offsets: [Double?] = [nil, nil, -1800, -1, -0.5, 0, 0.5, 1, 30, 1800]
            let retryAfter = rng.pick(offsets).map { now.addingTimeInterval($0) }
            let s = AddScenario(
                folderExists: rng.bool(), complete: rng.bool(), abandoned: rng.bool(),
                statusRaw: rng.pick(statuses), inFlight: rng.bool(),
                retryAfter: retryAfter, now: now
            )

            let expected = AddProbe(s)
            referenceRemoteAdd(s, expected)
            let actual = AddProbe(s)
            gatedRemoteAdd(s, actual)
            #expect(actual.events == expected.events, "\(s)")

            if let last = expected.events.last { outcomes.insert("\(last)") }
        }

        // The generator reached every way the original can end.
        #expect(outcomes == [
            "loadedLocal", "skippedIncomplete", "skippedNotUploaded",
            "skippedInFlight", "skippedBackingOff", "startedFetch",
        ])
    }
}
