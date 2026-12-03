//
//  PageOpening.swift
//  PadReaderUI
//
//  How a request to open an entry changes the list of open pages.
//
//  Why: pages are opened from lists, from other apps and from links inside
//  pages. Each request must keep one page per id, never trade a page that
//  shows content for one that knows less, and leave every waiting page with
//  a resolver. Two rules do this, and they differ in when they ask the
//  source for a page:
//  - `open` takes a page the caller has just built, normally with
//    `page(for:sourceTitle:)`, so every request asks the source afresh.
//    `PageRepush` weighs it against a page open under the same id: a fresh
//    copy that shows content replaces the open one, and one still waiting
//    leaves content in place.
//  - `followLink` reuses a page open under the link's id. It moves the page
//    to the front as it is, without asking the source, unless the page
//    shows nothing and asking again can help. Only then, or when no page is
//    open under that id, does it build a page.
//  When a page is built, the two agree: a built page that waits keeps the
//  link's id, where it replaces only a page that shows nothing, and a built
//  page under another id shows content, so putting it at the front in place
//  of the page open under its id gives what `PageRepush` decides. The rules
//  differ only in whether a request asks the source again for a page that
//  is already open, and neither may stand in for the other.
//
//  Either way a page the user asks for counts as opened. `open` changes the
//  list in place. `followLink` asks the provider, so it takes the list by
//  value, asks every question before changing anything, and returns the
//  changed list: the caller's list is never held while the provider runs.
//  The caller redraws, scrolls and arranges resolvers from the outcome.
//

import Foundation
import PadReaderCore

public enum PageOpening {

    /// What a request did to the list.
    public struct Outcome: Hashable, Sendable {
        /// The page the reader lands on, counted as opened; at the front of
        /// the list unless the trim removed it.
        public let page: PageItem
        /// Whether `page` waits for its content, so that the caller must
        /// arrange a resolver for its source. The resolver must check the
        /// page once soon after it is arranged, not only on a later change,
        /// because a source that already has no entry gives no further
        /// signal. Arranging it again for a source that already has a
        /// resolver must be harmless. For `open` it is decided before the
        /// trim, as `OpenPages.push` decides it.
        public let needsResolver: Bool
        /// How many pages were taken off the tail to fit the limit.
        public let evicted: Int
    }

    /// Opens `page` at the front of `pages`. When a page with the same id is
    /// open, `PageRepush` decides which of the two stays (see
    /// `OpenPages.push`), and the one that stays counts as opened. The
    /// current index becomes 0 when `resetsCurrent` is true and is left as
    /// it is otherwise.
    public static func open(_ page: PageItem, in pages: inout OpenPages<PageItem>,
                            resetsCurrent: Bool) -> Outcome {
        let pushed = pages.push(page, id: { $0.id }, phase: { phase(of: $0.content) },
                                resetsCurrent: resetsCurrent)
        markOpened(id: pushed.shown.id, in: &pages)
        var shown = pushed.shown
        shown.origin = .opened
        return Outcome(page: shown, needsResolver: pushed.needsResolver, evicted: pushed.evicted)
    }

    /// Follows a link to `entry` in the list `pages`, and returns the
    /// changed list with what happened.
    ///
    /// When a page with the link's id is open (the first, front to back),
    /// it moves to the front as it is and counts as opened, unless it shows
    /// nothing and asking again can help: its content is missing and the
    /// source is listed or expected, or the page says its source is not
    /// present, which a new answer may change. A waiting page moved to the
    /// front needs a resolver.
    ///
    /// Otherwise the page is built with `page(for:sourceTitle:)`, titled
    /// with the listed source's title, else an open page's of that source,
    /// else the source id. When the answer gave it another id, the page
    /// left behind under the link's id is taken out first, so that it does
    /// not stay; taking it out moves the current index as
    /// `OpenPages.removePage` does. The page then goes to the front,
    /// replacing whatever is open under its id. It needs a resolver when it
    /// waits.
    ///
    /// The current index becomes 0 when `resetsCurrent` is true and is
    /// otherwise left as it is, apart from the move above. Every question to
    /// `provider` is asked before the list changes, in this order: the
    /// listing, then the expectation when the source is not listed, for a
    /// page that may be asked again; the listing for the title; the
    /// content.
    @MainActor
    public static func followLink(to entry: EntryReference, in pages: OpenPages<PageItem>,
                                  provider: any PageContentProvider,
                                  resetsCurrent: Bool) -> (pages: OpenPages<PageItem>, outcome: Outcome) {
        let step = linkStep(to: entry, in: pages, provider: provider)
        var changed = pages
        let outcome = apply(step, to: &changed, resetsCurrent: resetsCurrent)
        return (changed, outcome)
    }

    /// What following a link does to the list, decided before the list
    /// changes.
    enum LinkStep: Hashable, Sendable {
        /// Move this open page to the front as it is.
        case bringToFront(PageItem)
        /// Take out the page open under `removing`, when set, then put the
        /// page at the front.
        case insert(PageItem, removing: String?)
    }

    /// Reads the list and asks the provider; changes nothing.
    @MainActor
    static func linkStep(to entry: EntryReference, in pages: OpenPages<PageItem>,
                         provider: any PageContentProvider) -> LinkStep {
        let wantedID = PageItem.pageID(sourceID: entry.sourceID, key: entry.key)
        let open = pages.pages.first { $0.id == wantedID }
        if let open, !retries(open, inSource: entry.sourceID, provider: provider) {
            return .bringToFront(open)
        }
        let sourceTitle = provider.listedSource(entry.sourceID)?.title
            ?? pages.pages.first(where: { $0.entry.sourceID == entry.sourceID })?.sourceTitle
            ?? entry.sourceID
        let page = provider.page(for: entry, sourceTitle: sourceTitle)
        return .insert(page, removing: open != nil && page.id != wantedID ? wantedID : nil)
    }

    /// Changes the list as `step` says. Asks nothing.
    static func apply(_ step: LinkStep, to pages: inout OpenPages<PageItem>,
                      resetsCurrent: Bool) -> Outcome {
        switch step {
        case .bringToFront(let open):
            // The step was read from this list, so the page is in it.
            let evicted = pages.bringToFront(withID: open.id, id: { $0.id },
                                             resetsCurrent: resetsCurrent) ?? 0
            markOpened(id: open.id, in: &pages)
            var moved = open
            moved.origin = .opened
            return Outcome(page: moved, needsResolver: phase(of: open.content) == .waiting,
                           evicted: evicted)
        case .insert(let page, let removing):
            if let removing {
                _ = pages.removePage(withID: removing, id: { $0.id })
            }
            let evicted = pages.insertAtFront(page, id: { $0.id }, resetsCurrent: resetsCurrent)
            return Outcome(page: page, needsResolver: phase(of: page.content) == .waiting,
                           evicted: evicted)
        }
    }

    /// How far a page has come, as `PageRepush` weighs it. Matching stays in
    /// this nonisolated helper: the same match written inline in main-actor
    /// code crashes the Swift 6.3.2 optimizer in Release builds.
    static func phase(of content: PageContent) -> PageRepush.Phase {
        switch content {
        case .pending: return .waiting
        case .loaded: return .shown
        case .notFound, .unavailable, .loadFailed: return .missing
        }
    }

    /// Whether a link into `sourceID` asks again for the open page `open`
    /// instead of moving it: only a page that shows nothing, weighed like a
    /// newcomer still waiting. One that says its source is not present is
    /// always asked again, so the source is judged again. Any other is asked
    /// again while its source is listed, or is not listed but expected,
    /// where the waiting copy fills when the source comes. For a source that
    /// is neither, asking again could only replace the page with one that
    /// says the source is not present, so the page keeps what it says.
    @MainActor
    static func retries(_ open: PageItem, inSource sourceID: String,
                        provider: any PageContentProvider) -> Bool {
        guard PageRepush.decide(open: phase(of: open.content), new: .waiting).choice == .takeNew else {
            return false
        }
        if open.content == .unavailable { return true }
        return provider.listedSource(sourceID) != nil || provider.isSourceExpected(sourceID)
    }

    /// The front page, when it has `id` and was restored, counts as opened.
    /// The push or move that precedes this just put it at the front and
    /// trimmed the list, so the replacement evicts nothing and leaves the
    /// current index alone.
    static func markOpened(id: String, in pages: inout OpenPages<PageItem>) {
        guard let front = pages.pages.first, front.id == id, front.origin == .restored else { return }
        var opened = front
        opened.origin = .opened
        _ = pages.insertAtFront(opened, id: { $0.id }, resetsCurrent: false)
    }
}
