import Testing
import Foundation
@testable import PadReaderCore

// MARK: - Reference implementation

/// A transcription of the app code this type replaces:
/// `Apps/iOS/OpenMDict-iOS/OpenMDict-iOS/Screens/Detail/DetailContainerViewController.swift`
/// lines 356-361 and 815-820 (the two blocks are identical, statement for
/// statement) and lines 702-703, with the view controller's stored state
/// replaced by plain values.
private struct Reference {
    /// Stands for the controller's `articles` array. Only its `count` is
    /// read by the transcribed lines, and the removal itself (lines 352 and
    /// 809) has already happened when they run, so the count is all that is
    /// kept; this also lets the sweep pass indices no real array would give.
    struct Articles {
        var count: Int
        var removedFromTail = 0

        // Stands for `Array.removeLast(_:)` on line 704.
        mutating func removeLast(_ k: Int) {
            count -= k
            removedFromTail += k
        }
    }

    var articles: Articles
    var currentCompactIndex: Int
    /// Original: the stored capacity setting.
    var articlesCapacityLimit: Int = 0

    /// Which arm of the `if` on lines 356-360 / 815-819 ran, and whether
    /// line 361 / 820 raised the value. Coverage bookkeeping only.
    private(set) var tookBelow = false
    private(set) var tookSame = false
    private(set) var tookNeither = false
    private(set) var raisedToZero = false

    /// Lines 815-820 (`closeArticle`, compact branch); lines 356-361 (page
    /// moved to another scene) read the same. `index` is the position found
    /// on line 808 / 351, and `articles` has already lost that element.
    mutating func adjustCompactIndex(index: Int) {
        if index < currentCompactIndex {                                        // 815 / 356
            currentCompactIndex -= 1                                            // 816 / 357
            tookBelow = true
        } else if index == currentCompactIndex {                                // 817 / 358
            currentCompactIndex = min(currentCompactIndex, articles.count - 1)  // 818 / 359
            tookSame = true
        } else {
            tookNeither = true
        }                                                                       // 819 / 360
        if currentCompactIndex < 0 { raisedToZero = true }
        currentCompactIndex = max(0, currentCompactIndex)                       // 820 / 361
    }

    /// Lines 701-706 (`trimToCapacity`) without the log on line 705.
    /// Returns the number of elements taken off the tail: `excess` when the
    /// guard passes, 0 on the early return.
    mutating func trimToCapacity() -> Int {
        guard articles.count > articlesCapacityLimit else { return 0 }          // 702
        let excess = articles.count - articlesCapacityLimit                     // 703
        articles.removeLast(excess)                                             // 704
        return excess
    }
}

// MARK: - Deterministic generator

/// Linear congruential generator (Knuth's MMIX constants), fixed seed.
private struct Generator {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state >> 33
    }

    /// A value in `range`.
    mutating func within(_ range: ClosedRange<Int>) -> Int {
        range.lowerBound + Int(next() % UInt64(range.upperBound - range.lowerBound + 1))
    }
}

// MARK: - Tests

@Suite
struct OpenPageIndexTests {

    /// What each compared case exercised.
    private struct Coverage {
        var comparisons = 0
        var below = 0
        var same = 0
        var sameClamped = 0
        var sameKept = 0
        var neither = 0
        var raisedToZero = 0
        var emptied = 0
        var outOfRange = 0
    }

    /// Runs the transcription and the framework rule on one case and
    /// records which branch it took.
    private static func compare(
        removed: Int, current: Int, remainingCount: Int, into coverage: inout Coverage
    ) -> (expected: Int, actual: Int) {
        var reference = Reference(
            articles: .init(count: remainingCount), currentCompactIndex: current
        )
        reference.adjustCompactIndex(index: removed)
        let actual = OpenPageIndex.afterRemoving(
            at: removed, current: current, remainingCount: remainingCount
        )

        coverage.comparisons += 1
        if reference.tookBelow { coverage.below += 1 }
        if reference.tookSame {
            coverage.same += 1
            if current > remainingCount - 1 { coverage.sameClamped += 1 } else { coverage.sameKept += 1 }
        }
        if reference.tookNeither { coverage.neither += 1 }
        if reference.raisedToZero { coverage.raisedToZero += 1 }
        if remainingCount == 0 { coverage.emptied += 1 }
        // Before the removal there were `remainingCount + 1` pages.
        if removed < 0 || removed > remainingCount || current < 0 || current > remainingCount {
            coverage.outOfRange += 1
        }
        return (reference.currentCompactIndex, actual)
    }

    private static func expectEveryBranch(_ coverage: Coverage) {
        #expect(coverage.below > 0)
        #expect(coverage.same > 0)
        #expect(coverage.sameClamped > 0)
        #expect(coverage.sameKept > 0)
        #expect(coverage.neither > 0)
        #expect(coverage.raisedToZero > 0)
        #expect(coverage.emptied > 0)
        #expect(coverage.outOfRange > 0)
    }

    // MARK: afterRemoving — differential

    @Test("afterRemoving matches the original on every small case, in and out of range")
    func afterRemovingExhaustive() {
        var coverage = Coverage()
        for remainingCount in 0...6 {
            for removed in -1...7 {
                for current in -2...8 {
                    let result = Self.compare(
                        removed: removed, current: current,
                        remainingCount: remainingCount, into: &coverage
                    )
                    #expect(
                        result.actual == result.expected,
                        "removed \(removed), current \(current), remaining \(remainingCount)"
                    )
                }
            }
        }
        #expect(coverage.comparisons == 7 * 9 * 11)
        Self.expectEveryBranch(coverage)
    }

    @Test("afterRemoving matches the original on seeded wide-range cases")
    func afterRemovingSeeded() {
        var generator = Generator(seed: 0x09E2_7A6E_1DE5)
        var coverage = Coverage()
        for round in 0..<20_000 {
            let remainingCount = generator.within(-3...400)
            // Every fourth round aims at the current page itself, which a
            // uniform draw would hit too rarely.
            let current = generator.within(-50...450)
            let removed = round % 4 == 0 ? current : generator.within(-50...450)
            let result = Self.compare(
                removed: removed, current: current,
                remainingCount: remainingCount, into: &coverage
            )
            #expect(
                result.actual == result.expected,
                "removed \(removed), current \(current), remaining \(remainingCount)"
            )
        }
        #expect(coverage.comparisons == 20_000)
        Self.expectEveryBranch(coverage)
    }

    // MARK: afterRemoving — against a real list

    @Test("After a valid removal the reader stays on the same page, or on the one that took its place")
    func afterRemovingKeepsThePage() {
        var checked = 0
        var stayed = 0
        var replaced = 0
        for count in 1...7 {
            for current in 0..<count {
                for removed in 0..<count {
                    let before = Array(0..<count)
                    var after = before
                    after.remove(at: removed)
                    let index = OpenPageIndex.afterRemoving(
                        at: removed, current: current, remainingCount: after.count
                    )
                    checked += 1
                    if after.isEmpty {
                        #expect(index == 0)
                    } else if removed != current {
                        #expect(after[index] == before[current])
                        stayed += 1
                    } else {
                        // The following page, or the new last one.
                        #expect(index == min(current, after.count - 1))
                        #expect(after.indices.contains(index))
                        replaced += 1
                    }
                }
            }
        }
        #expect(checked == (1...7).reduce(0) { $0 + $1 * $1 })
        #expect(stayed > 0)
        #expect(replaced > 0)
    }

    // MARK: afterRemoving — edges

    @Test("Removing the only page gives 0")
    func removingTheOnlyPage() {
        #expect(OpenPageIndex.afterRemoving(at: 0, current: 0, remainingCount: 0) == 0)
    }

    @Test("Removing a page above the current one leaves the index alone")
    func removingAbove() {
        #expect(OpenPageIndex.afterRemoving(at: 4, current: 2, remainingCount: 4) == 2)
        #expect(OpenPageIndex.afterRemoving(at: 1, current: 0, remainingCount: 1) == 0)
    }

    @Test("Removing a page below the current one lowers the index by one")
    func removingBelow() {
        #expect(OpenPageIndex.afterRemoving(at: 0, current: 2, remainingCount: 4) == 1)
        #expect(OpenPageIndex.afterRemoving(at: 1, current: 2, remainingCount: 4) == 1)
        #expect(OpenPageIndex.afterRemoving(at: 0, current: 1, remainingCount: 1) == 0)
    }

    @Test("Removing the current page keeps the index, or moves to the new last page")
    func removingTheCurrentPage() {
        // A page follows: it slides into the same index.
        #expect(OpenPageIndex.afterRemoving(at: 2, current: 2, remainingCount: 4) == 2)
        #expect(OpenPageIndex.afterRemoving(at: 0, current: 0, remainingCount: 3) == 0)
        // It was the last page: the new last page.
        #expect(OpenPageIndex.afterRemoving(at: 4, current: 4, remainingCount: 4) == 3)
        #expect(OpenPageIndex.afterRemoving(at: 1, current: 1, remainingCount: 1) == 0)
    }

    @Test("A negative current index comes back as 0")
    func negativeCurrent() {
        #expect(OpenPageIndex.afterRemoving(at: 3, current: -1, remainingCount: 5) == 0)
        #expect(OpenPageIndex.afterRemoving(at: -1, current: -1, remainingCount: 5) == 0)
        #expect(OpenPageIndex.afterRemoving(at: -5, current: -2, remainingCount: 5) == 0)
    }

    @Test("A current index beyond the end is only pulled in when it is the removed index")
    func currentBeyondTheEnd() {
        // Not range checked: shifted or left as is, still beyond the end.
        #expect(OpenPageIndex.afterRemoving(at: 0, current: 9, remainingCount: 3) == 8)
        #expect(OpenPageIndex.afterRemoving(at: 12, current: 9, remainingCount: 3) == 9)
        // The removed index equals it: clamped to the last page.
        #expect(OpenPageIndex.afterRemoving(at: 9, current: 9, remainingCount: 3) == 2)
    }

    @Test("A negative remaining count cannot push the result below 0")
    func negativeRemainingCount() {
        #expect(OpenPageIndex.afterRemoving(at: 2, current: 2, remainingCount: -4) == 0)
    }

    // MARK: excess — differential

    @Test("excess matches the original on every small count and a spread of limits")
    func excessExhaustive() {
        var comparisons = 0
        var fits = 0
        var exact = 0
        var over = 0
        for limit in [-1, 0, 5, 10, 15, 20, 30, 40, 60] {
            for count in 0...70 {
                var reference = Reference(
                    articles: .init(count: count), currentCompactIndex: 0,
                    articlesCapacityLimit: limit
                )
                let expected = reference.trimToCapacity()
                let actual = OpenPageIndex.excess(count: count, limit: limit)
                #expect(actual == expected, "count \(count), limit \(limit)")
                // What the original took off the tail is what it reported.
                #expect(reference.articles.removedFromTail == actual)
                #expect(reference.articles.count == count - actual)

                comparisons += 1
                if count > limit { over += 1 } else if count == limit { exact += 1 } else { fits += 1 }
            }
        }
        #expect(comparisons == 9 * 71)
        #expect(fits > 0)
        #expect(exact > 0)
        #expect(over > 0)
    }

    @Test("excess matches the original on seeded wide-range cases")
    func excessSeeded() {
        var generator = Generator(seed: 0x7A11_0F_FACE)
        var comparisons = 0
        var fits = 0
        var over = 0
        for _ in 0..<5_000 {
            let count = generator.within(0...5_000)
            let limit = generator.within(-10...5_000)
            var reference = Reference(
                articles: .init(count: count), currentCompactIndex: 0,
                articlesCapacityLimit: limit
            )
            let expected = reference.trimToCapacity()
            let actual = OpenPageIndex.excess(count: count, limit: limit)
            #expect(actual == expected, "count \(count), limit \(limit)")
            comparisons += 1
            if count > limit { over += 1 } else { fits += 1 }
        }
        #expect(comparisons == 5_000)
        #expect(fits > 0)
        #expect(over > 0)
    }

    // MARK: excess — edges

    @Test("excess is positive exactly when the count is over the limit")
    func excessSign() {
        // The caller may test `excess > 0` in place of `count > limit`.
        for limit in -3...12 {
            for count in 0...15 {
                #expect((OpenPageIndex.excess(count: count, limit: limit) > 0) == (count > limit))
            }
        }
    }

    @Test("excess edge values")
    func excessEdges() {
        #expect(OpenPageIndex.excess(count: 0, limit: 0) == 0)
        #expect(OpenPageIndex.excess(count: 10, limit: 10) == 0)
        #expect(OpenPageIndex.excess(count: 9, limit: 10) == 0)
        #expect(OpenPageIndex.excess(count: 11, limit: 10) == 1)
        #expect(OpenPageIndex.excess(count: 70, limit: 5) == 65)
        // A limit of zero empties the list.
        #expect(OpenPageIndex.excess(count: 7, limit: 0) == 7)
        // Not range checked: a negative limit asks for more than there is.
        #expect(OpenPageIndex.excess(count: 7, limit: -1) == 8)
        #expect(OpenPageIndex.excess(count: 0, limit: -1) == 1)
    }
}
