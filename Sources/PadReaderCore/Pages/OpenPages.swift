//
//  OpenPages.swift
//  PadReaderCore
//
//  Keeps the list of open pages, the position of the page the reader is
//  looking at, and the limit on how many pages may stay open.
//
//  Why: pages are opened, re-opened, closed, taken out, replaced in bulk
//  and filled in later, from several places. Some callers show one page
//  at a time and need the current index to follow every change; others
//  show many pages and let it go stale. Each operation has its own rule
//  for where the page goes, which page is looked up, and what happens to
//  the current index. Keeping the rules next to the list means there is
//  one place to read them and one place to test them.
//
//  The rules are not uniform, on purpose. Some operations find a page by
//  its id, others only by a page equal in every field. Some shift the
//  current index, some only limit it, some leave it alone unless the
//  caller says it is being followed. Each method states its own rule;
//  none of them may be swapped for another.
//
//  What the list promises: when every call reads ids the same way, an
//  operation that is handed a list with one page per id leaves one page
//  per id. There are three exceptions. `preload` and `restore` take what
//  they are given. `resolvePending` keeps the promise only as long as a
//  page reported as missing carries the id of the page it was asked
//  about; see `PendingPageResolution` for the rest of its contract.
//  The current index is not checked: it can be set to any value from
//  outside, and the limiting rules have no lower bound unless they say
//  so.
//
//  The type draws nothing, fetches nothing and watches nothing. Where a
//  page is left waiting for its content, the result says so, and the
//  caller arranges for it to be resolved. No operation reports that a
//  resolver is no longer needed. The caller also says, per call, how to
//  read a page's id and state.
//

import Foundation

public struct OpenPages<Page> {

    /// The open pages in display order. Index 0 is the front, where newly
    /// opened pages go.
    public private(set) var pages: [Page]

    /// The index of the page the reader is looking at. It may be set to
    /// any value; nothing checks it against `pages`, and it may be out of
    /// range or negative. A caller that does not follow it leaves it
    /// stale, and it is only brought back in range by the operations that
    /// say so.
    public var currentIndex: Int

    /// How many pages may stay open. Setting it removes nothing: call
    /// `enforceLimit()` afterwards. Must not be negative.
    public var limit: Int

    /// An empty list with the current index at 0.
    public init(limit: Int) {
        self.pages = []
        self.currentIndex = 0
        self.limit = limit
    }

    /// What `push` did.
    public struct Pushed {
        /// The page chosen for the pushed id: the pushed page, or the one
        /// that was already open when that one was kept. It is at the
        /// front unless the trim removed it.
        public let shown: Page
        /// Whether `shown` is still waiting, so that the caller must
        /// arrange for it to be resolved. Arranging it again for a page
        /// that already has a resolver must be harmless. It is decided
        /// before the trim, and so can be `true` for a page the trim then
        /// removed.
        public let needsResolver: Bool
        /// How many pages were taken off the tail to fit the limit.
        public let evicted: Int
    }

    /// Opens `page` at the front.
    ///
    /// When a page with the same id is open (the first one, front to
    /// back), it is taken out and `PageRepush.decide` chooses which of the
    /// two goes to the front. Later pages with that id stay. Otherwise
    /// `page` goes to the front, and a resolver is needed exactly when its
    /// phase is `.waiting`.
    ///
    /// The tail is then trimmed to the limit. Last, the current index is
    /// set to 0 when `resetsCurrent` is `true`, and left as it is, stale
    /// or not, when it is `false`. The old position of a re-opened page
    /// plays no part.
    ///
    /// - Parameters:
    ///   - page: The page to open.
    ///   - id: The id of a page.
    ///   - phase: How far a page has come towards showing its content.
    ///   - resetsCurrent: Whether the caller follows the current index
    ///     and so must move to the front page.
    public mutating func push<ID: Hashable>(
        _ page: Page,
        id: (Page) -> ID,
        phase: (Page) -> PageRepush.Phase,
        resetsCurrent: Bool
    ) -> Pushed {
        var shown = page
        let needsResolver: Bool
        let pageID = id(page)
        if let index = pages.firstIndex(where: { id($0) == pageID }) {
            let existing = pages.remove(at: index)
            let decision = PageRepush.decide(open: phase(existing), new: phase(page))
            if decision.choice == .keepOpen {
                shown = existing
            }
            pages.insert(shown, at: 0)
            needsResolver = decision.needsResolver
        } else {
            pages.insert(page, at: 0)
            needsResolver = phase(page) == .waiting
        }
        let evicted = trimToLimit()
        if resetsCurrent {
            currentIndex = 0
        }
        return Pushed(shown: shown, needsResolver: needsResolver, evicted: evicted)
    }

    /// Moves the first page whose id is `wanted` to the front, exactly as
    /// it is, whatever its state. Returns how many pages the trim then
    /// took off the tail, or `nil` when no open page has that id, in which
    /// case nothing changes, the current index included, and nothing is
    /// trimmed.
    ///
    /// The page is not weighed against anything and no resolver is asked
    /// for, even when the page is waiting. When a page was moved, the
    /// current index is set to 0 when `resetsCurrent` is `true` and left
    /// as it is otherwise.
    ///
    /// - Parameters:
    ///   - wanted: The id to look for.
    ///   - id: The id of a page.
    ///   - resetsCurrent: Whether the caller follows the current index.
    public mutating func bringToFront<ID: Hashable>(
        withID wanted: ID,
        id: (Page) -> ID,
        resetsCurrent: Bool
    ) -> Int? {
        guard let index = pages.firstIndex(where: { id($0) == wanted }) else { return nil }
        let page = pages.remove(at: index)
        pages.insert(page, at: 0)
        let evicted = trimToLimit()
        if resetsCurrent {
            currentIndex = 0
        }
        return evicted
    }

    /// Puts `page` at the front after taking out the first open page with
    /// the same id, if there is one. Returns how many pages the trim then
    /// took off the tail.
    ///
    /// The page taken out is discarded whatever it showed; the two are not
    /// weighed against each other. At most one is taken out: when several
    /// pages already share that id, the later ones stay. The current index
    /// is set to 0 when `resetsCurrent` is `true` and left as it is
    /// otherwise. Whether `page` needs a resolver is for the caller to
    /// know.
    ///
    /// - Parameters:
    ///   - page: The page to put at the front.
    ///   - id: The id of a page.
    ///   - resetsCurrent: Whether the caller follows the current index.
    public mutating func insertAtFront<ID: Hashable>(
        _ page: Page,
        id: (Page) -> ID,
        resetsCurrent: Bool
    ) -> Int {
        let pageID = id(page)
        if let index = pages.firstIndex(where: { id($0) == pageID }) {
            pages.remove(at: index)
        }
        pages.insert(page, at: 0)
        let evicted = trimToLimit()
        if resetsCurrent {
            currentIndex = 0
        }
        return evicted
    }

    /// Takes out the first page whose id is `wanted`. Returns the index it
    /// had, or `nil`, with nothing changed, when no open page has that id.
    /// Later pages with that id stay.
    ///
    /// The current index always follows the removal, whether or not the
    /// caller follows it: it stays on the same page, or, when that page is
    /// the one that went, on the page after it (the last page when there is
    /// none). It is never negative, and 0 when no page is left; an index
    /// beyond the end is not brought back in range.
    ///
    /// - Parameters:
    ///   - wanted: The id to look for.
    ///   - id: The id of a page.
    public mutating func removePage<ID: Hashable>(
        withID wanted: ID,
        id: (Page) -> ID
    ) -> Int? {
        guard let index = pages.firstIndex(where: { id($0) == wanted }) else { return nil }
        pages.remove(at: index)
        currentIndex = OpenPageIndex.afterRemoving(
            at: index, current: currentIndex, remainingCount: pages.count)
        return index
    }

    /// Takes out every page for which `shouldRemove` is true, in bulk.
    /// Returns the removed pages in list order; empty when none matched,
    /// in which case nothing changes, the current index included, in
    /// range or not.
    ///
    /// When any page went, the current index is limited to what is left:
    /// the last page, or 0 for an empty list. It is not shifted for pages
    /// removed in front of it, and it has no lower bound.
    ///
    /// `shouldRemove` is called once per page, in list order.
    public mutating func removePages(where shouldRemove: (Page) -> Bool) -> [Page] {
        var indices: [Int] = []
        for (index, page) in pages.enumerated() where shouldRemove(page) {
            indices.append(index)
        }
        guard !indices.isEmpty else { return [] }
        let removed = indices.map { pages[$0] }
        for index in indices.reversed() {
            pages.remove(at: index)
        }
        currentIndex = OpenPageIndex.limited(currentIndex, count: pages.count)
        return removed
    }

    /// Resolves the pending pages in one pass, by
    /// `PendingPageResolution.resolve` with the same arguments, and keeps
    /// its list and current index when it reports a change. Returns
    /// whether any page was filled, dropped or marked missing; when
    /// `false`, nothing was stored.
    ///
    /// `resolve` and `onStep` run while the list is being changed and must
    /// not read or change it.
    public mutating func resolvePending<ID: Hashable>(
        id: (Page) -> ID,
        isPending: (Page) -> Bool,
        resolve: (Page) -> PendingPageResolution.Outcome<Page>?,
        onStep: (PendingPageResolution.Step<Page>) -> Void
    ) -> Bool {
        let result = PendingPageResolution.resolve(
            pages,
            currentIndex: currentIndex,
            id: id,
            isPending: isPending,
            resolve: resolve,
            onStep: onStep
        )
        if result.didChange {
            pages = result.pages
            currentIndex = result.currentIndex
        }
        return result.didChange
    }

    /// Applies a lowered limit. When `pages.count > limit` the tail is
    /// trimmed and the current index is then limited from above only, to
    /// `max(0, pages.count - 1)`, so a negative index stays negative even
    /// when no page is left. Returns how many pages went. When the list
    /// already fits, nothing happens, the index is not limited either,
    /// and the result is 0.
    public mutating func enforceLimit() -> Int {
        guard pages.count > limit else { return 0 }
        let evicted = trimToLimit()
        currentIndex = OpenPageIndex.afterTrim(current: currentIndex, remainingCount: pages.count)
        return evicted
    }

    /// Replaces the whole list. The pages are taken as given: ids are not
    /// compared and the limit is not applied. The current index becomes 0
    /// for an empty list; otherwise the given value limited from above
    /// only, so a negative value is kept.
    ///
    /// - Parameters:
    ///   - pages: The new list, in display order.
    ///   - currentIndex: The wanted current index, taken as given.
    public mutating func restore(_ pages: [Page], currentIndex: Int) {
        self.pages = pages
        self.currentIndex = OpenPageIndex.limited(currentIndex, count: pages.count)
    }

    /// Empties the list and sets the current index to 0. The limit stays.
    public mutating func clear() {
        pages = []
        currentIndex = 0
    }

    /// Takes pages off the tail until the list fits the limit and returns
    /// how many went. The current index is not touched.
    private mutating func trimToLimit() -> Int {
        let excess = OpenPageIndex.excess(count: pages.count, limit: limit)
        guard excess > 0 else { return 0 }
        pages.removeLast(excess)
        return excess
    }
}

extension OpenPages where Page: Equatable {

    /// Takes out the first page equal to `page` in every field. A copy
    /// that shares only the id of an open page closes nothing. Returns the
    /// index the page had, or `nil`, with nothing changed, when no open
    /// page is equal to it.
    ///
    /// When `tracksCurrent` is `true`, the current index follows the
    /// removal as it does in ``removePage(withID:id:)``. When it is
    /// `false`, the index is left as it is, in range or not.
    ///
    /// - Parameters:
    ///   - page: The page to close.
    ///   - tracksCurrent: Whether the caller follows the current index.
    public mutating func close(_ page: Page, tracksCurrent: Bool) -> Int? {
        guard let index = pages.firstIndex(of: page) else { return nil }
        pages.remove(at: index)
        if tracksCurrent {
            currentIndex = OpenPageIndex.afterRemoving(
                at: index, current: currentIndex, remainingCount: pages.count)
        }
        return index
    }

    /// Adds `page` at the tail, behind every open page, and returns
    /// whether it was added.
    ///
    /// It is refused when a page equal to it in every field is open, or
    /// when `pages.count < limit` does not hold; no page is pushed out to
    /// make room. A page that shares only its id with an open page is
    /// added, so two pages can then have one id. The current index is not
    /// touched.
    public mutating func preload(_ page: Page) -> Bool {
        guard !pages.contains(page), pages.count < limit else { return false }
        pages.append(page)
        return true
    }
}

extension OpenPages: Equatable where Page: Equatable {}
extension OpenPages: Sendable where Page: Sendable {}
extension OpenPages.Pushed: Equatable where Page: Equatable {}
extension OpenPages.Pushed: Sendable where Page: Sendable {}
