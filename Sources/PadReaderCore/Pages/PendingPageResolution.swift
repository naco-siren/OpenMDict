//
//  PendingPageResolution.swift
//  PadReaderCore
//
//  Decides what happens to the pages of an open list that are still waiting
//  for their content, once some of that content can be fetched.
//
//  Why: a list of open pages is restored before the sources behind it have
//  finished opening, so a page can sit in the list with nothing to show.
//  When a source becomes ready, every page waiting on it is resolved in one
//  pass: it is filled with its content, or marked as having none.
//
//  The one subtle case is a page whose content was found under another id
//  than the one it was waiting under, because the source matched its query
//  loosely. Filling it would rename it, and the list must never show two
//  pages with one id. So when a page with the new id is already in the
//  list, the waiting page is dropped instead, and the index of the page
//  the reader is looking at is moved so that it keeps pointing at the same
//  page where it can.
//
//  The type holds no state and fetches nothing. The caller supplies the
//  list, says which pages are pending, and resolves one page at a time.
//

import Foundation

public enum PendingPageResolution {

    /// What the caller's resolver found for one pending page.
    public enum Outcome<Page> {
        /// The page with its content. Its id may differ from the id of the
        /// pending page it was resolved from.
        case found(Page)
        /// The same page, marked as having no content.
        case missing(Page)
    }

    /// What was done with one pending page, reported as it happens.
    /// `index` is the page's position in the list passed to `resolve`.
    public enum Step<Page> {
        /// The pending page was replaced by `page`.
        case filled(index: Int, pending: Page, page: Page)
        /// The pending page resolved to `resolved`, whose id another page
        /// of the list already has; the pending page is removed.
        case dropped(index: Int, pending: Page, resolved: Page)
        /// The pending page was replaced by its no-content version.
        case markedMissing(index: Int, pending: Page)
    }

    /// The list after one pass.
    public struct Result<Page> {
        /// The pages that remain, in their original relative order.
        public var pages: [Page]
        /// The index of the page the reader is looking at, adjusted for
        /// dropped pages.
        public var currentIndex: Int
        /// `true` when any pending page was filled, dropped or marked
        /// missing. When `false`, `pages` and `currentIndex` are the inputs
        /// unchanged and the caller has nothing to store or redraw.
        public var didChange: Bool

        public init(pages: [Page], currentIndex: Int, didChange: Bool) {
            self.pages = pages
            self.currentIndex = currentIndex
            self.didChange = didChange
        }
    }

    /// Resolves every pending page of `pages` in one pass, front to back.
    ///
    /// For each page, in order:
    ///
    /// - A page that is not pending is skipped; `resolve` is not called.
    /// - `resolve` is called once. `nil` means the page's source is not
    ///   ready: the page is left alone and does not count as a change.
    /// - `.found(page)`: when the id of `page` differs from the pending
    ///   page's id and another position of the list holds a page with that
    ///   id, the pending page is dropped. Otherwise it is replaced by
    ///   `page`. A found page whose id did not change is never dropped,
    ///   even when another page shares that id.
    /// - `.missing(page)`: the pending page is replaced by `page`.
    ///
    /// The search for a page that already has the new id reads the list as
    /// the pass has changed it so far: a page filled earlier in the pass is
    /// seen under its new id. A dropped page is only removed after the pass
    /// and stays in place, still pending, until then, so later pages see it
    /// under its old id. Two pending pages that each resolve to the other's
    /// id are therefore both dropped.
    ///
    /// Each position is written at most once, when it is visited, so the
    /// page handed to `resolve` and to `onStep` is always the one the list
    /// held at that position on entry.
    ///
    /// After the pass the dropped pages are removed. `currentIndex` goes
    /// down by one for every dropped page in front of it. Then, only when
    /// something was dropped, it is limited to the last remaining position,
    /// or set to 0 when no page remains. It has no lower limit: a negative
    /// index stays negative. When nothing was dropped it is returned as it
    /// was given, in range or not.
    ///
    /// `onStep` is called synchronously at the moment of each decision: the
    /// step for a page is reported after `resolve` returned for that page
    /// and before `resolve` is called for any later page. A caller may rely
    /// on this to pass details from its resolver to its step handler.
    ///
    /// - Parameters:
    ///   - pages: The open pages, in display order.
    ///   - currentIndex: The index of the page the reader is looking at.
    ///   - id: The id of a page. Ids need not be unique on entry.
    ///   - isPending: Whether a page is still waiting for its content.
    ///   - resolve: Fetches the content of one pending page, or returns
    ///     `nil` when its source is not ready.
    ///   - onStep: Receives each decision as it is made.
    public static func resolve<Page, ID: Hashable>(
        _ pages: [Page],
        currentIndex: Int,
        id: (Page) -> ID,
        isPending: (Page) -> Bool,
        resolve: (Page) -> Outcome<Page>?,
        onStep: (Step<Page>) -> Void
    ) -> Result<Page> {
        var live = pages
        var drops: [Int] = []
        var didChange = false

        for (index, page) in pages.enumerated() {
            guard isPending(page), let outcome = resolve(page) else { continue }

            switch outcome {
            case .found(let found):
                let foundID = id(found)
                if foundID != id(page),
                   live.enumerated().contains(where: { $0.offset != index && id($0.element) == foundID }) {
                    drops.append(index)
                    onStep(.dropped(index: index, pending: page, resolved: found))
                } else {
                    live[index] = found
                    onStep(.filled(index: index, pending: page, page: found))
                }
            case .missing(let missing):
                live[index] = missing
                onStep(.markedMissing(index: index, pending: page))
            }
            didChange = true
        }

        var current = currentIndex
        for index in drops.reversed() {
            live.remove(at: index)
            if index < current {
                current -= 1
            }
        }
        if !drops.isEmpty {
            current = live.isEmpty ? 0 : min(current, live.count - 1)
        }
        return Result(pages: live, currentIndex: current, didChange: didChange)
    }
}

extension PendingPageResolution.Outcome: Equatable where Page: Equatable {}
extension PendingPageResolution.Outcome: Sendable where Page: Sendable {}
extension PendingPageResolution.Step: Equatable where Page: Equatable {}
extension PendingPageResolution.Step: Sendable where Page: Sendable {}
extension PendingPageResolution.Result: Equatable where Page: Equatable {}
extension PendingPageResolution.Result: Sendable where Page: Sendable {}
