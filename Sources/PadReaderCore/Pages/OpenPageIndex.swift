//
//  OpenPageIndex.swift
//  PadReaderCore
//
//  Keeps the "current page" position right when the reader takes one page
//  out of the list of open pages, and says how many pages to drop when the
//  list has grown past its limit.
//
//  Why: a pager shows one of the open pages at a time and remembers which
//  by position. Taking a page out shifts every later page down by one, so
//  the remembered position has to follow: the reader should stay on the
//  page they were reading, or, when that very page is the one that went,
//  land on the page that slid into its place (the last page when there is
//  none after it).
//
//  `afterRemoving` is the rule for ONE page that the reader chose to take
//  out (closed, or moved elsewhere). Other ways in which pages leave the
//  list follow different rules and must not be routed through it:
//
//  - several pages dropped in one pass, where only the removals below the
//    current position shift it and the result is clamped once at the end;
//  - a bulk removal followed by a clamp only, with no shift at all;
//  - a capacity trim, which cuts pages off the tail and then clamps.
//
//  `excess` is the count for that capacity trim, nothing more: the caller
//  removes the pages and clamps its position by its own rule.
//
//  `limited` and `afterTrim` are the clamps for the last two cases above:
//  the first for a bulk removal, and for a list replaced wholesale, the
//  second for a capacity trim. They give different results only when no
//  page is left and the current index is negative, and must not be merged.
//

import Foundation

public enum OpenPageIndex {

    /// The current index after the one page at `removed` was taken out.
    ///
    /// - A page below the current one went: the current index drops by one,
    ///   so it still names the same page.
    /// - The current page itself went: the index stays, now naming the page
    ///   that followed it, or moves to the new last page when it was the
    ///   last one.
    /// - A page above the current one went: the index is unchanged.
    ///
    /// The result is never negative; when the current page was the only one
    /// left, it is 0. Every
    /// argument is taken as given, with no range check: a `current` that
    /// was already out of range or negative goes through the same steps,
    /// and a `current` beyond the end that is not the removed index comes
    /// back still beyond the end.
    ///
    /// - Parameters:
    ///   - removed: The index the page had before it was taken out.
    ///   - current: The current index before the removal.
    ///   - remainingCount: How many pages are left, counted after the
    ///     removal.
    public static func afterRemoving(at removed: Int, current: Int, remainingCount: Int) -> Int {
        var index = current
        if removed < index {
            index -= 1
        } else if removed == index {
            index = min(index, remainingCount - 1)
        }
        return max(0, index)
    }

    /// How many pages to take off the tail so that `count` fits `limit`;
    /// 0 when it already fits.
    ///
    /// The values are not range checked: a `limit` of zero or less asks for
    /// `count - limit` pages, which is more than a list of `count` pages
    /// holds when `limit` is negative.
    public static func excess(count: Int, limit: Int) -> Int {
        count > limit ? count - limit : 0
    }

    /// The current index held to the last of `count` pages, or 0 when no
    /// page is left: `count == 0 ? 0 : min(current, count - 1)`.
    ///
    /// This is the rule for pages that left in bulk and for a list that
    /// was replaced wholesale. Nothing is shifted: when pages in front of
    /// the current one went, the index then names a different page. It
    /// has no lower limit: a negative `current` stays negative while any
    /// page is left.
    ///
    /// - Parameters:
    ///   - current: The current index before the change, taken as given.
    ///   - count: How many pages the list holds now.
    static func limited(_ current: Int, count: Int) -> Int {
        count == 0 ? 0 : min(current, count - 1)
    }

    /// The current index after pages were cut off the tail:
    /// `min(current, max(0, remainingCount - 1))`.
    ///
    /// It has no lower limit, and unlike `limited` it keeps a negative
    /// `current` negative even when no page is left.
    ///
    /// - Parameters:
    ///   - current: The current index before the trim, taken as given.
    ///   - remainingCount: How many pages are left after the trim.
    static func afterTrim(current: Int, remainingCount: Int) -> Int {
        min(current, max(0, remainingCount - 1))
    }
}
