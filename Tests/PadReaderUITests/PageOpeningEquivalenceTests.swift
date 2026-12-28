import Combine
import Testing
import PadReaderCore
@testable import PadReaderUI

/// An independent restatement of the open and link rules, written against
/// the framework's types, that PageOpening must match.
///
/// The restatement builds pages, weighs them and moves them with
/// `OpenPages` directly, and reads a small world that answers like an app's
/// source: one source with a direct key, a variant found without a loose
/// match, a loose match and a miss, and one source that is never listed.
/// Every case runs both sides from the same list and compares the lists,
/// the current index, which source needs a resolver, how many pages went,
/// the key the caller records and the page the reader lands on.
@MainActor
@Suite
struct PageOpeningEquivalenceTests {

    // MARK: - The world

    /// One source, `"s"`, that may be listed, ready and expected, and a
    /// source `"t"` that is never listed or expected.
    @MainActor
    final class GridWorld: PageContentProvider {

        /// What `"s"` has under a key: the key found, its body, and whether
        /// the match was loose.
        struct Found {
            let key: String
            let html: String
            let loose: Bool
        }

        let listed: Bool
        let ready: Bool
        let expected: Bool

        init(listed: Bool, ready: Bool, expected: Bool) {
            self.listed = listed
            self.ready = ready
            self.expected = expected
        }

        /// What the source holds under `key`; nil unless the source is
        /// `"s"`, listed and ready, or when it holds nothing there.
        func find(_ key: String, in sourceID: String) -> Found? {
            guard sourceID == "s", listed, ready else { return nil }
            switch key {
            case "a": return Found(key: "a", html: "<a>", loose: false)
            case "b": return Found(key: "b", html: "<b>", loose: false)
            case "a ": return Found(key: "a", html: "<a>", loose: false)
            case "A": return Found(key: "a", html: "<a>", loose: true)
            default: return nil
            }
        }

        func listedTitle(_ sourceID: String) -> String? {
            sourceID == "s" && listed ? "S" : nil
        }

        func isExpected(_ sourceID: String) -> Bool {
            sourceID == "s" && expected
        }

        func listedSource(_ sourceID: String) -> ListedSource? {
            listedTitle(sourceID).map { ListedSource(title: $0, instance: 1, readiness: ready ? .ready : .opening) }
        }

        func isSourceExpected(_ sourceID: String) -> Bool {
            isExpected(sourceID)
        }

        func pageContent(for entry: EntryReference) -> PageLookupResult? {
            guard entry.sourceID == "s", listed, ready else { return nil }
            guard let found = find(entry.key, in: entry.sourceID) else {
                return PageLookupResult(entry: entry, content: .notFound)
            }
            let content = PageContent.loaded(html: found.html, css: nil)
            guard found.loose else { return PageLookupResult(entry: entry, content: content) }
            return PageLookupResult(entry: EntryReference(sourceID: entry.sourceID, key: found.key),
                                    content: content, resolvedFrom: entry.key)
        }

        func resolveSelection(_ text: String, inSource sourceID: String) -> PageLookupResult? {
            nil
        }

        var libraryChanges: AnyPublisher<Void, Never> {
            Empty().eraseToAnyPublisher()
        }

        func sourceChanges(of sourceID: String) -> AnyPublisher<Void, Never> {
            Empty().eraseToAnyPublisher()
        }
    }

    // MARK: - Cases

    /// Which child shows the pages; the two rules read it differently.
    enum Child: CaseIterable {
        case none, grid, pager
    }

    struct Request {
        let follows: Bool
        let sourceID: String
        let key: String

        var entry: EntryReference { EntryReference(sourceID: sourceID, key: key) }
    }

    /// What one request did, on either side.
    struct Record: Equatable {
        let pages: [PageItem]
        let origins: [PageOrigin]
        let titles: [String?]
        let currentIndex: Int
        let resolver: String?
        let evicted: Int
        let recordedKey: String
        let shown: PageItem
        let shownTitle: String?

        init(_ list: OpenPages<PageItem>, resolver: String?, evicted: Int, recordedKey: String,
             shown: PageItem) {
            pages = list.pages
            origins = list.pages.map(\.origin)
            titles = list.pages.map(\.title)
            currentIndex = list.currentIndex
            self.resolver = resolver
            self.evicted = evicted
            self.recordedKey = recordedKey
            self.shown = shown
            shownTitle = shown.title
        }
    }

    /// How often the restatement took each of its branches.
    struct BranchCounts {
        var openNoPage = 0
        var openKeepsOpen = 0
        var openTakesNew = 0
        var followMoved = 0
        var followRetried = 0
        var followBuiltNoPage = 0
        var followLooseRemoval = 0
        var unavailableRetriedForAbsentSource = 0
        var missingNotRetried = 0
        var openEvicted = 0
        var followEvicted = 0
        var openMarkedOpened = 0
        var followMarkedOpened = 0
        var titleFromListing = 0
        var titleFromOpenPage = 0
        var titleFromID = 0
        var openResolver = 0
        var followResolver = 0
        var openStaleIndexKept = 0
        var followStaleIndexKept = 0
        var indexMovedByRemoval = 0

        var all: [(String, Int)] {
            [("open: no page under the id", openNoPage),
             ("open: the open page is kept", openKeepsOpen),
             ("open: the newcomer is taken", openTakesNew),
             ("follow: moved to the front", followMoved),
             ("follow: retried", followRetried),
             ("follow: built with no page open", followBuiltNoPage),
             ("follow: loose removal", followLooseRemoval),
             ("follow: unavailable page retried for an absent source", unavailableRetriedForAbsentSource),
             ("follow: missing page not retried", missingNotRetried),
             ("open: evicted", openEvicted),
             ("follow: evicted", followEvicted),
             ("open: restored to opened", openMarkedOpened),
             ("follow: restored to opened", followMarkedOpened),
             ("title from the listing", titleFromListing),
             ("title from an open page", titleFromOpenPage),
             ("title from the id", titleFromID),
             ("open: resolver", openResolver),
             ("follow: resolver", followResolver),
             ("open: stale index kept", openStaleIndexKept),
             ("follow: stale index kept", followStaleIndexKept),
             ("follow: index moved by the removal", indexMovedByRemoval)]
        }
    }

    /// The fifteen pages lists are made of.
    static let pool: [PageItem] = {
        let a = EntryReference(sourceID: "s", key: "a")
        let contents: [PageContent] = [.pending, .loaded(html: "<old a>", css: nil), .notFound,
                                       .unavailable, .loadFailed]
        var pool: [PageItem] = []
        for content in contents {
            for origin in [PageOrigin.opened, .restored] {
                pool.append(PageItem(entry: a, sourceTitle: "S-open", content: content, origin: origin))
            }
        }
        let b = EntryReference(sourceID: "s", key: "b")
        let upper = EntryReference(sourceID: "s", key: "A")
        pool.append(PageItem(entry: b, sourceTitle: "S-open", content: .loaded(html: "<old b>", css: nil)))
        pool.append(PageItem(entry: upper, sourceTitle: "S-open", content: .pending))
        pool.append(PageItem(entry: upper, sourceTitle: "S-open", content: .notFound))
        pool.append(PageItem(entry: upper, sourceTitle: "S-open", content: .unavailable))
        pool.append(PageItem(entry: EntryReference(sourceID: "t", key: "a"), sourceTitle: "T-open",
                             content: .loaded(html: "<t a>", css: nil)))
        return pool
    }()

    /// Every ordered list of up to two pages from the pool.
    static let lists: [[PageItem]] = {
        var lists: [[PageItem]] = [[]]
        for first in pool { lists.append([first]) }
        for first in pool {
            for second in pool { lists.append([first, second]) }
        }
        return lists
    }()

    static let requests: [Request] = [false, true].flatMap { follows in
        [("s", "a"), ("s", "a "), ("s", "A"), ("s", "c"), ("t", "a")].map {
            Request(follows: follows, sourceID: $0.0, key: $0.1)
        }
    }

    static let limits = [1, 2]

    static let indices = [0, 1]

    /// The worlds, built once: (unlisted, not expected), (unlisted,
    /// expected), (listed, not ready), (listed, ready).
    static func worlds() -> [GridWorld] {
        [GridWorld(listed: false, ready: true, expected: false),
         GridWorld(listed: false, ready: true, expected: true),
         GridWorld(listed: true, ready: false, expected: false),
         GridWorld(listed: true, ready: true, expected: false)]
    }

    // MARK: - Reference

    nonisolated static func referencePhase(of page: PageItem) -> PageRepush.Phase {
        switch page.content {
        case .pending: return .waiting
        case .loaded: return .shown
        case .notFound, .unavailable, .loadFailed: return .missing
        }
    }

    nonisolated static func referenceWaits(_ page: PageItem) -> Bool {
        if case .pending = page.content { return true }
        return false
    }

    /// The page with what the source found: under the key found and
    /// labelled with the key asked for after a loose match, filled in
    /// place otherwise.
    static func referenceFilled(_ page: PageItem, _ found: GridWorld.Found) -> PageItem {
        let content = PageContent.loaded(html: found.html, css: nil)
        guard !found.loose else {
            return PageItem(entry: EntryReference(sourceID: page.entry.sourceID, key: found.key),
                            sourceTitle: page.sourceTitle, content: content,
                            resolvedFrom: page.entry.key, origin: page.origin)
        }
        var filled = page
        filled.content = content
        return filled
    }

    /// The front page, when it has `id` and was restored, counts as opened.
    /// Returns whether it changed anything.
    static func referenceMarkOpened(id: String, in pages: inout OpenPages<PageItem>) -> Bool {
        guard let front = pages.pages.first, front.id == id, front.origin == .restored else { return false }
        var opened = front
        opened.origin = .opened
        _ = pages.insertAtFront(opened, id: { $0.id }, resetsCurrent: false)
        return true
    }

    static func referenceOpen(_ request: Request, in list: OpenPages<PageItem>, world: GridWorld,
                              child: Child, counts: inout BranchCounts) -> Record {
        var pages = list
        var page = PageItem(entry: request.entry, sourceTitle: "List")
        if let found = world.find(request.key, in: request.sourceID) {
            page = referenceFilled(page, found)
        }
        if let existing = pages.pages.first(where: { $0.id == page.id }) {
            let decision = PageRepush.decide(open: referencePhase(of: existing), new: referencePhase(of: page))
            if decision.choice == .keepOpen { counts.openKeepsOpen += 1 } else { counts.openTakesNew += 1 }
        } else {
            counts.openNoPage += 1
        }
        let resets = child != .grid
        let pushed = pages.push(page, id: { $0.id }, phase: { referencePhase(of: $0) }, resetsCurrent: resets)
        if referenceMarkOpened(id: pushed.shown.id, in: &pages) { counts.openMarkedOpened += 1 }
        if pushed.evicted > 0 { counts.openEvicted += 1 }
        if pushed.needsResolver { counts.openResolver += 1 }
        if !resets, list.currentIndex == 1, pages.currentIndex == 1 { counts.openStaleIndexKept += 1 }
        return Record(pages, resolver: pushed.needsResolver ? pushed.shown.entry.sourceID : nil,
                      evicted: pushed.evicted, recordedKey: page.entry.key, shown: pushed.shown)
    }

    static func referenceRetries(_ open: PageItem, sourceID: String, world: GridWorld) -> Bool {
        guard PageRepush.decide(open: referencePhase(of: open), new: .waiting).choice == .takeNew else {
            return false
        }
        if open.content == .unavailable { return true }
        return world.listedTitle(sourceID) != nil || world.isExpected(sourceID)
    }

    static func referenceFollow(_ request: Request, in list: OpenPages<PageItem>, world: GridWorld,
                                child: Child, counts: inout BranchCounts) -> Record {
        var pages = list
        let resets = child == .pager
        let sourceID = request.sourceID
        let wantedID = "\(sourceID):\(request.key)"
        let open = pages.pages.first { $0.id == wantedID }
        let retries = open.map { referenceRetries($0, sourceID: sourceID, world: world) } ?? false
        if let open {
            let absent = world.listedTitle(sourceID) == nil && !world.isExpected(sourceID)
            if retries, open.content == .unavailable, absent { counts.unavailableRetriedForAbsentSource += 1 }
            if !retries, referencePhase(of: open) == .missing { counts.missingNotRetried += 1 }
        }
        var resolver: String?
        let evicted: Int
        let recordedKey: String
        let shown: PageItem
        if let open, !retries,
           let moved = pages.bringToFront(withID: wantedID, id: { $0.id }, resetsCurrent: resets) {
            counts.followMoved += 1
            evicted = moved
            if referenceMarkOpened(id: wantedID, in: &pages) { counts.followMarkedOpened += 1 }
            if referenceWaits(open) { resolver = sourceID }
            recordedKey = request.key
            shown = open
        } else {
            if open != nil { counts.followRetried += 1 } else { counts.followBuiltNoPage += 1 }
            let sourceTitle: String
            if let listed = world.listedTitle(sourceID) {
                sourceTitle = listed
                counts.titleFromListing += 1
            } else if let openTitle = pages.pages.first(where: { $0.entry.sourceID == sourceID })?.sourceTitle {
                sourceTitle = openTitle
                counts.titleFromOpenPage += 1
            } else {
                sourceTitle = sourceID
                counts.titleFromID += 1
            }
            var page = PageItem(entry: request.entry, sourceTitle: sourceTitle)
            if let found = world.find(request.key, in: sourceID) {
                page = referenceFilled(page, found)
            } else {
                resolver = sourceID
            }
            recordedKey = page.entry.key
            if open != nil, page.id != wantedID {
                let before = pages.currentIndex
                _ = pages.removePage(withID: wantedID, id: { $0.id })
                counts.followLooseRemoval += 1
                if pages.currentIndex != before { counts.indexMovedByRemoval += 1 }
            }
            evicted = pages.insertAtFront(page, id: { $0.id }, resetsCurrent: resets)
            shown = page
        }
        if evicted > 0 { counts.followEvicted += 1 }
        if resolver != nil { counts.followResolver += 1 }
        if !resets, list.currentIndex == 1, pages.currentIndex == 1 { counts.followStaleIndexKept += 1 }
        return Record(pages, resolver: resolver, evicted: evicted, recordedKey: recordedKey, shown: shown)
    }

    // MARK: - Rewired

    static func rewiredOpen(_ request: Request, in list: OpenPages<PageItem>, world: GridWorld,
                            child: Child) -> Record {
        var pages = list
        let page = world.page(for: request.entry, sourceTitle: "List")
        let outcome = PageOpening.open(page, in: &pages, resetsCurrent: child != .grid)
        return Record(pages, resolver: outcome.needsResolver ? outcome.page.entry.sourceID : nil,
                      evicted: outcome.evicted, recordedKey: page.entry.key, shown: outcome.page)
    }

    static func rewiredFollow(_ request: Request, in list: OpenPages<PageItem>, world: GridWorld,
                              child: Child) -> Record {
        let followed = PageOpening.followLink(to: request.entry, in: list, provider: world,
                                              resetsCurrent: child == .pager)
        return Record(followed.pages, resolver: followed.outcome.needsResolver ? request.sourceID : nil,
                      evicted: followed.outcome.evicted, recordedKey: followed.outcome.page.entry.key,
                      shown: followed.outcome.page)
    }

    // MARK: - Negative controls

    /// The rewired side with exactly one change.
    enum Control: CaseIterable {
        /// Follow without the retry: an open page always moves.
        case n1
        /// Follow that rebuilds a loaded or waiting open page.
        case n2a
        /// Follow without taking out the page left under the link's id.
        case n2b
        /// Follow with the open rule's `resetsCurrent` reading.
        case n2c
        /// Open with a builder that keeps `.notFound` answers.
        case n3
        /// Open without counting a restored page as opened.
        case n4
        /// Follow whose title prefers an open page's over the listing.
        case n5
    }

    /// `step` without taking out a page under the link's id.
    nonisolated static func withoutRemoval(_ step: PageOpening.LinkStep) -> PageOpening.LinkStep {
        switch step {
        case .bringToFront: return step
        case .insert(let page, _): return .insert(page, removing: nil)
        }
    }

    /// The link step with the retry and title rules given.
    static func controlLinkStep(to entry: EntryReference, in pages: OpenPages<PageItem>, world: GridWorld,
                                retries: (PageItem) -> Bool,
                                prefersOpenTitle: Bool) -> PageOpening.LinkStep {
        let wantedID = PageItem.pageID(sourceID: entry.sourceID, key: entry.key)
        let open = pages.pages.first { $0.id == wantedID }
        if let open, !retries(open) {
            return .bringToFront(open)
        }
        let listed = world.listedSource(entry.sourceID)?.title
        let openTitle = pages.pages.first(where: { $0.entry.sourceID == entry.sourceID })?.sourceTitle
        let sourceTitle = (prefersOpenTitle ? openTitle ?? listed : listed ?? openTitle) ?? entry.sourceID
        let page = world.page(for: entry, sourceTitle: sourceTitle)
        return .insert(page, removing: open != nil && page.id != wantedID ? wantedID : nil)
    }

    static func controlFollow(_ step: PageOpening.LinkStep, request: Request, in list: OpenPages<PageItem>,
                              resetsCurrent: Bool) -> Record {
        var pages = list
        let outcome = PageOpening.apply(step, to: &pages, resetsCurrent: resetsCurrent)
        return Record(pages, resolver: outcome.needsResolver ? request.sourceID : nil,
                      evicted: outcome.evicted, recordedKey: outcome.page.entry.key, shown: outcome.page)
    }

    static func control(_ control: Control, _ request: Request, in list: OpenPages<PageItem>,
                        world: GridWorld, child: Child) -> Record {
        let entry = request.entry
        let retry: (PageItem) -> Bool = {
            PageOpening.retries($0, inSource: request.sourceID, provider: world)
        }
        switch control {
        case .n1:
            guard request.follows else { return rewiredOpen(request, in: list, world: world, child: child) }
            let step = controlLinkStep(to: entry, in: list, world: world, retries: { _ in false },
                                       prefersOpenTitle: false)
            return controlFollow(step, request: request, in: list, resetsCurrent: child == .pager)
        case .n2a:
            guard request.follows else { return rewiredOpen(request, in: list, world: world, child: child) }
            let step = controlLinkStep(
                to: entry, in: list, world: world,
                retries: { PageOpening.phase(of: $0.content) != .missing || retry($0) },
                prefersOpenTitle: false)
            return controlFollow(step, request: request, in: list, resetsCurrent: child == .pager)
        case .n2b:
            guard request.follows else { return rewiredOpen(request, in: list, world: world, child: child) }
            let step = withoutRemoval(PageOpening.linkStep(to: entry, in: list, provider: world))
            return controlFollow(step, request: request, in: list, resetsCurrent: child == .pager)
        case .n2c:
            guard request.follows else { return rewiredOpen(request, in: list, world: world, child: child) }
            let step = PageOpening.linkStep(to: entry, in: list, provider: world)
            return controlFollow(step, request: request, in: list, resetsCurrent: child != .grid)
        case .n3:
            guard !request.follows else { return rewiredFollow(request, in: list, world: world, child: child) }
            var page = PageItem(entry: entry, sourceTitle: "List")
            if let answer = world.pageContent(for: entry), answer.content != .pending {
                page = page.filled(with: answer)
            }
            var pages = list
            let outcome = PageOpening.open(page, in: &pages, resetsCurrent: child != .grid)
            return Record(pages, resolver: outcome.needsResolver ? outcome.page.entry.sourceID : nil,
                          evicted: outcome.evicted, recordedKey: page.entry.key, shown: outcome.page)
        case .n4:
            guard !request.follows else { return rewiredFollow(request, in: list, world: world, child: child) }
            let page = world.page(for: entry, sourceTitle: "List")
            var pages = list
            let pushed = pages.push(page, id: { $0.id }, phase: { PageOpening.phase(of: $0.content) },
                                    resetsCurrent: child != .grid)
            let outcome = PageOpening.Outcome(page: pushed.shown, needsResolver: pushed.needsResolver,
                                              evicted: pushed.evicted)
            return Record(pages, resolver: outcome.needsResolver ? outcome.page.entry.sourceID : nil,
                          evicted: outcome.evicted, recordedKey: page.entry.key, shown: outcome.page)
        case .n5:
            guard request.follows else { return rewiredOpen(request, in: list, world: world, child: child) }
            let step = controlLinkStep(to: entry, in: list, world: world, retries: retry,
                                       prefersOpenTitle: true)
            return controlFollow(step, request: request, in: list, resetsCurrent: child == .pager)
        }
    }

    // MARK: - The grid

    /// Runs `body` on every case, in a fixed order, until it returns false.
    /// Returns how many cases ran.
    @discardableResult
    static func forEachCase(_ body: (Request, OpenPages<PageItem>, GridWorld, Child) -> Bool) -> Int {
        let worlds = worlds()
        var count = 0
        for pages in lists {
            for index in indices {
                for limit in limits {
                    var list = OpenPages<PageItem>(limit: limit)
                    list.restore(pages, currentIndex: index)
                    for world in worlds {
                        for child in Child.allCases {
                            for request in requests {
                                count += 1
                                if !body(request, list, world, child) { return count }
                            }
                        }
                    }
                }
            }
        }
        return count
    }

    static func describe(_ request: Request, _ list: OpenPages<PageItem>, _ world: GridWorld,
                         _ child: Child) -> String {
        let pages = list.pages.map { "\($0.id) \($0.content) \($0.origin)" }
        return "\(request.follows ? "follow" : "open") \(request.sourceID):\(request.key) "
            + "in \(pages) index \(list.currentIndex) limit \(list.limit) "
            + "listed \(world.listed) ready \(world.ready) expected \(world.expected) child \(child)"
    }

    @Test("PageOpening matches the restated rules on every case")
    func matchesRestatement() {
        var counts = BranchCounts()
        var mismatches: [String] = []
        let count = Self.forEachCase { request, list, world, child in
            let reference = request.follows
                ? Self.referenceFollow(request, in: list, world: world, child: child, counts: &counts)
                : Self.referenceOpen(request, in: list, world: world, child: child, counts: &counts)
            let rewired = request.follows
                ? Self.rewiredFollow(request, in: list, world: world, child: child)
                : Self.rewiredOpen(request, in: list, world: world, child: child)
            if reference != rewired {
                mismatches.append("\(Self.describe(request, list, world, child))\n"
                    + "  reference \(reference)\n  rewired   \(rewired)")
            }
            return mismatches.count < 20
        }

        #expect(mismatches.isEmpty, "\(mismatches.joined(separator: "\n"))")
        #expect(Self.lists.count == 241)
        #expect(count == 115_680)
        let missed = counts.all.filter { $0.1 < 1 }.map(\.0)
        #expect(missed.isEmpty, "branches never taken: \(missed)")
    }

    @Test("Each negative control differs somewhere")
    func negativeControlsDiffer() {
        var unchanged: [Control] = []
        for control in Control.allCases {
            var counts = BranchCounts()
            var differs = false
            Self.forEachCase { request, list, world, child in
                let reference = request.follows
                    ? Self.referenceFollow(request, in: list, world: world, child: child, counts: &counts)
                    : Self.referenceOpen(request, in: list, world: world, child: child, counts: &counts)
                let changed = Self.control(control, request, in: list, world: world, child: child)
                differs = reference != changed
                return !differs
            }
            if !differs { unchanged.append(control) }
        }
        #expect(unchanged.isEmpty, "controls that match the restatement: \(unchanged)")
    }
}
