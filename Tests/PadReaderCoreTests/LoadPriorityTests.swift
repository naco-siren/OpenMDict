import Testing
import Foundation
@testable import PadReaderCore

/// An element with an id that need not be unique: `serial` tells two
/// elements with the same id apart, as object identity does in an app.
private struct Item: Equatable, Sendable, CustomStringConvertible {
    let id: String
    let serial: Int

    init(_ id: String, _ serial: Int = 0) {
        self.id = id
        self.serial = serial
    }

    var description: String { "\(id)#\(serial)" }
}

// MARK: - Reference implementation

/// A transcription of the app code this type replaces:
/// `Apps/iOS/OpenMDict-iOS/OpenMDict-iOS/Services/DictionaryService.swift`
/// lines 920-1005, with the service's stored state and the three count /
/// metadata services replaced by plain values.
private struct Reference {
    /// The service's array of every source (original: `allDictionaries`).
    var allItems: [Item]
    /// Member ids of the default collection; `nil` when there is none
    /// (original: `defaultGroup?.dictionaryIds`).
    var defaultGroupIds: [String]?
    /// Original: `BookmarkCountService.shared.allDictBookmarkCounts()`.
    var bookmarks: [String: Int64]
    /// Original: `LookupCountService.shared.allDictLookupCounts()`.
    var lookups: [String: Int64]
    /// Original: `DictMetadataService.shared.loadAll()` keyed by id, reduced
    /// to its `totalSizeKB`.
    var sizeKB: [String: Int64]

    // Lines 922-927.
    private enum LoadOrder: Int {
        case byGroupOrder      = 0
        case auto              = 1
        case smallestFirst     = 2
        case byUsageFrequency  = 3
    }

    // Lines 931-933.
    static func tier(_ count: Int) -> Int {
        count <= 0 ? 0 : Int(log(Double(count) + 1) / log(5.0))
    }

    // Lines 937-973. `raw` stands for the stored setting read on line 938.
    func sortedLoadSequence(raw: Int) -> [Item] {
        let order = LoadOrder(rawValue: raw) ?? .auto              // 939
        let defaultIds = defaultGroupIds ?? []                     // 940

        switch order {
        case .byGroupOrder:                                        // 943-948
            return allItems.sorted { a, b in
                let ai = defaultIds.firstIndex(of: a.id) ?? Int.max
                let bi = defaultIds.firstIndex(of: b.id) ?? Int.max
                return ai < bi
            }

        case .auto:                                                // 950-959
            let topId = defaultIds.first
            let rest = allItems.filter { $0.id != topId }
            let sorted = sortByEngagementThenOrder(rest, defaultIds: defaultIds, itemCount: allItems.count)
            if let topItem = allItems.first(where: { $0.id == topId }) {
                return [topItem] + sorted
            }
            return sorted

        case .byUsageFrequency:                                    // 961-963
            return sortByEngagementThenOrder(allItems, defaultIds: defaultIds, itemCount: allItems.count)

        case .smallestFirst:                                       // 965-971
            let metadataMap = sizeKB
            return allItems.sorted { a, b in
                (metadataMap[a.id] ?? 0) < (metadataMap[b.id] ?? 0)
            }
        }
    }

    // Lines 977-1005.
    private func sortByEngagementThenOrder(_ items: [Item], defaultIds: [String], itemCount: Int) -> [Item] {
        let bookmarks = self.bookmarks                             // 978
        let lookups = self.lookups                                 // 979
        let metadataMap = sizeKB                                   // 980-982

        return items.sorted { a, b in                              // 984
            let bkA = Self.tier(Int(bookmarks[a.id] ?? 0))         // 986
            let bkB = Self.tier(Int(bookmarks[b.id] ?? 0))
            if bkA != bkB { return bkA > bkB }                     // 988

            let lkA = Self.tier(Int(lookups[a.id] ?? 0))           // 991
            let lkB = Self.tier(Int(lookups[b.id] ?? 0))
            if lkA != lkB { return lkA > lkB }                     // 993

            let oA = defaultIds.firstIndex(of: a.id) ?? itemCount  // 996
            let oB = defaultIds.firstIndex(of: b.id) ?? itemCount
            if oA != oB { return oA < oB }                         // 998

            let sA = metadataMap[a.id] ?? 0                        // 1001
            let sB = metadataMap[b.id] ?? 0
            return sA < sB                                         // 1003
        }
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

    /// A value in `0..<bound`; `bound` must be positive.
    mutating func below(_ bound: Int) -> Int {
        Int(next() % UInt64(bound))
    }

    mutating func pick<T>(_ values: [T]) -> T {
        values[below(values.count)]
    }
}

// MARK: - Tests

@Suite
struct LoadPriorityTests {

    private static func order(
        _ items: [Item],
        by strategy: LoadPriority.Strategy,
        defaultOrder: [String] = [],
        bookmarks: [String: Int64] = [:],
        lookups: [String: Int64] = [:],
        sizes: [String: Int64] = [:]
    ) -> [Item] {
        LoadPriority.order(
            items, by: strategy, id: \.id, defaultOrder: defaultOrder,
            bookmarkCounts: bookmarks, lookupCounts: lookups, sizes: sizes
        )
    }

    private static func ids(_ items: [Item]) -> [String] { items.map(\.id) }

    // MARK: Strategy

    @Test("Raw values are a stored setting and stay fixed")
    func rawValues() {
        #expect(LoadPriority.Strategy.collectionOrder.rawValue == 0)
        #expect(LoadPriority.Strategy.automatic.rawValue == 1)
        #expect(LoadPriority.Strategy.smallestFirst.rawValue == 2)
        #expect(LoadPriority.Strategy.usage.rawValue == 3)
        #expect(LoadPriority.Strategy.allCases.count == 4)
    }

    @Test("A stored value that names no strategy selects automatic",
          arguments: [
            (0, LoadPriority.Strategy.collectionOrder),
            (1, .automatic),
            (2, .smallestFirst),
            (3, .usage),
            (-1, .automatic),
            (4, .automatic),
            (Int.max, .automatic),
          ])
    func storedValue(raw: Int, expected: LoadPriority.Strategy) {
        #expect(LoadPriority.Strategy(storedValue: raw) == expected)
    }

    @Test("Each strategy declares the inputs it reads",
          arguments: [
            (LoadPriority.Strategy.collectionOrder, false, false),
            (.automatic, true, true),
            (.smallestFirst, false, true),
            (.usage, true, true),
          ])
    func declaredInputs(strategy: LoadPriority.Strategy, engagement: Bool, sizes: Bool) {
        #expect(LoadPriority.needsEngagement(strategy) == engagement)
        #expect(LoadPriority.needsSizes(strategy) == sizes)
    }

    @Test("Inputs a strategy does not declare have no effect on its result")
    func undeclaredInputsAreIgnored() {
        let items = [Item("a"), Item("b"), Item("c"), Item("d")]
        let defaultOrder = ["c", "a"]
        let bookmarks: [String: Int64] = ["d": 500, "b": 30]
        let lookups: [String: Int64] = ["a": 900]
        let sizes: [String: Int64] = ["a": 9, "b": 1, "c": 5, "d": 3]

        for strategy in LoadPriority.Strategy.allCases {
            let full = Self.order(items, by: strategy, defaultOrder: defaultOrder,
                                  bookmarks: bookmarks, lookups: lookups, sizes: sizes)
            let reduced = Self.order(
                items, by: strategy, defaultOrder: defaultOrder,
                bookmarks: LoadPriority.needsEngagement(strategy) ? bookmarks : [:],
                lookups: LoadPriority.needsEngagement(strategy) ? lookups : [:],
                sizes: LoadPriority.needsSizes(strategy) ? sizes : [:]
            )
            #expect(full == reduced, "\(strategy)")
        }
    }

    // MARK: Tier

    @Test("Tiers are base-5 logarithmic buckets",
          arguments: [
            (Int.min, 0), (-5, 0), (0, 0), (1, 0), (3, 0),
            (4, 1), (5, 1), (23, 1),
            (24, 2), (25, 2), (123, 2),
            (124, 3), (125, 3), (623, 3),
            (624, 4),
          ])
    func tier(count: Int, expected: Int) {
        #expect(LoadPriority.tier(count) == expected)
    }

    @Test("Tiers never decrease as the count grows")
    func tierIsMonotonic() {
        var previous = 0
        for count in 0...4000 {
            let tier = LoadPriority.tier(count)
            #expect(tier >= previous)
            #expect(tier == Reference.tier(count))
            previous = tier
        }
    }

    // MARK: Collection order

    @Test("Collection order follows the default collection; unlisted ids go last in their given order")
    func collectionOrder() {
        let items = [Item("x"), Item("b"), Item("y"), Item("a"), Item("c")]
        let result = Self.order(items, by: .collectionOrder, defaultOrder: ["a", "b", "c"],
                                bookmarks: ["x": 1000], lookups: ["y": 1000], sizes: ["c": 1])
        #expect(Self.ids(result) == ["a", "b", "c", "x", "y"])
    }

    @Test("Collection order with no default collection keeps the given order")
    func collectionOrderWithoutCollection() {
        let items = [Item("c"), Item("a"), Item("b")]
        #expect(Self.order(items, by: .collectionOrder) == items)
    }

    @Test("Collection order uses the first position of an id listed twice and keeps elements sharing an id together")
    func collectionOrderDuplicates() {
        let items = [Item("b", 1), Item("a", 1), Item("b", 2), Item("a", 2)]
        let result = Self.order(items, by: .collectionOrder, defaultOrder: ["a", "b", "a"])
        #expect(result == [Item("a", 1), Item("a", 2), Item("b", 1), Item("b", 2)])
    }

    // MARK: Smallest first

    @Test("Smallest first sorts by size, treats a missing size as 0 and keeps ties in the given order")
    func smallestFirst() {
        let items = [Item("big"), Item("unknown"), Item("small"), Item("tie1"), Item("tie2"), Item("zero")]
        let sizes: [String: Int64] = ["big": 900, "small": 10, "tie1": 50, "tie2": 50, "zero": 0]
        let result = Self.order(items, by: .smallestFirst, defaultOrder: ["big"],
                                bookmarks: ["big": 1000], lookups: ["big": 1000], sizes: sizes)
        #expect(Self.ids(result) == ["unknown", "zero", "small", "tie1", "tie2", "big"])
    }

    @Test("Smallest first puts a negative size ahead of a missing one")
    func smallestFirstNegative() {
        let items = [Item("unknown"), Item("negative")]
        let result = Self.order(items, by: .smallestFirst, sizes: ["negative": -1])
        #expect(Self.ids(result) == ["negative", "unknown"])
    }

    // MARK: Usage

    @Test("Usage: a higher bookmark tier wins over everything else")
    func usageBookmarkTierFirst() {
        let items = [Item("first"), Item("looked"), Item("marked")]
        let result = Self.order(items, by: .usage, defaultOrder: ["first", "looked", "marked"],
                                bookmarks: ["marked": 4], lookups: ["looked": 100_000],
                                sizes: ["marked": 999])
        #expect(Self.ids(result) == ["marked", "looked", "first"])
    }

    @Test("Usage: within a bookmark tier the lookup tier decides")
    func usageLookupTierSecond() {
        let items = [Item("a"), Item("b"), Item("c")]
        // 1 and 3 bookmarks are both tier 0; 24 lookups is tier 2, 4 is tier 1.
        let result = Self.order(items, by: .usage, defaultOrder: ["a", "b", "c"],
                                bookmarks: ["a": 3, "b": 1], lookups: ["b": 4, "c": 24])
        #expect(Self.ids(result) == ["c", "b", "a"])
    }

    @Test("Usage: counts inside one tier do not reorder; the collection position decides")
    func usagePositionThird() {
        let items = [Item("c"), Item("b"), Item("a")]
        let result = Self.order(items, by: .usage, defaultOrder: ["a", "b", "c"],
                                bookmarks: ["c": 3, "b": 2, "a": 0], lookups: ["c": 23, "b": 4, "a": 5],
                                sizes: ["a": 900, "b": 5, "c": 1])
        #expect(Self.ids(result) == ["a", "b", "c"])
    }

    @Test("Usage: unlisted ids take the position items.count and are split by size, then by given order")
    func usageSizeLast() {
        let items = [Item("big"), Item("listed"), Item("small"), Item("unknown"), Item("same")]
        let result = Self.order(items, by: .usage, defaultOrder: ["listed"],
                                sizes: ["big": 500, "small": 20, "same": 20, "listed": 9000])
        #expect(Self.ids(result) == ["listed", "unknown", "small", "same", "big"])
    }

    @Test("Usage: an id listed at a position beyond items.count sorts after unlisted ids")
    func usageListedBeyondCount() {
        // The default collection can name ids that are not among the items,
        // which pushes a listed id's position past the fallback position.
        let items = [Item("unlisted"), Item("late")]
        let defaultOrder = ["p", "q", "r", "late"]
        let result = Self.order(items, by: .usage, defaultOrder: defaultOrder,
                                sizes: ["unlisted": 900, "late": 1])
        #expect(Self.ids(result) == ["unlisted", "late"])

        // At exactly items.count the two tie on position and size decides.
        let tied = Self.order(items, by: .usage, defaultOrder: ["p", "q", "late"],
                              sizes: ["unlisted": 900, "late": 1])
        #expect(Self.ids(tied) == ["late", "unlisted"])
    }

    @Test("Usage: zero and negative counts are the same tier as a missing count")
    func usageNonPositiveCounts() {
        let items = [Item("c"), Item("b"), Item("a")]
        let result = Self.order(items, by: .usage, defaultOrder: ["a", "b", "c"],
                                bookmarks: ["b": -40, "c": 0], lookups: ["a": -1, "c": 3])
        #expect(Self.ids(result) == ["a", "b", "c"])
    }

    @Test("Usage: with no engagement and no collection, order is by size")
    func usageColdStart() {
        let items = [Item("c"), Item("a"), Item("b")]
        let result = Self.order(items, by: .usage, sizes: ["a": 3, "b": 2, "c": 1])
        #expect(Self.ids(result) == ["c", "b", "a"])
    }

    @Test("Usage keeps elements that share an id, in their given order")
    func usageDuplicates() {
        let items = [Item("a", 1), Item("b", 1), Item("a", 2)]
        let result = Self.order(items, by: .usage, defaultOrder: ["b"], bookmarks: ["a": 10])
        #expect(result == [Item("a", 1), Item("a", 2), Item("b", 1)])
    }

    // MARK: Automatic

    @Test("Automatic: the head of the default collection is first whatever its engagement")
    func automaticHeadFirst() {
        let items = [Item("busy"), Item("head"), Item("other")]
        let result = Self.order(items, by: .automatic, defaultOrder: ["head", "other", "busy"],
                                bookmarks: ["busy": 5000], lookups: ["other": 5000],
                                sizes: ["head": 99_999])
        #expect(Self.ids(result) == ["head", "busy", "other"])

        let usage = Self.order(items, by: .usage, defaultOrder: ["head", "other", "busy"],
                               bookmarks: ["busy": 5000], lookups: ["other": 5000],
                               sizes: ["head": 99_999])
        #expect(Self.ids(usage) == ["busy", "other", "head"])
    }

    @Test("Automatic: without a default collection it is the same as usage")
    func automaticWithoutCollection() {
        let items = [Item("a"), Item("b"), Item("c")]
        let bookmarks: [String: Int64] = ["c": 30]
        let lookups: [String: Int64] = ["b": 30]
        let automatic = Self.order(items, by: .automatic, bookmarks: bookmarks, lookups: lookups)
        let usage = Self.order(items, by: .usage, bookmarks: bookmarks, lookups: lookups)
        #expect(automatic == usage)
        #expect(Self.ids(automatic) == ["c", "b", "a"])
    }

    @Test("Automatic: a head that is not among the items is ignored")
    func automaticHeadAbsent() {
        let items = [Item("a"), Item("b")]
        let result = Self.order(items, by: .automatic, defaultOrder: ["gone", "b", "a"])
        #expect(Self.ids(result) == ["b", "a"])
    }

    @Test("Automatic: only the first element with the head id is kept")
    func automaticHeadDuplicates() {
        let items = [Item("a", 1), Item("head", 1), Item("b", 1), Item("head", 2), Item("b", 2)]
        let result = Self.order(items, by: .automatic, defaultOrder: ["head", "b"])
        #expect(result == [Item("head", 1), Item("b", 1), Item("b", 2), Item("a", 1)])
    }

    @Test("Automatic: the fallback position counts every item, the head included")
    func automaticFallbackPosition() {
        // Three items, so an unlisted id sits at position 3 and ties with
        // "late" (listed at 3); size then decides. Counting only the two
        // non-head items would put "unlisted" at 2, ahead of "late".
        let items = [Item("unlisted"), Item("head"), Item("late")]
        let result = Self.order(items, by: .automatic, defaultOrder: ["head", "p", "q", "late"],
                                sizes: ["unlisted": 900, "late": 1])
        #expect(Self.ids(result) == ["head", "late", "unlisted"])
    }

    // MARK: Edges

    @Test("No items give no items", arguments: LoadPriority.Strategy.allCases)
    func empty(strategy: LoadPriority.Strategy) {
        let result = Self.order([], by: strategy, defaultOrder: ["a"], bookmarks: ["a": 9],
                                lookups: ["a": 9], sizes: ["a": 9])
        #expect(result.isEmpty)
    }

    @Test("A single item comes back as is", arguments: LoadPriority.Strategy.allCases)
    func single(strategy: LoadPriority.Strategy) {
        #expect(Self.order([Item("a")], by: strategy, defaultOrder: ["a"]) == [Item("a")])
        #expect(Self.order([Item("a")], by: strategy) == [Item("a")])
    }

    @Test("The element type is free: ids can be sorted directly")
    func genericElement() {
        let result = LoadPriority.order(
            ["b", "a", "c"], by: .collectionOrder, id: { $0 }, defaultOrder: ["a", "b"],
            bookmarkCounts: [:], lookupCounts: [:], sizes: [:]
        )
        #expect(result == ["a", "b", "c"])
    }

    // MARK: Differential

    @Test("Matches a transcription of the original load-order code on generated inputs")
    func differential() {
        var generator = Generator(seed: 0x5EED_10AD)
        let pool = (0..<12).map { "s\($0)" }
        // Values around every tier boundary, plus absent-like and extreme ones.
        let counts: [Int64] = [-7, 0, 0, 1, 3, 4, 5, 23, 24, 25, 123, 124, 125, 623, 624, 4000, 1_000_000]
        let sizes: [Int64] = [-1, 0, 0, 1, 2, 2, 3, 10, 10, 500, 20_000]
        let rawValues = [-1, 0, 1, 2, 3, 4, 99]

        var compared = 0
        for round in 0..<400 {
            // Ids are drawn with replacement, so some rounds hold duplicates.
            let poolSize = 1 + generator.below(pool.count)
            let itemCount = generator.below(11)
            let items = (0..<itemCount).map { Item(pool[generator.below(poolSize)], $0) }

            // No default collection, an empty one, or one that may list ids
            // that are not among the items and may repeat an id.
            let defaultGroupIds: [String]?
            switch generator.below(8) {
            case 0: defaultGroupIds = nil
            case 1: defaultGroupIds = []
            default:
                let length = 1 + generator.below(14)
                defaultGroupIds = (0..<length).map { _ in generator.pick(pool) }
            }

            var bookmarks: [String: Int64] = [:]
            var lookups: [String: Int64] = [:]
            var sizeKB: [String: Int64] = [:]
            for id in pool {
                if generator.below(3) != 0 { bookmarks[id] = generator.pick(counts) }
                if generator.below(3) != 0 { lookups[id] = generator.pick(counts) }
                if generator.below(4) != 0 { sizeKB[id] = generator.pick(sizes) }
            }

            let reference = Reference(
                allItems: items, defaultGroupIds: defaultGroupIds,
                bookmarks: bookmarks, lookups: lookups, sizeKB: sizeKB
            )

            for raw in rawValues {
                let expected = reference.sortedLoadSequence(raw: raw)
                let strategy = LoadPriority.Strategy(storedValue: raw)
                let actual = LoadPriority.order(
                    items, by: strategy, id: \.id, defaultOrder: defaultGroupIds ?? [],
                    bookmarkCounts: bookmarks, lookupCounts: lookups, sizes: sizeKB
                )
                #expect(actual == expected,
                        "round \(round), raw \(raw): items \(items), default \(String(describing: defaultGroupIds))")

                // Passing only the inputs the strategy declares gives the
                // same answer, so an app may skip computing the others.
                let lean = LoadPriority.order(
                    items, by: strategy, id: \.id, defaultOrder: defaultGroupIds ?? [],
                    bookmarkCounts: LoadPriority.needsEngagement(strategy) ? bookmarks : [:],
                    lookupCounts: LoadPriority.needsEngagement(strategy) ? lookups : [:],
                    sizes: LoadPriority.needsSizes(strategy) ? sizeKB : [:]
                )
                #expect(lean == expected, "round \(round), raw \(raw) (declared inputs only)")
                compared += 1
            }
        }
        #expect(compared == 400 * rawValues.count)
    }
}
