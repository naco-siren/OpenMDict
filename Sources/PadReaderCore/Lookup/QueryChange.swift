//
//  QueryChange.swift
//  PadReaderCore
//
//  Decides what a search does when the text of its query is set, and which
//  text a search actually runs on.
//
//  Why: a search keeps a "settled" flag that drives its progress indicator.
//  Setting a query marks the search as not settled, and the run that the
//  query triggers marks it settled again when it finishes. A query that is
//  set to the text it already holds triggers no run, so it must not touch
//  the flag either: nothing would ever settle it again and the indicator
//  would spin forever. This lets a caller mirror the same text into a
//  search any number of times without having to track what it sent before.
//
//  An empty query is sent on but does not unsettle: clearing the field has
//  nothing to wait for.
//
//  The two decisions deliberately look at different texts. Whether a query
//  changed, and whether it is empty, is judged on the raw text exactly as
//  typed. Only the search itself runs on the trimmed text, so that a
//  trailing space still finds the same rows.
//

import Foundation

public enum QueryChange: Equatable, Sendable {

    /// The new text equals the current one. The caller does nothing at all:
    /// it neither changes the settled flag nor sends the text on.
    case ignore

    /// The text changed. The caller first marks the search as not settled
    /// when `unsettles` is `true`, then sends the new text on. When
    /// `unsettles` is `false` the settled flag is left exactly as it is.
    case send(unsettles: Bool)

    /// What to do when a query holding `current` is set to `new`.
    ///
    /// The two are compared as they are, with no trimming, so `"a"` and
    /// `"a "` are different queries. The comparison is plain string
    /// equality, which treats canonically equivalent texts (a precomposed
    /// letter and the same letter followed by a combining mark) as equal.
    ///
    /// A change unsettles unless `new` is empty. Emptiness is also judged
    /// on the raw text: a query made only of spaces unsettles, even though
    /// `searchTerm(for:)` gives it nothing to search for.
    public static func decide(new: String, current: String) -> QueryChange {
        guard new != current else { return .ignore }
        return .send(unsettles: !new.isEmpty)
    }

    /// The text a search runs on for the raw query `raw`, or `nil` when
    /// there is nothing to search for.
    ///
    /// The members of `CharacterSet.whitespaces` (the space separators,
    /// the tab and the zero-width space) are removed from both ends, one
    /// Unicode scalar at a time; whitespace inside the text is kept. Line
    /// breaks are not whitespace here: they are kept wherever they are, and
    /// a query that is only a line break is searched as such.
    ///
    /// When this returns `nil` for a query that `decide` unsettled, no
    /// search will run to settle it: the caller marks the search settled
    /// itself.
    public static func searchTerm(for raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? nil : trimmed
    }
}
