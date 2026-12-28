//
//  ScopeCycle.swift
//  PadReaderCore
//
//  Where "previous scope" and "next scope" lead from the scope the user
//  searches in.
//
//  A reader searches in one collection or in one source. Two commands step
//  through the neighbours of that scope: from a collection to the
//  collection before or after it in the library's list, from a source to
//  the source before or after it among the members of the first collection
//  that has it. Both ends wrap around.
//
//  The answer is a place in the list the caller passed, not an id, so the
//  caller selects exactly the element it listed there. When the current
//  scope cannot be found in the list, the answer is to fall back; what to
//  fall back to (the scope a reader starts in) is the caller's to know.
//

import Foundation

public enum ScopeCycle {

    public enum Direction: Equatable, Sendable {
        case previous
        case next
    }

    /// Where a step leads.
    public struct Step: Equatable, Sendable {

        public enum Kind: Equatable, Sendable {
            /// Nowhere: the scope stays as it is.
            case stay
            /// To the collection at `collectionIndex`.
            case collection
            /// To the source at `sourceIndex` among the members of the
            /// collection at `collectionIndex`.
            case source
            /// To the scope a reader starts in.
            case fallback
        }

        public let kind: Kind
        /// An index into the collections the step was asked for; 0 for
        /// `.stay` and `.fallback`.
        public let collectionIndex: Int
        /// An index into `sourceIDs` of the collection at
        /// `collectionIndex`; 0 unless the kind is `.source`.
        public let sourceIndex: Int

        static var stay: Step { Step(kind: .stay, collectionIndex: 0, sourceIndex: 0) }
        static var fallback: Step { Step(kind: .fallback, collectionIndex: 0, sourceIndex: 0) }
    }

    /// The step from `current` in `direction`.
    ///
    /// - No collections: `.stay`, whatever the scope.
    /// - In a collection: the collection before or after the first one in
    ///   the list with that id, wrapping around. A list of one leads back
    ///   to that one. An id the list does not have: `.fallback`.
    /// - In a source: the member before or after it in the first
    ///   collection that has it, wrapping around; the first place counts
    ///   when a collection names the source twice. A collection of one
    ///   member leads back to that member. A source no collection has:
    ///   `.fallback`.
    /// - No scope: `.fallback`.
    ///
    /// - Parameters:
    ///   - current: The scope the user searches in, if any.
    ///   - direction: Which neighbour.
    ///   - collections: The library's collections in the order the user
    ///     sees them, each with its members in their order. Only ids and
    ///     `sourceIDs` are read.
    public static func step(
        from current: LookupScope?,
        _ direction: Direction,
        in collections: [SourceCollection]
    ) -> Step {
        guard !collections.isEmpty else { return .stay }
        switch current {
        case .collection(let id)?:
            guard let index = collections.firstIndex(where: { $0.id == id }) else { return .fallback }
            return Step(
                kind: .collection,
                collectionIndex: neighbour(of: index, direction, count: collections.count),
                sourceIndex: 0)
        case .source(let id)?:
            guard let collectionIndex = collections.firstIndex(where: { $0.sourceIDs.contains(id) }),
                  let index = collections[collectionIndex].sourceIDs.firstIndex(of: id) else { return .fallback }
            return Step(
                kind: .source,
                collectionIndex: collectionIndex,
                sourceIndex: neighbour(of: index, direction, count: collections[collectionIndex].sourceIDs.count))
        case nil:
            return .fallback
        }
    }

    /// The index before or after `index` among `count`, wrapping around.
    private static func neighbour(of index: Int, _ direction: Direction, count: Int) -> Int {
        switch direction {
        case .previous: return (index - 1 + count) % count
        case .next: return (index + 1 + count) % count
        }
    }
}
