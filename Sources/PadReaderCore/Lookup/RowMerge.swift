//
//  RowMerge.swift
//  PadReaderCore
//
//  Joins two lists of result rows into the one list a reader sees, without
//  showing the same row twice.
//
//  Why: a query can be answered by more than one stage. One stage produces
//  the rows the app trusts most; another produces looser matches for the
//  same query. Both are shown in one section, the trusted rows on top. A
//  row that both stages found must appear once, in its trusted position,
//  so the looser list is appended with every row the first list already
//  holds taken out.
//
//  "The same row" is decided by an id the caller supplies, and by nothing
//  else. This type does not fold case, trim or otherwise normalise: two
//  rows whose ids differ only in letter case are two rows, and so are two
//  rows with the same text that come from two sources, as long as the
//  caller's id tells them apart.
//
//  Only the second list is filtered, and only against the first. Neither
//  list is made unique in itself: a list that repeats an id keeps the
//  repeat. Whether the joined list differs from what is already on screen,
//  and so whether to publish it, stays with the caller.
//

import Foundation

public enum RowMerge {

    /// `primary` followed by the elements of `secondary` whose id is not
    /// among the ids of `primary`.
    ///
    /// Both lists keep their order. Elements of `primary` are never
    /// removed, including several that share one id. Elements of
    /// `secondary` are compared with `primary` only, never with each
    /// other: several that share an id all survive when `primary` lacks
    /// that id, and all go when `primary` has it. An element of
    /// `secondary` is dropped on its id alone, even when its other fields
    /// differ from the element of `primary` with that id.
    ///
    /// - Parameters:
    ///   - secondary: The rows to append where they are not already shown.
    ///   - primary: The rows that are always shown, first.
    ///   - id: The id of a row. Two rows are the same row exactly when
    ///     their ids are equal.
    public static func appending<Row, ID: Hashable>(
        _ secondary: [Row],
        to primary: [Row],
        id: (Row) -> ID
    ) -> [Row] {
        let shown = Set(primary.map(id))
        return primary + secondary.filter { !shown.contains(id($0)) }
    }
}
