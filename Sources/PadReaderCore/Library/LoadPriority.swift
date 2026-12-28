//
//  LoadPriority.swift
//  PadReaderCore
//
//  Decides in which order an app opens its content sources at launch.
//
//  Why: opening a source (parsing its index, mapping its files) takes time,
//  and a library can hold dozens of them. Whatever is opened first becomes
//  usable first, so the order should follow what the reader is most likely
//  to need: the source at the head of the default collection, then the ones
//  with the most bookmarks and lookups, then the remaining ones in the
//  order the reader arranged them, cheaper ones before expensive ones.
//
//  Engagement is compared in coarse logarithmic tiers rather than by raw
//  count, so that a handful of extra lookups does not reshuffle the launch
//  order from one day to the next: a source has to be used roughly five
//  times as much to move ahead.
//
//  The ordering only affects loading. It never changes the order in which
//  sources are displayed or searched; the caller keeps its own array as is.
//

import Foundation

public enum LoadPriority {

    /// How the load order is chosen. The raw values are stored as a user
    /// setting and must never be renumbered.
    public enum Strategy: Int, Sendable, CaseIterable {
        /// The order of the default collection; sources outside it last.
        case collectionOrder = 0
        /// The head of the default collection first, the rest by engagement.
        case automatic = 1
        /// Ascending size; sources of unknown size first.
        case smallestFirst = 2
        /// By engagement only, with no guaranteed first source.
        case usage = 3

        /// The strategy for a stored setting value. A value that names no
        /// strategy selects `.automatic`.
        public init(storedValue: Int) {
            self = Strategy(rawValue: storedValue) ?? .automatic
        }
    }

    /// Whether `order` reads `bookmarkCounts` and `lookupCounts` for this
    /// strategy. When `false` the caller can pass empty maps and skip
    /// computing them.
    public static func needsEngagement(_ strategy: Strategy) -> Bool {
        switch strategy {
        case .automatic, .usage: return true
        case .collectionOrder, .smallestFirst: return false
        }
    }

    /// Whether `order` reads `sizes` for this strategy. When `false` the
    /// caller can pass an empty map and skip computing it.
    public static func needsSizes(_ strategy: Strategy) -> Bool {
        switch strategy {
        case .automatic, .usage, .smallestFirst: return true
        case .collectionOrder: return false
        }
    }

    /// Logarithmic (base 5) bucket of an engagement count. Roughly a
    /// fivefold difference is needed to reach the next tier:
    /// 0…3 → 0, 4…23 → 1, 24…123 → 2, 124… → 3, and so on. Zero and
    /// negative counts are tier 0.
    public static func tier(_ count: Int) -> Int {
        count <= 0 ? 0 : Int(log(Double(count) + 1) / log(5.0))
    }

    /// Returns `items` in the order they should be loaded.
    ///
    /// The elements themselves are sorted, with a stable sort, so elements
    /// that compare equal — including several elements that share one id —
    /// keep their relative order from `items`.
    ///
    /// - `.collectionOrder`: ascending position in `defaultOrder`; an id
    ///   that is not in `defaultOrder` sorts after every id that is.
    /// - `.usage`: bookmark tier descending, then lookup tier descending,
    ///   then position in `defaultOrder` ascending, then size ascending.
    ///   An id that is not in `defaultOrder` takes the position
    ///   `items.count`. Missing counts and missing sizes are 0.
    /// - `.automatic`: the first element whose id is `defaultOrder.first`
    ///   comes first; every other element with a different id follows in
    ///   `.usage` order (positions still fall back to `items.count`).
    ///   Further elements sharing the head id are left out. When
    ///   `defaultOrder` is empty or its head is not among `items`, this is
    ///   the same as `.usage`.
    /// - `.smallestFirst`: ascending size; a missing size is 0.
    ///
    /// - Parameters:
    ///   - items: Every source the caller is about to load.
    ///   - strategy: The rule to apply.
    ///   - id: The id of an element, as used by the other parameters.
    ///   - defaultOrder: Member ids of the default collection, in order.
    ///     Empty when there is no default collection.
    ///   - bookmarkCounts: Bookmarks per id. Read only when
    ///     `needsEngagement(strategy)`.
    ///   - lookupCounts: Lookups per id. Read only when
    ///     `needsEngagement(strategy)`.
    ///   - sizes: Size per id, in any one unit. Read only when
    ///     `needsSizes(strategy)`.
    public static func order<Element>(
        _ items: [Element],
        by strategy: Strategy,
        id: (Element) -> String,
        defaultOrder: [String],
        bookmarkCounts: [String: Int64],
        lookupCounts: [String: Int64],
        sizes: [String: Int64]
    ) -> [Element] {
        switch strategy {
        case .collectionOrder:
            return items.sorted { a, b in
                let ai = defaultOrder.firstIndex(of: id(a)) ?? Int.max
                let bi = defaultOrder.firstIndex(of: id(b)) ?? Int.max
                return ai < bi
            }

        case .automatic:
            let topId = defaultOrder.first
            let rest = items.filter { id($0) != topId }
            let sorted = sortedByEngagement(
                rest, id: id, defaultOrder: defaultOrder, missingPosition: items.count,
                bookmarkCounts: bookmarkCounts, lookupCounts: lookupCounts, sizes: sizes
            )
            if let top = items.first(where: { id($0) == topId }) {
                return [top] + sorted
            }
            return sorted

        case .usage:
            return sortedByEngagement(
                items, id: id, defaultOrder: defaultOrder, missingPosition: items.count,
                bookmarkCounts: bookmarkCounts, lookupCounts: lookupCounts, sizes: sizes
            )

        case .smallestFirst:
            return items.sorted { a, b in
                (sizes[id(a)] ?? 0) < (sizes[id(b)] ?? 0)
            }
        }
    }

    /// Bookmark tier descending → lookup tier descending → position
    /// ascending → size ascending. With no engagement at all this is the
    /// reader's own arrangement, cheaper sources first among the unplaced.
    private static func sortedByEngagement<Element>(
        _ items: [Element],
        id: (Element) -> String,
        defaultOrder: [String],
        missingPosition: Int,
        bookmarkCounts: [String: Int64],
        lookupCounts: [String: Int64],
        sizes: [String: Int64]
    ) -> [Element] {
        items.sorted { a, b in
            let bookmarksA = tier(Int(bookmarkCounts[id(a)] ?? 0))
            let bookmarksB = tier(Int(bookmarkCounts[id(b)] ?? 0))
            if bookmarksA != bookmarksB { return bookmarksA > bookmarksB }

            let lookupsA = tier(Int(lookupCounts[id(a)] ?? 0))
            let lookupsB = tier(Int(lookupCounts[id(b)] ?? 0))
            if lookupsA != lookupsB { return lookupsA > lookupsB }

            let positionA = defaultOrder.firstIndex(of: id(a)) ?? missingPosition
            let positionB = defaultOrder.firstIndex(of: id(b)) ?? missingPosition
            if positionA != positionB { return positionA < positionB }

            let sizeA = sizes[id(a)] ?? 0
            let sizeB = sizes[id(b)] ?? 0
            return sizeA < sizeB
        }
    }
}
