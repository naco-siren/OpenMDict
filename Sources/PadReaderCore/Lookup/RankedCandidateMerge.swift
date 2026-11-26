//
//  RankedCandidateMerge.swift
//  PadReaderCore
//
//  Collects scored texts from several sources, keeps one per lowercased
//  text, and returns them ranked.
//
//  Why: when a query finds nothing, every open source is asked for the
//  texts closest to it, each with a score (lower is closer). The sources
//  overlap heavily and differ in capitalisation, so the answers have to be
//  merged before they are shown: one row per text once lowercased, the
//  closest first, and never a text the reader is already looking at in the
//  rows above.
//
//  The rule:
//
//  - Two texts are the same candidate when their `lowercased()` forms are
//    equal. That form is the key; the text as it was offered is what is
//    kept and returned.
//  - A text whose key is excluded is dropped before anything else, so it
//    can neither be kept nor displace a kept one.
//  - Of several offers for one key, the one with the lowest score is kept.
//    On an equal score the earlier offer stays, so the spelling of the
//    first source to offer it wins.
//  - The ranking is by score ascending, then by text ascending with the
//    plain `String` comparison: case-sensitive and not localised.
//
//  The type holds no notion of where an offer came from and puts no cap on
//  how many one source may contribute; asking the sources, and stopping
//  early when the work is cancelled, stays with the caller.
//

import Foundation

public struct RankedCandidateMerge: Equatable, Sendable {

    /// One kept offer: the text as it was offered, and its score.
    private struct Kept: Equatable, Sendable {
        let text: String
        let score: Int
    }

    /// Lowercased texts that are never kept.
    private let excluded: Set<String>

    /// The best offer so far for each lowercased text.
    private var kept: [String: Kept] = [:]

    /// An empty merge.
    ///
    /// - Parameter excluded: Texts that must never be kept, already
    ///   lowercased. An offer is compared by its own `lowercased()` form, so
    ///   a member that is not lowercase excludes nothing.
    public init(excluding excluded: Set<String>) {
        self.excluded = excluded
    }

    /// Offers one text with its score; a lower score ranks earlier.
    ///
    /// The offer is dropped when its lowercased form is excluded. Otherwise
    /// it is kept when no offer with the same lowercased form has been kept
    /// yet, or when its score is strictly lower than the kept one's; on an
    /// equal or higher score the kept offer stays as it is.
    public mutating func add(text: String, score: Int) {
        let key = text.lowercased()
        guard !excluded.contains(key) else { return }
        if let existing = kept[key] {
            if score < existing.score { kept[key] = Kept(text: text, score: score) }
        } else {
            kept[key] = Kept(text: text, score: score)
        }
    }

    /// Whether nothing has been kept: no offer was made, or every offer
    /// was excluded.
    public var isEmpty: Bool { kept.isEmpty }

    /// The kept texts, best first, at most `limit` of them.
    ///
    /// Ordered by score ascending; texts with the same score are ordered by
    /// the plain `String` `<`, which is case-sensitive and not localised.
    /// Kept texts differ pairwise even when case is ignored, so this order
    /// is total and the result depends only on what was kept.
    ///
    /// - Parameter limit: The most texts to return. Must not be negative.
    public func ranked(limit: Int) -> [String] {
        kept.values
            .sorted { $0.score != $1.score ? $0.score < $1.score : $0.text < $1.text }
            .prefix(limit)
            .map(\.text)
    }
}
