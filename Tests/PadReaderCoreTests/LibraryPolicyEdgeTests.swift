import Testing
import Foundation
@testable import PadReaderCore

// Branches, boundaries and documented statements of the library policy
// types that the per-type test files leave unpinned. Every expectation is
// the behaviour the code has today.

// MARK: - Fixtures

/// An element whose id need not be unique; `serial` tells apart two
/// elements that share an id.
private struct EdgeSource: Equatable, Sendable, CustomStringConvertible {
    let id: String
    let serial: Int

    init(_ id: String, _ serial: Int = 0) {
        self.id = id
        self.serial = serial
    }

    var description: String { "\(id)#\(serial)" }
}

/// Deterministic generator (64-bit linear congruential, fixed seed).
private struct EdgeLCG {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state >> 33
    }

    /// A value in `0..<bound`; `bound` must be positive.
    mutating func below(_ bound: Int) -> Int {
        Int(next() % UInt64(bound))
    }

    mutating func subset(of values: [String]) -> Set<String> {
        var result: Set<String> = []
        for value in values where below(2) == 0 {
            result.insert(value)
        }
        return result
    }
}

private let edgeT0 = Date(timeIntervalSince1970: 1_759_900_000)
private func edgeAt(_ seconds: TimeInterval) -> Date { edgeT0.addingTimeInterval(seconds) }

// MARK: - LoadPriority

@Suite
struct LibraryPolicyEdgeLoadPriorityTests {

    private static func order(
        _ items: [EdgeSource],
        by strategy: LoadPriority.Strategy,
        defaultOrder: [String] = [],
        bookmarks: [String: Int64] = [:],
        lookups: [String: Int64] = [:],
        sizes: [String: Int64] = [:]
    ) -> [EdgeSource] {
        LoadPriority.order(
            items, by: strategy, id: { $0.id }, defaultOrder: defaultOrder,
            bookmarkCounts: bookmarks, lookupCounts: lookups, sizes: sizes
        )
    }

    @Test("Tiers of large counts: mid-bucket values and the largest count")
    func tierLargeCounts() {
        #expect(LoadPriority.tier(1_000) == 4)
        #expect(LoadPriority.tier(10_000) == 5)
        #expect(LoadPriority.tier(1_000_000) == 8)
        #expect(LoadPriority.tier(Int.max) == 27)
        #expect(LoadPriority.tier(Int(Int64.max)) == 27)
        #expect(LoadPriority.tier(Int(Int64.min)) == 0)
    }

    @Test("Every strategy that reads engagement also reads sizes")
    func engagementImpliesSizes() {
        for strategy in LoadPriority.Strategy.allCases where LoadPriority.needsEngagement(strategy) {
            #expect(LoadPriority.needsSizes(strategy), "\(strategy)")
        }
        #expect(LoadPriority.Strategy(storedValue: Int.min) == .automatic)
    }

    @Test("Usage: two counts reorder exactly when they fall in different tiers")
    func usageTierBoundaries() {
        let items = [EdgeSource("a"), EdgeSource("b")]
        // "a" is ahead by position; "b" overtakes only from a higher tier.
        let table: [(a: Int64, b: Int64, expected: [String])] = [
            (0, 3, ["a", "b"]),
            (3, 4, ["b", "a"]),
            (4, 23, ["a", "b"]),
            (23, 24, ["b", "a"]),
            (24, 123, ["a", "b"]),
            (123, 124, ["b", "a"]),
        ]
        for row in table {
            let byBookmarks = Self.order(items, by: .usage, defaultOrder: ["a", "b"],
                                         bookmarks: ["a": row.a, "b": row.b])
            #expect(byBookmarks.map(\.id) == row.expected, "bookmarks \(row.a) vs \(row.b)")
            let byLookups = Self.order(items, by: .usage, defaultOrder: ["a", "b"],
                                       lookups: ["a": row.a, "b": row.b])
            #expect(byLookups.map(\.id) == row.expected, "lookups \(row.a) vs \(row.b)")
        }
    }

    @Test("Usage: one bookmark tier outranks the largest possible lookup count; extreme counts do not trap")
    func usageExtremeCounts() {
        let items = [EdgeSource("a"), EdgeSource("b")]
        let result = Self.order(items, by: .usage, defaultOrder: ["a", "b"],
                                bookmarks: ["b": 4], lookups: ["a": Int64.max])
        #expect(result.map(\.id) == ["b", "a"])

        // The most negative count is tier 0, like a missing one.
        let negative = Self.order(items, by: .usage, defaultOrder: ["b", "a"],
                                  bookmarks: ["a": Int64.min], lookups: ["a": Int64.min])
        #expect(negative.map(\.id) == ["b", "a"])
    }

    @Test("Usage: an id listed twice in the default collection takes its first position")
    func usageDuplicateInDefaultOrder() {
        let items = [EdgeSource("a"), EdgeSource("b")]
        let result = Self.order(items, by: .usage, defaultOrder: ["b", "a", "b"])
        #expect(result.map(\.id) == ["b", "a"])
    }

    @Test("Smallest first: the extreme sizes sort on either side of an unknown size")
    func smallestFirstExtremes() {
        let items = [EdgeSource("max"), EdgeSource("unknown"), EdgeSource("min")]
        let result = Self.order(items, by: .smallestFirst, sizes: ["max": Int64.max, "min": Int64.min])
        #expect(result.map(\.id) == ["min", "unknown", "max"])

        // No size known at all: the given order is kept.
        #expect(Self.order(items, by: .smallestFirst) == items)
    }

    @Test("Automatic: when every element shares the head id only the first one is returned; the other strategies keep all")
    func automaticOnlyHeadDuplicates() {
        let items = [EdgeSource("h", 1), EdgeSource("h", 2), EdgeSource("h", 3)]
        #expect(Self.order(items, by: .automatic, defaultOrder: ["h"]) == [EdgeSource("h", 1)])
        for strategy in [LoadPriority.Strategy.collectionOrder, .usage, .smallestFirst] {
            #expect(Self.order(items, by: strategy, defaultOrder: ["h"]) == items, "\(strategy)")
        }
    }

    @Test("Automatic: behind the head, unlisted sources are ordered by size")
    func automaticRestBySize() {
        let items = [EdgeSource("big"), EdgeSource("h"), EdgeSource("small")]
        let result = Self.order(items, by: .automatic, defaultOrder: ["h"],
                                sizes: ["big": 500, "small": 5, "h": 9_999])
        #expect(result.map(\.id) == ["h", "small", "big"])
    }

    @Test("Automatic: the head's own engagement and size are never compared")
    func automaticHeadDataIgnored() {
        let items = [EdgeSource("x"), EdgeSource("h"), EdgeSource("y")]
        let plain = Self.order(items, by: .automatic, defaultOrder: ["h", "y", "x"])
        let loaded = Self.order(items, by: .automatic, defaultOrder: ["h", "y", "x"],
                                bookmarks: ["h": -7], lookups: ["h": 0], sizes: ["h": Int64.max])
        #expect(plain.map(\.id) == ["h", "y", "x"])
        #expect(loaded == plain)
    }
}

// MARK: - CollectionRules

@Suite
struct LibraryPolicyEdgeCollectionRulesTests {

    @Test("uniqueName counts numerically past 9 and only matches the exact \"<base> <n>\" form")
    func uniqueNameSuffixes() {
        var taken: Set<String> = ["New"]
        for n in 2...11 { taken.insert("New \(n)") }
        #expect(CollectionRules.uniqueName(from: "New", existing: taken) == "New 12")

        // Near misses do not reserve the suffix.
        #expect(CollectionRules.uniqueName(from: "New", existing: ["New", "New  2", "New 2 ", "New 02", "new 2"]) == "New 2")
    }

    @Test("uniqueName compares names by canonical equivalence")
    func uniqueNameCanonicalEquivalence() {
        // Precomposed é against e + combining acute accent.
        let result = CollectionRules.uniqueName(from: "Caf\u{E9}", existing: ["Cafe\u{301}"])
        #expect(result == "Caf\u{E9} 2")
    }

    @Test("validatedName trims no-break, ideographic and line-separator spaces as well")
    func validatedNameTrimsUnicodeSpaces() throws {
        let among: [(id: String, name: String, isDefault: Bool)] = [
            (id: "u1", name: "Greek", isDefault: false),
            (id: "u2", name: "Latin", isDefault: false),
        ]
        #expect(try CollectionRules.validatedName("\u{A0}Hebrew\u{A0}", forCollection: "u1", among: among) == "Hebrew")
        #expect(try CollectionRules.validatedName("\u{3000}Hebrew\u{3000}", forCollection: "u1", among: among) == "Hebrew")
        #expect(try CollectionRules.validatedName("\u{2028}Hebrew\u{2029}", forCollection: "u1", among: among) == "Hebrew")
        // An inner line break is kept.
        #expect(try CollectionRules.validatedName(" Old\nNorse ", forCollection: "u1", among: among) == "Old\nNorse")
        // Trimming happens before the comparison.
        #expect(throws: CollectionRules.NameConflict(name: "Latin")) {
            try CollectionRules.validatedName("\u{A0}Latin\u{3000}", forCollection: "u1", among: among)
        }
    }

    @Test("validatedName: a canonically equivalent spelling of another collection's name conflicts")
    func validatedNameCanonicalEquivalence() {
        let among: [(id: String, name: String, isDefault: Bool)] = [
            (id: "u1", name: "Greek", isDefault: false),
            (id: "u2", name: "Caf\u{E9}", isDefault: false),
        ]
        #expect(throws: CollectionRules.NameConflict.self) {
            try CollectionRules.validatedName("Cafe\u{301}", forCollection: "u1", among: among)
        }
    }

    @Test("validatedName: every collection sharing the renamed id is exempt; a user collection conflicts even when a default has the name too")
    func validatedNameSharedIdsAndDefaults() throws {
        let sharedId: [(id: String, name: String, isDefault: Bool)] = [
            (id: "u1", name: "Greek", isDefault: false),
            (id: "u1", name: "Latin", isDefault: false),
        ]
        #expect(try CollectionRules.validatedName("Latin", forCollection: "u1", among: sharedId) == "Latin")

        let defaultAndUser: [(id: String, name: String, isDefault: Bool)] = [
            (id: "all", name: "Latin", isDefault: true),
            (id: "u1", name: "Greek", isDefault: false),
            (id: "u2", name: "Latin", isDefault: false),
        ]
        #expect(throws: CollectionRules.NameConflict(name: "Latin")) {
            try CollectionRules.validatedName("Latin", forCollection: "u1", among: defaultAndUser)
        }
        // The same name is free once only the default one carries it.
        let defaultOnly = Array(defaultAndUser.prefix(2))
        #expect(try CollectionRules.validatedName("Latin", forCollection: "u1", among: defaultOnly) == "Latin")
    }

    @Test("NameConflict carries its name and compares by it")
    func nameConflictValue() {
        let conflict = CollectionRules.NameConflict(name: "Latin")
        #expect(conflict.name == "Latin")
        #expect(conflict == CollectionRules.NameConflict(name: "Latin"))
        #expect(conflict != CollectionRules.NameConflict(name: "latin"))
    }

    @Test("Deleting an id shared by a default and a user collection removes only the user one")
    func deleteSharedId() {
        let list: [(id: String, isDefault: Bool)] = [
            (id: "x", isDefault: true),
            (id: "x", isDefault: false),
            (id: "y", isDefault: false),
        ]
        #expect(CollectionRules.indicesAfterDeleting("x", from: list) == [0, 2])
        #expect(CollectionRules.userCollectionIndex(of: "x", in: list) == 1)
    }

    @Test("userCollectionIndex and indicesAfterDeleting agree on every short list")
    func deleteAgreesWithLookup() {
        let cells: [(id: String, isDefault: Bool)] = [
            (id: "a", isDefault: false),
            (id: "a", isDefault: true),
            (id: "b", isDefault: false),
            (id: "b", isDefault: true),
        ]
        var lists: [[(id: String, isDefault: Bool)]] = [[]]
        var frontier: [[(id: String, isDefault: Bool)]] = [[]]
        for _ in 0..<3 {
            var next: [[(id: String, isDefault: Bool)]] = []
            for list in frontier {
                for cell in cells {
                    next.append(list + [cell])
                }
            }
            lists += next
            frontier = next
        }
        #expect(lists.count == 85)

        var failures: [String] = []
        for list in lists {
            for target in ["a", "b", "c"] {
                let survivors = CollectionRules.indicesAfterDeleting(target, from: list)
                let first = CollectionRules.userCollectionIndex(of: target, in: list)
                let removed = Set(list.indices).subtracting(survivors)
                let consistent = survivors == survivors.sorted()
                    && Set(survivors).count == survivors.count
                    && (first == nil) == removed.isEmpty
                    && removed.min() == first
                    && removed.allSatisfy { list[$0].id == target && !list[$0].isDefault }
                    && survivors.allSatisfy { list[$0].id != target || list[$0].isDefault }
                if !consistent {
                    failures.append("\(list) delete \(target): survivors \(survivors), first \(String(describing: first))")
                }
            }
        }
        #expect(failures.isEmpty, "\(failures.prefix(3))")
    }

    @Test("Reordering without a default, with only defaults, and with ids that are not unique")
    func reorderedEdges() {
        let noDefault: [(id: String, isDefault: Bool)] = [
            (id: "u1", isDefault: false),
            (id: "u2", isDefault: false),
        ]
        #expect(CollectionRules.reorderedIndices(of: noDefault, userOrder: ["u2", "u1"]) == [1, 0])
        #expect(CollectionRules.reorderedIndices(of: noDefault, userOrder: []) == [])

        let onlyDefaults: [(id: String, isDefault: Bool)] = [
            (id: "d1", isDefault: true),
            (id: "d2", isDefault: true),
        ]
        #expect(CollectionRules.reorderedIndices(of: onlyDefaults, userOrder: []) == [0, 1])
        #expect(CollectionRules.reorderedIndices(of: onlyDefaults, userOrder: ["d2"]) == [0, 1, 1])

        // Two user collections share an id: one mention keeps the first
        // and leaves the second out.
        let shared: [(id: String, isDefault: Bool)] = [
            (id: "all", isDefault: true),
            (id: "x", isDefault: false),
            (id: "x", isDefault: false),
        ]
        #expect(CollectionRules.reorderedIndices(of: shared, userOrder: ["x"]) == [0, 1])
        #expect(CollectionRules.reorderedIndices(of: shared, userOrder: ["x", "x"]) == [0, 1, 1])
        #expect(CollectionRules.reordered(currentIDs: shared, userOrder: ["x"]) == ["all", "x"])
        #expect(CollectionRules.reordered(currentIDs: [], userOrder: ["x"]) == [])
    }

    @Test("Member edits: existing duplicates survive an append, the empty id is an ordinary id, remove-then-append moves to the end")
    func memberEdits() {
        #expect(CollectionRules.appending("b", to: ["a", "a"]) == ["a", "a", "b"])
        #expect(CollectionRules.appending("", to: ["a"]) == ["a", ""])
        #expect(CollectionRules.appending("", to: ["", "a"]) == nil)
        #expect(CollectionRules.removing("", from: ["", "a", ""]) == ["a"])

        let moved = CollectionRules.appending("a", to: CollectionRules.removing("a", from: ["a", "b", "c"]))
        #expect(moved == ["b", "c", "a"])
        let undone = CollectionRules.removing("z", from: CollectionRules.appending("z", to: ["a", "b"]) ?? [])
        #expect(undone == ["a", "b"])
    }

    @Test("A stored member that is neither loaded nor known is neither visible nor preserved")
    func unknownStoredMember() {
        let stored = ["a", "ghost", "n"]
        let loaded: Set<String> = ["a"]
        let known: Set<String> = ["a", "n"]
        let visible = CollectionRules.visibleMembers(of: stored, loaded: loaded)
        let preserved = CollectionRules.preservedMembers(known: known, loaded: loaded)
        #expect(visible == ["a"])
        #expect(preserved == ["n"])
        #expect(!visible.contains("ghost"))
        #expect(!preserved.contains("ghost"))
        // With no known ids at all nothing is preserved, whatever is stored.
        #expect(CollectionRules.preservedMembers(known: [], loaded: []) == [])
    }
}

// MARK: - AttemptBudget

@Suite
struct LibraryPolicyEdgeAttemptBudgetTests {

    @Test("With a limit of 0 or less every key is exhausted from the start")
    func nonPositiveLimit() {
        for limit in [0, -1, Int.min] {
            let budget = AttemptBudget(limit: limit)
            #expect(budget.isExhausted("never-seen"), "limit \(limit)")
            #expect(budget.attempts("never-seen") == 0, "limit \(limit)")
        }
    }

    @Test("isExhausted is the negation of what the next spend returns")
    func exhaustionPredictsSpend() {
        for limit in -1...4 {
            var budget = AttemptBudget(limit: limit)
            for step in 0..<7 {
                let exhausted = budget.isExhausted("k")
                let before = budget.attempts("k")
                let granted = budget.spend("k")
                #expect(granted == !exhausted, "limit \(limit) step \(step)")
                #expect(budget.attempts("k") == before + (granted ? 1 : 0), "limit \(limit) step \(step)")
                #expect(budget.attempts("k") <= max(limit, 0), "limit \(limit) step \(step)")
            }
        }
    }

    @Test("Equality follows the limit and the attempts granted, not the order or the refusals")
    func equality() {
        var first = AttemptBudget(limit: 3)
        var second = AttemptBudget(limit: 3)
        _ = first.spend("a")
        _ = first.spend("b")
        _ = second.spend("b")
        _ = second.spend("a")
        #expect(first == second)

        _ = first.spend("a")
        #expect(first != second)
        _ = second.spend("a")
        #expect(first == second)

        // A refused request leaves the value as it was.
        _ = first.spend("a")
        let exhausted = first
        let refused = first.spend("a")
        #expect(!refused)
        #expect(first == exhausted)

        #expect(AttemptBudget(limit: 3) != AttemptBudget(limit: 4))
    }

    @Test("Keys are opaque: the empty key and keys that share a prefix have separate budgets")
    func opaqueKeys() {
        var budget = AttemptBudget(limit: 1)
        let empty = budget.spend("")
        let prefix = budget.spend("source-1")
        let longer = budget.spend("source-1|0,0,0,0")
        #expect(empty)
        #expect(prefix)
        #expect(longer)
        let again = budget.spend("")
        #expect(!again)
        #expect(budget.attempts("source-1|0,0,0,0") == 1)
        #expect(budget.attempts("source-1|") == 0)
    }

    @Test("Reset keeps the limit and is a no-op on an unused budget")
    func resetKeepsLimit() {
        var budget = AttemptBudget(limit: 2)
        budget.reset()
        #expect(budget == AttemptBudget(limit: 2))
        _ = budget.spend("k")
        _ = budget.spend("k")
        budget.reset()
        #expect(budget.limit == 2)
        #expect(!budget.isExhausted("k"))
        let first = budget.spend("k")
        let second = budget.spend("k")
        let third = budget.spend("k")
        #expect(first)
        #expect(second)
        #expect(!third)
    }

    @Test("A copy has its own counts")
    func valueSemantics() {
        var original = AttemptBudget(limit: 1)
        var copy = original
        let spent = original.spend("k")
        #expect(spent)
        #expect(copy.attempts("k") == 0)
        let copySpent = copy.spend("k")
        #expect(copySpent)
    }
}

// MARK: - RetryBackoff

@Suite
struct LibraryPolicyEdgeRetryBackoffTests {

    static func appBackoff() -> RetryBackoff { RetryBackoff(base: 30, ceiling: 1800) }

    @Test("delay(afterFailures:) is not clamped below one failure: the formula simply continues")
    func delayBelowOne() {
        let backoff = Self.appBackoff()
        #expect(backoff.delay(afterFailures: 0) == 15)
        #expect(backoff.delay(afterFailures: -1) == 7.5)
    }

    @Test("A wait that lands exactly on the ceiling, and a fractional base")
    func delayExactCeilingAndFraction() {
        let exact = RetryBackoff(base: 1, ceiling: 4)
        #expect(exact.delay(afterFailures: 3) == 4)
        #expect(exact.delay(afterFailures: 4) == 4)
        let fractional = RetryBackoff(base: 0.5, ceiling: 3)
        #expect((1...5).map { fractional.delay(afterFailures: $0) } == [0.5, 1, 2, 3, 3])
    }

    @Test("Every recorded failure schedules now + delay(afterFailures: count) and is what the accessors return")
    func recordedFailureMatchesDelay() {
        var backoff = Self.appBackoff()
        for count in 1...12 {
            let now = edgeAt(Double(count) * 7)
            let recorded = backoff.recordFailure("k", now: now)
            #expect(recorded.count == count)
            #expect(recorded.retryAfter == now.addingTimeInterval(backoff.delay(afterFailures: count)))
            #expect(backoff.failure("k") == recorded)
            #expect(backoff.failureCount("k") == count)
            #expect(backoff.retryTime("k") == recorded.retryAfter)
        }
    }

    @Test("A zero base records the failure but never makes the key wait")
    func zeroBase() {
        var backoff = RetryBackoff(base: 0, ceiling: 1800)
        let recorded = backoff.recordFailure("k", now: edgeT0)
        #expect(recorded == RetryBackoff.Failure(count: 1, retryAfter: edgeT0))
        #expect(!backoff.isWaiting("k", now: edgeT0))
        #expect(!backoff.isEmpty)
        #expect(backoff.failureCount("k") == 1)
    }

    @Test("A clock that moves backwards: the key waits at any earlier time, and a failure recorded earlier pulls the retry time back")
    func clockMovesBackwards() {
        var backoff = Self.appBackoff()
        backoff.recordFailure("k", now: edgeT0)
        #expect(backoff.isWaiting("k", now: edgeAt(-3600)))
        #expect(backoff.isWaiting("k", now: Date.distantPast))
        #expect(!backoff.isWaiting("k", now: Date.distantFuture))

        // Second failure, stamped 100 s before the first: 60 s after that.
        let second = backoff.recordFailure("k", now: edgeAt(-100))
        #expect(second == RetryBackoff.Failure(count: 2, retryAfter: edgeAt(-40)))
        #expect(!backoff.isWaiting("k", now: edgeT0))
    }

    @Test("Success of the only failed key leaves a value equal to a new one")
    func successRestoresEquality() {
        var backoff = Self.appBackoff()
        backoff.recordFailure("k", now: edgeT0)
        #expect(backoff != Self.appBackoff())
        backoff.recordSuccess("k")
        #expect(backoff.isEmpty)
        #expect(backoff == Self.appBackoff())
    }

    @Test("Equality covers the parameters and the recorded failures")
    func equality() {
        #expect(RetryBackoff(base: 30, ceiling: 1800) != RetryBackoff(base: 31, ceiling: 1800))
        #expect(RetryBackoff(base: 30, ceiling: 1800) != RetryBackoff(base: 30, ceiling: 1801))

        var first = Self.appBackoff()
        var second = Self.appBackoff()
        first.recordFailure("k", now: edgeT0)
        second.recordFailure("k", now: edgeT0)
        #expect(first == second)
        second.recordFailure("k", now: edgeT0)
        #expect(first != second)

        // Same count, different retry time.
        var third = Self.appBackoff()
        third.recordFailure("k", now: edgeAt(1))
        #expect(first != third)
    }

    @Test("Failure is a plain value: memberwise init, mutable fields, equality on both")
    func failureValue() {
        var failure = RetryBackoff.Failure(count: 2, retryAfter: edgeT0)
        #expect(failure.count == 2)
        #expect(failure.retryAfter == edgeT0)
        #expect(failure != RetryBackoff.Failure(count: 3, retryAfter: edgeT0))
        #expect(failure != RetryBackoff.Failure(count: 2, retryAfter: edgeAt(1)))
        failure.count = 3
        #expect(failure == RetryBackoff.Failure(count: 3, retryAfter: edgeT0))
    }

    @Test("isWaiting is the same question as RemoteAddGate.isBackingOff on the stored retry time")
    func waitingAgreesWithAddGate() {
        var backoff = Self.appBackoff()
        backoff.recordFailure("once", now: edgeT0)
        backoff.recordFailure("twice", now: edgeT0)
        backoff.recordFailure("twice", now: edgeAt(10))
        backoff.recordFailure("cleared", now: edgeT0)
        backoff.recordSuccess("cleared")

        let offsets: [TimeInterval] = [-1, 0, 29.999, 30, 30.001, 69.999, 70, 70.001, 5_000]
        for key in ["once", "twice", "cleared", "never"] {
            for offset in offsets {
                let now = edgeAt(offset)
                #expect(backoff.isWaiting(key, now: now)
                        == RemoteAddGate.isBackingOff(retryAfter: backoff.retryTime(key), now: now),
                        "\(key) at \(offset)")
            }
        }
        #expect(backoff.retryTime("once") == edgeAt(30))
        #expect(backoff.retryTime("twice") == edgeAt(70))
        #expect(backoff.retryTime("cleared") == nil)
    }
}

// MARK: - CollectionBootstrapGuard

@Suite
struct LibraryPolicyEdgeBootstrapGuardTests {

    enum Operation: CaseIterable, Sendable {
        case storeHadCollections
        case emptyFirstLaunch
        case emptyDuringReset
        case saveSucceeded
        case saveFailed
        case reset
    }

    static func apply(_ operation: Operation, to bootstrap: inout CollectionBootstrapGuard) {
        switch operation {
        case .storeHadCollections:
            bootstrap.storeHadCollections()
        case .emptyFirstLaunch:
            bootstrap.storeWasEmpty(syncEnabled: true, hasLoadedSources: false, sourcesOnDisk: false)
        case .emptyDuringReset:
            bootstrap.storeWasEmpty(syncEnabled: true, hasLoadedSources: false, sourcesOnDisk: true)
        case .saveSucceeded:
            bootstrap.saveFinished(succeeded: true)
        case .saveFailed:
            bootstrap.saveFinished(succeeded: false)
        case .reset:
            bootstrap.reset()
        }
    }

    @Test("The permission is held exactly when the last operation other than a failed save was an empty store that did not look like a reset")
    func permissionFollowsLastDecisiveOperation() {
        var sequences: [[Operation]] = [[]]
        var frontier: [[Operation]] = [[]]
        for _ in 0..<5 {
            var next: [[Operation]] = []
            for sequence in frontier {
                for operation in Operation.allCases {
                    next.append(sequence + [operation])
                }
            }
            sequences += next
            frontier = next
        }
        #expect(sequences.count == 9331)

        var failures: [String] = []
        for sequence in sequences {
            var bootstrap = CollectionBootstrapGuard()
            for operation in sequence {
                Self.apply(operation, to: &bootstrap)
            }
            let decisive = sequence.last(where: { $0 != .saveFailed })
            let expected = decisive == .emptyFirstLaunch
            if bootstrap.allowsInsertIntoEmptyStore != expected {
                failures.append("\(sequence)")
            }
        }
        #expect(failures.isEmpty, "\(failures.prefix(3))")
    }

    @Test("A spent permission is granted again by the next empty-store observation that does not look like a reset")
    func regrantAfterSpend() {
        var bootstrap = CollectionBootstrapGuard()
        bootstrap.storeWasEmpty(syncEnabled: true, hasLoadedSources: false, sourcesOnDisk: false)
        bootstrap.saveFinished(succeeded: true)
        #expect(!bootstrap.allowsInsertIntoEmptyStore)

        let looksLikeReset = bootstrap.storeWasEmpty(syncEnabled: false, hasLoadedSources: false, sourcesOnDisk: true)
        #expect(!looksLikeReset)
        #expect(bootstrap.allowsInsertIntoEmptyStore)
    }

    @Test("A granted guard differs from a new one; a copy is independent")
    func equalityAndCopies() {
        var granted = CollectionBootstrapGuard()
        granted.storeWasEmpty(syncEnabled: false, hasLoadedSources: false, sourcesOnDisk: false)
        #expect(granted != CollectionBootstrapGuard())

        var copy = granted
        copy.saveFinished(succeeded: true)
        #expect(granted.allowsInsertIntoEmptyStore)
        #expect(!copy.allowsInsertIntoEmptyStore)
    }

    @Test("An observation that looks like a reset stays shut through storeHadCollections, saves and reset")
    func resetObservationStaysShut() {
        var bootstrap = CollectionBootstrapGuard()
        let looksLikeReset = bootstrap.storeWasEmpty(syncEnabled: true, hasLoadedSources: false, sourcesOnDisk: true)
        #expect(looksLikeReset)
        for operation in [Operation.saveSucceeded, .saveFailed, .storeHadCollections, .reset, .emptyDuringReset] {
            Self.apply(operation, to: &bootstrap)
            #expect(!bootstrap.allowsInsertIntoEmptyStore, "\(operation)")
        }
    }
}

// MARK: - RemoteAddGate

@Suite
struct LibraryPolicyEdgeRemoteAddGateTests {

    @Test("A local decision goes on to the fetch question exactly when nothing usable is, or will be left, on disk")
    func considersFetchMatchesLocalState() {
        for folderExists in [false, true] {
            for complete in [false, true] {
                for abandoned in [false, true] {
                    let decision = RemoteAddGate.local(
                        folderExists: folderExists, isComplete: complete, isAbandoned: abandoned
                    )
                    let expected = !folderExists || (!complete && abandoned)
                    #expect(decision.considersFetch == expected,
                            "exists=\(folderExists) complete=\(complete) abandoned=\(abandoned)")
                    // Leftovers are only ever cleared from a folder that exists.
                    if decision == .clearLeftoversThenConsiderFetch {
                        #expect(folderExists && !complete && abandoned)
                    }
                }
            }
        }
    }

    @Test("isBackingOff at the ends of time")
    func backingOffExtremes() {
        #expect(RemoteAddGate.isBackingOff(retryAfter: Date.distantFuture, now: edgeT0))
        #expect(!RemoteAddGate.isBackingOff(retryAfter: Date.distantPast, now: edgeT0))
        #expect(!RemoteAddGate.isBackingOff(retryAfter: nil, now: Date.distantPast))
        #expect(!RemoteAddGate.isBackingOff(retryAfter: nil, now: Date.distantFuture))
        #expect(!RemoteAddGate.isBackingOff(retryAfter: Date.distantFuture, now: Date.distantFuture))
    }

    @Test("Fetch gate driven by a RetryBackoff: blocked until the retry time, open at it, open at once after a success")
    func fetchWithBackoffState() {
        var backoff = RetryBackoff(base: 30, ceiling: 1800)
        func decide(at now: Date, inFlight: Bool = false, recoverable: Bool = true) -> RemoteAddGate.FetchDecision {
            RemoteAddGate.fetch(
                isRecoverableFromCloud: recoverable,
                transferInFlight: inFlight,
                backingOff: backoff.isWaiting("source", now: now)
            )
        }

        #expect(decide(at: edgeT0) == .fetch)

        backoff.recordFailure("source", now: edgeT0)
        #expect(decide(at: edgeT0) == .backingOff)
        #expect(decide(at: edgeAt(29.999)) == .backingOff)
        #expect(decide(at: edgeAt(30)) == .fetch)
        // The earlier guards win over the backoff.
        #expect(decide(at: edgeAt(1), inFlight: true) == .transferInFlight)
        #expect(decide(at: edgeAt(1), inFlight: true, recoverable: false) == .notUploadedYet)
        #expect(decide(at: edgeAt(1), recoverable: false) == .notUploadedYet)

        // Second failure at the retry time: 60 s from then.
        backoff.recordFailure("source", now: edgeAt(30))
        #expect(decide(at: edgeAt(89.999)) == .backingOff)
        #expect(decide(at: edgeAt(90)) == .fetch)

        backoff.recordFailure("source", now: edgeAt(90))
        backoff.recordSuccess("source")
        #expect(decide(at: edgeAt(90)) == .fetch)
    }

    @Test("The decision cases are distinct values")
    func decisionsAreDistinct() {
        let local: [RemoteAddGate.LocalDecision] = [.loadLocal, .clearLeftoversThenConsiderFetch, .considerFetch, .skip]
        for (i, a) in local.enumerated() {
            for (j, b) in local.enumerated() {
                #expect((a == b) == (i == j))
            }
        }
        let fetch: [RemoteAddGate.FetchDecision] = [.fetch, .notUploadedYet, .transferInFlight, .backingOff]
        for (i, a) in fetch.enumerated() {
            for (j, b) in fetch.enumerated() {
                #expect((a == b) == (i == j))
            }
        }
    }
}

// MARK: - SingleFlightGate

@Suite
struct LibraryPolicyEdgeSingleFlightGateTests {

    enum Operation: CaseIterable, Sendable {
        case begin, finish, reset
    }

    @Test("Over every short sequence: a pending mark never outlives the running flag, and each result follows from the flags before the call")
    func invariantsOverAllSequences() {
        var sequences: [[Operation]] = [[]]
        var frontier: [[Operation]] = [[]]
        for _ in 0..<7 {
            var next: [[Operation]] = []
            for sequence in frontier {
                for operation in Operation.allCases {
                    next.append(sequence + [operation])
                }
            }
            sequences += next
            frontier = next
        }
        #expect(sequences.count == 3280)

        var failures: [String] = []
        for sequence in sequences {
            var gate = SingleFlightGate()
            for (index, operation) in sequence.enumerated() {
                let wasRunning = gate.isRunning
                let wasPending = gate.hasPendingRerun
                var consistent: Bool
                switch operation {
                case .begin:
                    let granted = gate.begin()
                    consistent = granted == !wasRunning
                        && gate.isRunning
                        && gate.hasPendingRerun == (wasRunning || wasPending)
                case .finish:
                    let followUp = gate.finish()
                    consistent = followUp == wasPending
                        && !gate.isRunning
                        && !gate.hasPendingRerun
                case .reset:
                    gate.reset()
                    consistent = gate == SingleFlightGate()
                }
                // Idle with a pending mark is never observable.
                consistent = consistent && (gate.isRunning || !gate.hasPendingRerun)
                if !consistent {
                    failures.append("\(sequence) at step \(index)")
                    break
                }
            }
        }
        #expect(failures.isEmpty, "\(failures.prefix(3))")
    }

    @Test("A follow-up that the caller does not start is not offered again")
    func followUpOfferedOnce() {
        var gate = SingleFlightGate()
        let first = gate.begin()
        let during = gate.begin()
        let followUp = gate.finish()
        #expect(first)
        #expect(!during)
        #expect(followUp)
        // The mark was cleared by the finish that reported it.
        let again = gate.finish()
        #expect(!again)
        #expect(gate == SingleFlightGate())
    }

    @Test("A trigger that slips in between finish() and the follow-up's begin() takes the pass; the follow-up's own begin() is then coalesced, not lost")
    func triggerBetweenFinishAndFollowUp() {
        var gate = SingleFlightGate()
        let first = gate.begin()
        let during = gate.begin()
        let followUp = gate.finish()
        #expect(first)
        #expect(!during)
        #expect(followUp)

        let outsider = gate.begin()
        #expect(outsider)
        let followUpBegin = gate.begin()
        #expect(!followUpBegin)
        #expect(gate.hasPendingRerun)

        let afterOutsider = gate.finish()
        #expect(afterOutsider)
        let last = gate.begin()
        #expect(last)
        let done = gate.finish()
        #expect(!done)
        #expect(gate == SingleFlightGate())
    }

    @Test("A copy of a running gate is independent of the original")
    func valueSemantics() {
        var original = SingleFlightGate()
        let started = original.begin()
        #expect(started)
        var copy = original
        let noted = original.begin()
        #expect(!noted)
        #expect(original.hasPendingRerun)
        #expect(!copy.hasPendingRerun)
        let copyFollowUp = copy.finish()
        #expect(!copyFollowUp)
        #expect(original.isRunning)
    }
}

// MARK: - RemoteDeletePolicy

@Suite
struct LibraryPolicyEdgeRemoteDeletePolicyTests {

    /// Everything the policy reads about one id.
    struct IDState: Sendable {
        var loaded: Bool
        var hasRow: Bool
        var wasPending: Bool
        var recoverable: Bool
        /// 0: never verified; 1: verified for an import older than the
        /// current one; 2: for the current one; 3: for a later one.
        var verified: Int

        static let all: [IDState] = {
            var states: [IDState] = []
            for loaded in [false, true] {
                for hasRow in [false, true] {
                    for wasPending in [false, true] {
                        for recoverable in [false, true] {
                            for verified in 0...3 {
                                states.append(IDState(loaded: loaded, hasRow: hasRow, wasPending: wasPending,
                                                      recoverable: recoverable, verified: verified))
                            }
                        }
                    }
                }
            }
            return states
        }()

        var isMissing: Bool { loaded && !hasRow }
    }

    static let now = edgeAt(100)
    static let importEnd = edgeAt(50)
    static let firstSeen = edgeAt(10)
    static let verifiedTimes: [Int: Date] = [1: edgeAt(40), 2: edgeAt(50), 3: edgeAt(60)]

    @Test("The evaluation of two ids matches the documented rules for every combination of inputs")
    func exhaustiveRules() {
        #expect(IDState.all.count == 64)
        var failures: [String] = []
        var evaluated = 0

        for a in IDState.all {
            for b in IDState.all {
                let states: [(id: String, state: IDState)] = [(id: "a", state: a), (id: "b", state: b)]
                var loaded: Set<String> = []
                var rows: Set<String> = []
                var previous: [String: Date] = [:]
                var recoverable: Set<String> = []
                var verified: [String: Date] = [:]
                for (id, state) in states {
                    if state.loaded { loaded.insert(id) }
                    if state.hasRow { rows.insert(id) }
                    if state.wasPending { previous[id] = Self.firstSeen }
                    if state.recoverable { recoverable.insert(id) }
                    if let time = Self.verifiedTimes[state.verified] { verified[id] = time }
                }
                let anyMissing = a.isMissing || b.isMissing

                for hasImport in [false, true] {
                    for reset in [false, true] {
                        var expected = RemoteDeleteEvaluation()
                        expected.heldForReset = reset && anyMissing
                        for (id, state) in states {
                            if state.isMissing {
                                expected.pending[id] = state.wasPending ? Self.firstSeen : Self.now
                            } else if state.wasPending {
                                expected.reappeared.insert(id)
                            }
                            guard state.isMissing, !expected.heldForReset else { continue }
                            if !state.recoverable {
                                expected.unrecoverable.insert(id)
                            } else if hasImport, state.verified == 0 || state.verified == 1 {
                                expected.candidates.insert(id)
                            }
                        }

                        let actual = RemoteDeletePolicy.evaluate(
                            loadedIds: loaded,
                            metadataIds: rows,
                            previousPending: previous,
                            recoverableFromCloud: recoverable,
                            lastSuccessfulImportEnd: hasImport ? Self.importEnd : nil,
                            resetSuspected: reset,
                            lastVerifiedAfter: verified,
                            now: Self.now
                        )
                        evaluated += 1
                        if actual != expected {
                            failures.append("a=\(a) b=\(b) import=\(hasImport) reset=\(reset): \(actual)")
                        }
                    }
                }
            }
        }
        #expect(evaluated == 16_384)
        #expect(failures.isEmpty, "\(failures.count) mismatches, first: \(failures.prefix(2))")
    }

    @Test("A source is nominated only when it is loaded, has no row, is recoverable, an import has completed and no reset is suspected")
    func nominationNeedsEveryCondition() {
        func candidates(loaded: Bool = true, hasRow: Bool = false, recoverable: Bool = true,
                        importEnd: Date? = Self.importEnd, reset: Bool = false) -> Set<String> {
            RemoteDeletePolicy.evaluate(
                loadedIds: loaded ? ["a"] : [],
                metadataIds: hasRow ? ["a"] : [],
                previousPending: [:],
                recoverableFromCloud: recoverable ? ["a"] : [],
                lastSuccessfulImportEnd: importEnd,
                resetSuspected: reset,
                lastVerifiedAfter: [:],
                now: Self.now
            ).candidates
        }
        #expect(candidates() == ["a"])
        #expect(candidates(loaded: false).isEmpty)
        #expect(candidates(hasRow: true).isEmpty)
        #expect(candidates(recoverable: false).isEmpty)
        #expect(candidates(importEnd: nil).isEmpty)
        #expect(candidates(reset: true).isEmpty)
    }

    @Test("Re-verification boundary: an import that ended at, or before, the verified one does not nominate; any later one does")
    func verificationBoundary() {
        func candidates(importEnd: Date) -> Set<String> {
            RemoteDeletePolicy.evaluate(
                loadedIds: ["a"], metadataIds: [], previousPending: ["a": Self.firstSeen],
                recoverableFromCloud: ["a"], lastSuccessfulImportEnd: importEnd,
                resetSuspected: false, lastVerifiedAfter: ["a": edgeAt(50)], now: Self.now
            ).candidates
        }
        #expect(candidates(importEnd: edgeAt(49.999)).isEmpty)
        #expect(candidates(importEnd: edgeAt(50)).isEmpty)
        #expect(candidates(importEnd: edgeAt(50.001)) == ["a"])
        #expect(candidates(importEnd: Date.distantFuture) == ["a"])
    }

    @Test("A held evaluation still reports the rows that came back and keeps first-seen times")
    func heldStillReportsReappeared() {
        let e = RemoteDeletePolicy.evaluate(
            loadedIds: ["a", "b", "c"],
            metadataIds: ["a"],
            previousPending: ["a": edgeAt(-5), "b": edgeAt(-5)],
            recoverableFromCloud: ["b"],
            lastSuccessfulImportEnd: Self.importEnd,
            resetSuspected: true,
            lastVerifiedAfter: [:],
            now: Self.now
        )
        #expect(e.heldForReset)
        #expect(e.reappeared == ["a"])
        #expect(e.pending == ["b": edgeAt(-5), "c": Self.now])
        #expect(e.candidates.isEmpty)
        #expect(e.unrecoverable.isEmpty)
    }

    @Test("Verification records and recoverability of sources that are not missing are ignored")
    func irrelevantInputsIgnored() {
        let e = RemoteDeletePolicy.evaluate(
            loadedIds: ["a", "b"],
            metadataIds: ["b"],
            previousPending: [:],
            recoverableFromCloud: ["a", "b", "ghost"],
            lastSuccessfulImportEnd: Self.importEnd,
            resetSuspected: false,
            lastVerifiedAfter: ["b": Date.distantFuture, "ghost": Date.distantFuture],
            now: Self.now
        )
        #expect(e == RemoteDeleteEvaluation(pending: ["a": Self.now], candidates: ["a"]))
    }

    @Test("An empty evaluation is the default value")
    func defaultValue() {
        let e = RemoteDeleteEvaluation()
        #expect(e.pending.isEmpty)
        #expect(e.candidates.isEmpty)
        #expect(e.reappeared.isEmpty)
        #expect(e.unrecoverable.isEmpty)
        #expect(!e.heldForReset)
        #expect(e != RemoteDeleteEvaluation(heldForReset: true))
    }
}

// MARK: - RemoteDeleteTracker

@Suite
struct LibraryPolicyEdgeRemoteDeleteTrackerTests {

    /// A pass where, unless said otherwise, every loaded source is
    /// recoverable, an import has completed and no reset is suspected.
    static func pass(
        _ tracker: inout RemoteDeleteTracker,
        loaded: Set<String>,
        known: Set<String> = [],
        recoverable: Set<String>? = nil,
        importEnd: Date? = edgeAt(-1),
        reset: Bool = false,
        now: Date = edgeT0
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

    @Test("A present answer without willVerify records nothing, so the same import asks again")
    func presentWithoutWillVerify() {
        var tracker = RemoteDeleteTracker()
        let first = Self.pass(&tracker, loaded: ["a"])
        #expect(first.toVerify == ["a"])
        let verdict = tracker.resolve("a", .present)
        #expect(verdict == .keep)
        #expect(tracker.verifiedAfter.isEmpty)

        let second = Self.pass(&tracker, loaded: ["a"], now: edgeAt(1))
        #expect(second.toVerify == ["a"])
        #expect(second.importEnd == edgeAt(-1))
        #expect(second.newlyPending.isEmpty)
    }

    @Test("A confirmed delete that the caller did not apply starts over: pending again from now, verified again for the same import")
    func confirmedButStillLoaded() {
        var tracker = RemoteDeleteTracker()
        let first = Self.pass(&tracker, loaded: ["a"])
        #expect(first.toVerify == ["a"])
        tracker.willVerify("a", importEnd: edgeAt(-1))
        let verdict = tracker.resolve("a", .absent)
        #expect(verdict == .applyDelete)

        let second = Self.pass(&tracker, loaded: ["a"], now: edgeAt(5))
        #expect(second.reappeared.isEmpty)
        #expect(second.newlyPending == ["a": edgeAt(5)])
        #expect(second.pendingCount == 1)
        #expect(second.toVerify == ["a"])
        #expect(second.importEnd == edgeAt(-1))
    }

    @Test("Re-verification boundary: only an import that ended after the verified one asks again")
    func verificationBoundary() {
        var tracker = RemoteDeleteTracker()
        let first = Self.pass(&tracker, loaded: ["a"], importEnd: edgeAt(10), now: edgeAt(11))
        #expect(first.importEnd == edgeAt(10))
        tracker.willVerify("a", importEnd: edgeAt(10))
        let verdict = tracker.resolve("a", .present)
        #expect(verdict == .keep)

        let same = Self.pass(&tracker, loaded: ["a"], importEnd: edgeAt(10), now: edgeAt(12))
        #expect(same.toVerify.isEmpty)
        #expect(same.importEnd == nil)

        let older = Self.pass(&tracker, loaded: ["a"], importEnd: edgeAt(9), now: edgeAt(13))
        #expect(older.toVerify.isEmpty)

        let none = Self.pass(&tracker, loaded: ["a"], importEnd: nil, now: edgeAt(14))
        #expect(none.toVerify.isEmpty)
        #expect(tracker.verifiedAfter == ["a": edgeAt(10)])

        let newer = Self.pass(&tracker, loaded: ["a"], importEnd: edgeAt(10.001), now: edgeAt(15))
        #expect(newer.toVerify == ["a"])
        #expect(newer.importEnd == edgeAt(10.001))
        #expect(tracker.pending == ["a": edgeAt(11)], "first-seen time is unchanged throughout")
    }

    @Test("A held pass keeps the verification and the report of sources that are still missing")
    func heldPassKeepsBookkeeping() {
        var tracker = RemoteDeleteTracker()
        let first = Self.pass(&tracker, loaded: ["a", "u"], recoverable: ["a"])
        #expect(first.toVerify == ["a"])
        #expect(first.newlyReportedUnrecoverable == ["u"])
        tracker.willVerify("a", importEnd: edgeAt(-1))
        let verdict = tracker.resolve("a", .present)
        #expect(verdict == .keep)

        let held = Self.pass(&tracker, loaded: ["a", "u"], recoverable: ["a"], reset: true, now: edgeAt(5))
        #expect(held.heldForReset)
        #expect(held.reappeared.isEmpty)
        #expect(held.newlyPending.isEmpty)
        #expect(held.pendingCount == 2)
        #expect(held.toVerify.isEmpty)
        #expect(held.importEnd == nil)
        #expect(held.newlyReportedUnrecoverable.isEmpty)
        #expect(tracker.pending == ["a": edgeT0, "u": edgeT0])
        #expect(tracker.verifiedAfter == ["a": edgeAt(-1)])
        #expect(tracker.reportedUnrecoverable == ["u"])

        // The latch clears without a newer import: nothing is asked again.
        let sameImport = Self.pass(&tracker, loaded: ["a", "u"], recoverable: ["a"], now: edgeAt(6))
        #expect(!sameImport.heldForReset)
        #expect(sameImport.toVerify.isEmpty)
        #expect(sameImport.newlyReportedUnrecoverable.isEmpty)

        // A newer import: "a" is asked about once more, "u" is not reported twice.
        let newerImport = Self.pass(&tracker, loaded: ["a", "u"], recoverable: ["a"],
                                    importEnd: edgeAt(20), now: edgeAt(21))
        #expect(newerImport.toVerify == ["a"])
        #expect(newerImport.importEnd == edgeAt(20))
        #expect(newerImport.newlyReportedUnrecoverable.isEmpty)
    }

    @Test("A missing source whose status turns recoverable is verified, and stays marked as reported while it is missing")
    func unrecoverableTurnsRecoverable() {
        var tracker = RemoteDeleteTracker()
        let first = Self.pass(&tracker, loaded: ["x"], recoverable: [])
        #expect(first.newlyReportedUnrecoverable == ["x"])
        #expect(first.toVerify.isEmpty)

        let second = Self.pass(&tracker, loaded: ["x"], recoverable: ["x"], now: edgeAt(1))
        #expect(second.newlyReportedUnrecoverable.isEmpty)
        #expect(second.toVerify == ["x"])
        #expect(tracker.reportedUnrecoverable == ["x"])

        // Back to not recoverable: already reported, so not reported again.
        let third = Self.pass(&tracker, loaded: ["x"], recoverable: [], now: edgeAt(2))
        #expect(third.newlyReportedUnrecoverable.isEmpty)
        #expect(third.toVerify.isEmpty)
    }

    @Test("A confirmed delete does not clear the unrecoverable report; only a reappearance or reset does")
    func reportSurvivesConfirmedDelete() {
        var tracker = RemoteDeleteTracker()
        _ = Self.pass(&tracker, loaded: ["x"], recoverable: [])
        let nominated = Self.pass(&tracker, loaded: ["x"], recoverable: ["x"], now: edgeAt(1))
        #expect(nominated.toVerify == ["x"])
        tracker.willVerify("x", importEnd: edgeAt(-1))
        let verdict = tracker.resolve("x", .absent)
        #expect(verdict == .applyDelete)
        #expect(tracker.pending.isEmpty)
        #expect(tracker.reportedUnrecoverable == ["x"])

        // The source is unloaded: it was no longer pending, so it does not
        // count as reappeared and the report is not dropped.
        let unloaded = Self.pass(&tracker, loaded: [], now: edgeAt(2))
        #expect(unloaded == RemoteDeleteTracker.Pass())
        #expect(tracker.reportedUnrecoverable == ["x"])

        // The same id is loaded again later and goes missing, unrecoverable:
        // pending anew, but not reported a second time.
        let again = Self.pass(&tracker, loaded: ["x"], recoverable: [], now: edgeAt(3))
        #expect(again.newlyPending == ["x": edgeAt(3)])
        #expect(again.newlyReportedUnrecoverable.isEmpty)

        tracker.reset()
        let afterReset = Self.pass(&tracker, loaded: ["x"], recoverable: [], now: edgeAt(4))
        #expect(afterReset.newlyReportedUnrecoverable == ["x"])
    }

    @Test("willVerify after a reset leaves a verification behind that suppresses the next nomination for that import")
    func willVerifyAfterReset() {
        var tracker = RemoteDeleteTracker()
        let first = Self.pass(&tracker, loaded: ["a", "b"])
        #expect(first.toVerify == ["a", "b"])
        tracker.willVerify("a", importEnd: edgeAt(-1))

        // All state is discarded while the check for "a" is in flight; the
        // caller's loop then carries on with "b".
        tracker.reset()
        let verdictA = tracker.resolve("a", .present)
        #expect(verdictA == .keep)
        tracker.willVerify("b", importEnd: edgeAt(-1))
        let verdictB = tracker.resolve("b", .present)
        #expect(verdictB == .keep)
        #expect(tracker.pending.isEmpty)
        #expect(tracker.verifiedAfter == ["b": edgeAt(-1)])

        let second = Self.pass(&tracker, loaded: ["a", "b"], now: edgeAt(5))
        #expect(second.newlyPending == ["a": edgeAt(5), "b": edgeAt(5)])
        #expect(second.toVerify == ["a"])

        let third = Self.pass(&tracker, loaded: ["a", "b"], importEnd: edgeAt(20), now: edgeAt(21))
        #expect(third.toVerify == ["a", "b"])
    }

    @Test("An answer for one source leaves the bookkeeping of the others alone")
    func answersAreIndependent() {
        var tracker = RemoteDeleteTracker()
        _ = Self.pass(&tracker, loaded: ["a", "b", "c"])
        for id in ["a", "b", "c"] {
            tracker.willVerify(id, importEnd: edgeAt(-1))
        }
        let absent = tracker.resolve("a", .absent)
        #expect(absent == .applyDelete)
        #expect(tracker.pending == ["b": edgeT0, "c": edgeT0])
        #expect(tracker.verifiedAfter == ["b": edgeAt(-1), "c": edgeAt(-1)])

        let unknown = tracker.resolve("b", .unknown)
        #expect(unknown == .retryNextPass)
        #expect(tracker.pending == ["b": edgeT0, "c": edgeT0])
        #expect(tracker.verifiedAfter == ["c": edgeAt(-1)])

        // Repeating the absent answer is harmless.
        let repeated = tracker.resolve("a", .absent)
        #expect(repeated == .applyDelete)
        #expect(tracker.pending == ["b": edgeT0, "c": edgeT0])
    }

    @Test("Ids to verify are ordered as strings: digits, then capitals, then lower case")
    func verifyOrderIsStringOrder() {
        var tracker = RemoteDeleteTracker()
        let p = Self.pass(&tracker, loaded: ["a", "B", "Z", "1", "z", "10", "9"])
        #expect(p.toVerify == ["1", "10", "9", "B", "Z", "a", "z"])
    }

    @Test("Recoverable ids and rows of sources that are not loaded change nothing")
    func unloadedIdsIgnored() {
        var tracker = RemoteDeleteTracker()
        let p = Self.pass(&tracker, loaded: [], known: ["row-only"], recoverable: ["ghost"])
        #expect(p == RemoteDeleteTracker.Pass())
        #expect(tracker.pending.isEmpty)
        #expect(tracker.verifiedAfter.isEmpty)
        #expect(tracker.reportedUnrecoverable.isEmpty)
    }

    @Test("A new tracker and an empty Pass hold nothing")
    func initialValues() {
        let tracker = RemoteDeleteTracker()
        #expect(tracker.pending.isEmpty)
        #expect(tracker.verifiedAfter.isEmpty)
        #expect(tracker.reportedUnrecoverable.isEmpty)

        let p = RemoteDeleteTracker.Pass()
        #expect(p.reappeared.isEmpty)
        #expect(p.newlyPending.isEmpty)
        #expect(!p.heldForReset)
        #expect(p.pendingCount == 0)
        #expect(p.newlyReportedUnrecoverable.isEmpty)
        #expect(p.toVerify.isEmpty)
        #expect(p.importEnd == nil)
    }

    @Test("Over a generated history every pass keeps its documented shape and nothing is deleted without an absent answer")
    func generatedHistoryInvariants() {
        let ids = ["a", "b", "c", "d"]
        var generator = EdgeLCG(seed: 0x5EED_ED6E)
        var tracker = RemoteDeleteTracker()
        var importEnd: Date? = nil
        var failures: [String] = []
        var deletes = 0
        var verifications = 0
        var heldPasses = 0

        for step in 0..<3_000 {
            let now = edgeAt(Double(step))
            let loaded = generator.subset(of: ids)
            let known = generator.subset(of: ids)
            let recoverable = generator.subset(of: ids)
            if generator.below(4) == 0 { importEnd = now.addingTimeInterval(-0.5) }
            let reset = generator.below(5) == 0
            let previousPending = tracker.pending
            let missing = loaded.subtracting(known)

            let pass = tracker.beginPass(
                loaded: loaded, known: known, recoverableFromCloud: recoverable,
                lastSuccessfulImportEnd: importEnd, resetSuspected: reset, now: now
            )
            if pass.heldForReset { heldPasses += 1 }

            var consistent = Set(tracker.pending.keys) == missing
                && pass.pendingCount == tracker.pending.count
                && pass.reappeared == Set(previousPending.keys).subtracting(missing)
                && Set(pass.newlyPending.keys) == missing.subtracting(previousPending.keys)
                && pass.newlyPending.values.allSatisfy { $0 == now }
                && pass.heldForReset == (reset && !missing.isEmpty)
                && (pass.importEnd == nil) == pass.toVerify.isEmpty
                && pass.toVerify == pass.toVerify.sorted()
                && Set(pass.toVerify).isSubset(of: missing.intersection(recoverable))
                && pass.newlyReportedUnrecoverable.isSubset(of: missing.subtracting(recoverable))
                && Set(tracker.verifiedAfter.keys).isSubset(of: missing)
            if pass.heldForReset {
                consistent = consistent && pass.toVerify.isEmpty && pass.newlyReportedUnrecoverable.isEmpty
            }
            if !pass.toVerify.isEmpty {
                consistent = consistent && pass.importEnd == importEnd && importEnd != nil
            }
            for id in missing {
                consistent = consistent && tracker.pending[id] == (previousPending[id] ?? now)
            }
            if !consistent {
                failures.append("step \(step): \(pass)")
            }

            guard let passImportEnd = pass.importEnd else { continue }
            for id in pass.toVerify {
                verifications += 1
                tracker.willVerify(id, importEnd: passImportEnd)
                let answer: Bool? = [true, false, nil][generator.below(3)]
                let verdict = tracker.resolve(id, RemoteExistence(answer))
                if verdict == .applyDelete { deletes += 1 }
                let expected: RemoteDeleteTracker.Verdict =
                    answer == false ? .applyDelete : (answer == true ? .keep : .retryNextPass)
                let stillPending = tracker.pending[id] != nil
                let stillVerified = tracker.verifiedAfter[id] != nil
                if verdict != expected
                    || stillPending != (answer != false)
                    || stillVerified != (answer == true) {
                    failures.append("step \(step) id \(id) answer \(String(describing: answer)): \(verdict)")
                }
            }
        }

        #expect(failures.isEmpty, "\(failures.count) failures, first: \(failures.prefix(2))")
        // The history exercised every kind of pass.
        #expect(verifications > 100)
        #expect(deletes > 10)
        #expect(heldPasses > 10)
    }
}
