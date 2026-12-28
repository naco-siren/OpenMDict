import Testing
import Foundation
@testable import PadReaderCore

// MARK: - Reference implementations (transcribed from the app)

/// Faithful transcription of the download backoff in
/// Apps/iOS/OpenMDict-iOS/OpenMDict-iOS/Services/DictionaryService.swift,
/// with `Date()` replaced by a `now` argument.
private struct ReferenceDownloadBackoff {
    // :138  private var downloadFailures: [String: (count: Int, retryAfter: Date)] = [:]
    var downloadFailures: [String: (count: Int, retryAfter: Date)] = [:]

    /// :483  if let failure = downloadFailures[dictId], failure.retryAfter > Date() { continue }
    /// Returns `true` where the original executes `continue`.
    func skips(_ id: String, now: Date) -> Bool {
        if let failure = downloadFailures[id], failure.retryAfter > now { return true }
        return false
    }

    /// :490-497  the bookkeeping after the download returned.
    mutating func finished(_ id: String, downloaded: Bool, now: Date) {
        if downloaded {
            downloadFailures.removeValue(forKey: id)                        // :491
        } else {
            let count = (downloadFailures[id]?.count ?? 0) + 1              // :494
            let delay = min(30 * pow(2, Double(count - 1)), 1800)           // :495
            downloadFailures[id] = (count, now.addingTimeInterval(delay))   // :496
        }
    }

    /// :233  downloadFailures.removeAll()
    mutating func removeAll() {
        downloadFailures.removeAll()
    }
}

/// Faithful transcription of the reconcile-attempts memo in the same file.
private struct ReferenceReconcileMemo {
    // :125  private var resourceReconcileAttempts: [String: Int] = [:]
    var resourceReconcileAttempts: [String: Int] = [:]

    /// :525-527. Returns `false` where the original executes `continue`.
    mutating func proceeds(_ memoKey: String) -> Bool {
        let attempts = resourceReconcileAttempts[memoKey, default: 0]   // :525
        guard attempts < 3 else { return false }                        // :526
        resourceReconcileAttempts[memoKey] = attempts + 1               // :527
        return true
    }

    /// :232  resourceReconcileAttempts.removeAll()
    mutating func removeAll() {
        resourceReconcileAttempts.removeAll()
    }
}

/// Small deterministic generator (64-bit linear congruential, Knuth's
/// MMIX constants); the high bits are returned.
private struct LCG {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state >> 33
    }
    /// Uniform-ish value in `0 ..< bound`.
    mutating func below(_ bound: Int) -> Int {
        Int(next() % UInt64(bound))
    }
}

// MARK: - RetryBackoff

@Suite
struct RetryBackoffTests {

    static let t0 = Date(timeIntervalSince1970: 1_759_900_000)
    static func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

    static func appBackoff() -> RetryBackoff { RetryBackoff(base: 30, ceiling: 1800) }

    @Test("The wait doubles from the base on each failure and stops at the ceiling",
          arguments: [
            (1, 30.0), (2, 60.0), (3, 120.0), (4, 240.0), (5, 480.0), (6, 960.0),
            (7, 1800.0),   // 1920 capped
            (8, 1800.0), (20, 1800.0), (5000, 1800.0),   // 2^4999 overflows to +inf, still capped
          ])
    func delayTable(count: Int, expected: TimeInterval) {
        #expect(Self.appBackoff().delay(afterFailures: count) == expected)
    }

    @Test("A key that never failed is not waiting and has no record")
    func untouchedKey() {
        let backoff = Self.appBackoff()
        #expect(!backoff.isWaiting("a", now: Self.t0))
        #expect(backoff.failureCount("a") == 0)
        #expect(backoff.retryTime("a") == nil)
        #expect(backoff.failure("a") == nil)
        #expect(backoff.isEmpty)
    }

    @Test("The comparison with now is strict: at the retry time the key is free again")
    func strictBoundary() {
        var backoff = Self.appBackoff()
        backoff.recordFailure("a", now: Self.t0)
        #expect(backoff.retryTime("a") == Self.at(30))
        #expect(backoff.isWaiting("a", now: Self.t0))
        #expect(backoff.isWaiting("a", now: Self.at(29.999)))
        #expect(!backoff.isWaiting("a", now: Self.at(30)))
        #expect(!backoff.isWaiting("a", now: Self.at(30.001)))
    }

    @Test("Each failure is measured from the time it is recorded")
    func failuresAccumulate() {
        var backoff = Self.appBackoff()
        let first = backoff.recordFailure("a", now: Self.t0)
        #expect(first == RetryBackoff.Failure(count: 1, retryAfter: Self.at(30)))

        let second = backoff.recordFailure("a", now: Self.at(100))
        #expect(second == RetryBackoff.Failure(count: 2, retryAfter: Self.at(160)))
        #expect(backoff.failure("a") == second)
        #expect(backoff.failureCount("a") == 2)

        // A failure recorded while still waiting counts too, and may move
        // the retry time.
        let third = backoff.recordFailure("a", now: Self.at(101))
        #expect(third == RetryBackoff.Failure(count: 3, retryAfter: Self.at(221)))
    }

    @Test("The count keeps growing after the wait has reached the ceiling")
    func countBeyondCeiling() {
        var backoff = Self.appBackoff()
        for _ in 0..<12 { backoff.recordFailure("a", now: Self.t0) }
        #expect(backoff.failureCount("a") == 12)
        #expect(backoff.retryTime("a") == Self.at(1800))
    }

    @Test("Success forgets the key, so the next failure starts from the base")
    func successClears() {
        var backoff = Self.appBackoff()
        for _ in 0..<5 { backoff.recordFailure("a", now: Self.t0) }
        backoff.recordFailure("b", now: Self.t0)

        backoff.recordSuccess("a")
        #expect(!backoff.isWaiting("a", now: Self.t0))
        #expect(backoff.failure("a") == nil)
        #expect(backoff.isWaiting("b", now: Self.t0), "other keys are untouched")

        #expect(backoff.recordFailure("a", now: Self.at(1)).count == 1)
        #expect(backoff.retryTime("a") == Self.at(31))

        backoff.recordSuccess("never-failed")   // no-op
        #expect(backoff.failureCount("never-failed") == 0)
    }

    @Test("Reset forgets every key")
    func resetClears() {
        var backoff = Self.appBackoff()
        backoff.recordFailure("a", now: Self.t0)
        backoff.recordFailure("b", now: Self.t0)
        #expect(!backoff.isEmpty)
        backoff.reset()
        #expect(backoff.isEmpty)
        #expect(!backoff.isWaiting("a", now: Self.t0))
        #expect(!backoff.isWaiting("b", now: Self.t0))
        #expect(backoff == Self.appBackoff())
    }

    @Test("Keys are independent")
    func independentKeys() {
        var backoff = Self.appBackoff()
        backoff.recordFailure("a", now: Self.t0)
        backoff.recordFailure("a", now: Self.t0)
        backoff.recordFailure("b", now: Self.t0)
        #expect(backoff.retryTime("a") == Self.at(60))
        #expect(backoff.retryTime("b") == Self.at(30))
        #expect(!backoff.isWaiting("c", now: Self.t0))
    }

    @Test("Other base and ceiling values follow the same formula")
    func otherParameters() {
        var backoff = RetryBackoff(base: 1, ceiling: 5)
        #expect(backoff.base == 1)
        #expect(backoff.ceiling == 5)
        let waits = (1...5).map { _ in
            backoff.recordFailure("k", now: Self.t0).retryAfter.timeIntervalSince(Self.t0)
        }
        #expect(waits == [1, 2, 4, 5, 5])

        // A ceiling below the base wins from the first failure.
        #expect(RetryBackoff(base: 10, ceiling: 3).delay(afterFailures: 1) == 3)
    }

    /// Compares every observable of the new type with the transcription.
    private static func expectSame(_ backoff: RetryBackoff, _ reference: ReferenceDownloadBackoff,
                                   keys: [String], now: Date, step: Int) {
        #expect(backoff.isEmpty == reference.downloadFailures.isEmpty, "step \(step)")
        for key in keys {
            let expected = reference.downloadFailures[key]
            #expect(backoff.failureCount(key) == (expected?.count ?? 0), "step \(step) \(key)")
            #expect(backoff.retryTime(key) == expected?.retryAfter, "step \(step) \(key)")
            #expect(backoff.isWaiting(key, now: now) == reference.skips(key, now: now),
                    "step \(step) \(key)")
        }
    }

    @Test("Differential: arbitrary operation sequences match the original bookkeeping",
          arguments: [UInt64(1), 0x5EED, 20_261_117, 0xFFFF_FFFF_FFFF_FFFF])
    func differentialOperations(seed: UInt64) {
        var rng = LCG(seed: seed)
        var backoff = Self.appBackoff()
        var reference = ReferenceDownloadBackoff()
        let keys = (0..<6).map { "source-\($0)" }
        var now = Self.t0

        for step in 0..<600 {
            let key = keys[rng.below(keys.count)]
            switch rng.below(20) {
            case 0..<9:
                reference.finished(key, downloaded: false, now: now)
                let recorded = backoff.recordFailure(key, now: now)
                #expect(recorded.count == reference.downloadFailures[key]?.count, "step \(step)")
                #expect(recorded.retryAfter == reference.downloadFailures[key]?.retryAfter,
                        "step \(step)")
            case 9..<12:
                reference.finished(key, downloaded: true, now: now)
                backoff.recordSuccess(key)
            case 12..<15:
                // Land exactly on a retry time to exercise the strict comparison.
                if let retryAfter = reference.downloadFailures[key]?.retryAfter, retryAfter > now {
                    now = retryAfter
                }
            case 15..<19:
                // Advance by 0 ... 40 min in half-second steps.
                now = now.addingTimeInterval(Double(rng.below(4801)) * 0.5)
            default:
                if rng.below(8) == 0 {
                    reference.removeAll()
                    backoff.reset()
                }
            }
            Self.expectSame(backoff, reference, keys: keys, now: now, step: step)
        }
    }

    @Test("Differential: replaying sync passes makes the same attempts at the same times",
          arguments: [UInt64(7), 0xC0FFEE, 987_654_321])
    func differentialPasses(seed: UInt64) {
        var rng = LCG(seed: seed)
        var backoff = Self.appBackoff()
        var reference = ReferenceDownloadBackoff()
        let keys = (0..<5).map { "source-\($0)" }
        var now = Self.t0
        var attempted: [String] = []
        var expectedAttempted: [String] = []

        for pass in 0..<400 {
            // Passes arrive 0 ... 10 min apart, in whole seconds.
            now = now.addingTimeInterval(Double(rng.below(601)))
            for key in keys {
                // Decided once so that both sides see the same outcome.
                let downloaded = rng.below(4) == 0
                let elapsed = Double(rng.below(20))

                // Original, :483-497
                if !reference.skips(key, now: now) {
                    expectedAttempted.append("\(pass):\(key)")
                    reference.finished(key, downloaded: downloaded,
                                       now: now.addingTimeInterval(elapsed))
                }

                // New type, wired the same way.
                if !backoff.isWaiting(key, now: now) {
                    attempted.append("\(pass):\(key)")
                    if downloaded {
                        backoff.recordSuccess(key)
                    } else {
                        backoff.recordFailure(key, now: now.addingTimeInterval(elapsed))
                    }
                }
            }
            Self.expectSame(backoff, reference, keys: keys, now: now, step: pass)
        }
        #expect(attempted == expectedAttempted)
        #expect(!attempted.isEmpty)
        #expect(attempted.count < 400 * keys.count, "some passes must have been skipped")
    }
}

// MARK: - AttemptBudget

@Suite
struct AttemptBudgetTests {

    @Test("Exactly `limit` attempts are granted per key",
          arguments: [
            (3, [true, true, true, false, false]),
            (1, [true, false, false, false, false]),
            (0, [false, false, false, false, false]),
            (-2, [false, false, false, false, false]),
            (5, [true, true, true, true, true]),
          ])
    func grantsUpToLimit(limit: Int, expected: [Bool]) {
        var budget = AttemptBudget(limit: limit)
        #expect(budget.limit == limit)
        let granted = expected.map { _ in budget.spend("k") }
        #expect(granted == expected)
        #expect(budget.attempts("k") == expected.filter { $0 }.count)
    }

    @Test("A refused request records nothing")
    func refusalDoesNotCount() {
        var budget = AttemptBudget(limit: 3)
        for _ in 0..<10 { _ = budget.spend("k") }
        #expect(budget.attempts("k") == 3)
        #expect(budget.isExhausted("k"))

        var untouched = AttemptBudget(limit: 0)
        let outcome1 = untouched.spend("k")
        #expect(!outcome1)
        #expect(untouched == AttemptBudget(limit: 0))
    }

    @Test("isExhausted predicts the next spend")
    func exhaustion() {
        var budget = AttemptBudget(limit: 2)
        #expect(!budget.isExhausted("k"))
        #expect(budget.attempts("k") == 0)
        let outcome2 = budget.spend("k")
        #expect(outcome2)
        #expect(!budget.isExhausted("k"))
        let outcome3 = budget.spend("k")
        #expect(outcome3)
        #expect(budget.isExhausted("k"))
        let outcome4 = budget.spend("k")
        #expect(!outcome4)
    }

    @Test("Keys are independent, so a key that embeds the advertised state gets a fresh budget when that state changes")
    func independentKeys() {
        var budget = AttemptBudget(limit: 3)
        for _ in 0..<4 { _ = budget.spend("source-1|2,0,0,0") }
        let outcome5 = budget.spend("source-1|2,0,0,0")
        #expect(!outcome5)
        let outcome6 = budget.spend("source-1|3,0,0,0")
        #expect(outcome6)
        let outcome7 = budget.spend("source-2|2,0,0,0")
        #expect(outcome7)
        #expect(budget.attempts("source-1|3,0,0,0") == 1)
    }

    @Test("Reset restores every budget")
    func resetRestores() {
        var budget = AttemptBudget(limit: 3)
        for _ in 0..<3 { _ = budget.spend("a") }
        _ = budget.spend("b")
        budget.reset()
        #expect(budget == AttemptBudget(limit: 3))
        #expect(budget.attempts("a") == 0)
        let outcome8 = budget.spend("a")
        #expect(outcome8)
    }

    @Test("Differential: arbitrary spend/reset sequences match the original memo",
          arguments: [UInt64(3), 0xBADC0DE, 424_242])
    func differential(seed: UInt64) {
        var rng = LCG(seed: seed)
        var budget = AttemptBudget(limit: 3)
        var reference = ReferenceReconcileMemo()

        // Keys built the way the app builds them (:524): id | four counts.
        let keys: [String] = (0..<4).flatMap { id in
            (0..<3).map { count in "source-\(id)|\(count),0,1,\(count)" }
        }

        var granted = 0
        for step in 0..<800 {
            if rng.below(150) == 0 {
                reference.removeAll()
                budget.reset()
            } else {
                let key = keys[rng.below(keys.count)]
                let expected = reference.proceeds(key)
                let actual = budget.spend(key)
                #expect(actual == expected, "step \(step) \(key)")
                if actual { granted += 1 }
            }
            for key in keys {
                let expected = reference.resourceReconcileAttempts[key, default: 0]
                #expect(budget.attempts(key) == expected, "step \(step) \(key)")
                #expect(budget.isExhausted(key) == !(expected < 3), "step \(step) \(key)")
            }
        }
        #expect(granted > 0)
        #expect(granted < 800, "some requests must have been refused")
    }
}
