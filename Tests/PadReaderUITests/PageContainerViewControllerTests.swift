#if os(iOS)
import Combine
import Foundation
import Testing
import UIKit
import PadReaderCore
@testable import PadReaderUI

/// Pins the page container: which child shows the pages in each width and
/// the position handed between them, the watch that fills, fails or closes
/// waiting pages, links and jump searches from inside pages and what they
/// record, the page limit, the appearance shared by every container, zoom
/// per container, pages moved to other windows, the open hooks, keyboard
/// commands, and diagnostics written only after each pass over the pages.
///
/// Every test hosts its containers in windows of its own, forces their
/// width through a parent, and tears the windows down at its end.
@MainActor
@Suite(.serialized)
struct PageContainerViewControllerTests {

    // MARK: - Helpers

    private let provider = FakePageContentProvider()
    private let environment = FakePageEnvironment()

    private static let letters = FakeReferenceDomain.letters
    private static let ledgers = FakeReferenceDomain.ledgers
    /// Four papers with four distinct ids.
    private static let harbour = letters.papers[0]
    private static let reply = letters.papers[2]
    private static let march = ledgers.papers[0]
    private static let midsummer = ledgers.papers[1]

    private func makeContainer(compact: Bool = false, pageLimit: Int = 10,
                               environment: FakePageEnvironment? = nil) -> RecordingPageContainer {
        RecordingPageContainer(provider: provider, environment: environment ?? self.environment,
                               pageLimit: pageLimit, appearance: .system,
                               servesCompactLayout: compact)
    }

    private static func loaded(_ paper: FakeReferenceDomain.Paper,
                               in box: FakeReferenceDomain.Box) -> PageItem {
        FakeReferenceDomain.page(paper, in: box, content: .loaded(html: "<p>\(paper.title)</p>", css: nil))
    }

    private static func waiting(_ paper: FakeReferenceDomain.Paper, in box: FakeReferenceDomain.Box,
                                origin: PageOrigin = .opened) -> PageItem {
        var page = FakeReferenceDomain.page(paper, in: box, content: .pending)
        page.origin = origin
        return page
    }

    private static func id(_ paper: FakeReferenceDomain.Paper, in box: FakeReferenceDomain.Box) -> String {
        PageItem.pageID(sourceID: box.id, key: paper.key)
    }

    private static func turns(_ count: Int) async {
        for _ in 0..<count { await mainQueueTurn() }
    }

    private static func shows(_ child: UIViewController, in container: PageContainerViewController) -> Bool {
        container.children.contains { $0 === child }
    }

    /// The position of the first diagnostic ending with `suffix`.
    private static func line(_ suffix: String, in container: RecordingPageContainer) -> Int? {
        container.logLines.firstIndex { $0.hasSuffix(suffix) }
    }

    /// The pages the grid's collection view holds, in order: the list
    /// last handed to it.
    private static func gridItems(of container: PageContainerViewController) throws -> [PageItem] {
        let collectionView = try #require(PageInspection.collectionView(in: container.grid.view))
        let dataSource = try #require(
            collectionView.dataSource as? UICollectionViewDiffableDataSource<Int, PageItem>)
        return dataSource.snapshot().itemIdentifiers
    }

    // MARK: - Children

    @Test("Opening in regular width shows the page at the grid's front and donates its activity")
    func openRegular() throws {
        let container = makeContainer()
        let (window, _) = hostContainer(container, compact: false)
        defer { withExtendedLifetime(container) { tearDown(window) } }
        environment.resetRecords()

        let first = Self.loaded(Self.harbour, in: Self.letters)
        let second = Self.loaded(Self.march, in: Self.ledgers)
        container.openPage(first, animated: false)
        #expect(environment.activityRequests == [.init(pageID: first.id, sessionID: nil)])
        container.openPage(second, animated: false)

        #expect(Self.shows(container.grid, in: container))
        #expect(!Self.shows(container.pager, in: container))
        #expect(container.allPages.map(\.id) == [second.id, first.id])
        let collectionView = try #require(PageInspection.collectionView(in: container.grid.view))
        #expect(collectionView.numberOfItems(inSection: 0) == 2)
        #expect(environment.activityRequests == [.init(pageID: first.id, sessionID: nil),
                                                 .init(pageID: second.id, sessionID: nil)])
        #expect(container.userActivity?.userInfo?["path"] as? String == Self.march.key)
    }

    @Test("In compact width the pager shows the page opened last, at index 0")
    func openCompact() throws {
        let container = makeContainer(compact: true)
        let (window, _) = hostContainer(container, compact: true, size: CGSize(width: 400, height: 700))
        defer { withExtendedLifetime(container) { tearDown(window) } }

        let first = Self.loaded(Self.harbour, in: Self.letters)
        let second = Self.loaded(Self.reply, in: Self.letters)
        container.openPage(first, animated: false)
        container.pager.showPage(at: 0)
        container.openPage(second, animated: false)

        #expect(Self.shows(container.pager, in: container))
        #expect(!Self.shows(container.grid, in: container))
        #expect(container.allPages.map(\.id) == [second.id, first.id])
        #expect(container.pager.currentPageIndex == 0)
        #expect(container.currentPageIndex == 0)
        let collectionView = try #require(PageInspection.collectionView(in: container.pager.view))
        #expect(collectionView.numberOfItems(inSection: 0) == 2)
    }

    @Test("Changing the width hands the pager's page to the grid, and the grid's page back to the pager")
    func widthChange() async throws {
        let container = makeContainer()
        let (window, parent) = hostContainer(container, compact: true)
        defer { withExtendedLifetime(container) { tearDown(window) } }
        for page in [Self.loaded(Self.harbour, in: Self.letters),
                     Self.loaded(Self.march, in: Self.ledgers),
                     Self.loaded(Self.reply, in: Self.letters)] {
            container.openPage(page, animated: false)
        }
        container.pager.showPage(at: 2)
        #expect(container.currentPageIndex == 2)

        setWidth(compact: false, of: container, in: parent)
        try await PageInspection.waitUntil { Self.shows(container.grid, in: container) }
        #expect(!Self.shows(container.pager, in: container))
        #expect(!container.logLines(endingWith: "refreshActiveChild: 3 pages, activeChild=grid, pagerIdx=2").isEmpty)
        #expect(container.currentPageIndex == (container.grid.visiblePageIndex ?? 0))

        let collectionView = try #require(PageInspection.collectionView(in: container.grid.view))
        collectionView.layoutIfNeeded()
        container.grid.scroll(to: container.allPages[1], animated: false)
        collectionView.layoutIfNeeded()
        let shown = try #require(container.grid.visiblePageIndex)
        #expect(shown == 1)
        #expect(container.currentPageIndex == shown)

        setWidth(compact: true, of: container, in: parent)
        try await PageInspection.waitUntil { Self.shows(container.pager, in: container) }
        #expect(container.pager.currentPageIndex == shown)
        #expect(container.currentPageIndex == shown)
        #expect(!container.logLines(endingWith: "refreshActiveChild: 3 pages, activeChild=pager, pagerIdx=\(shown)").isEmpty)
    }

    // MARK: - Waiting pages

    @Test("A page whose source is opening fills when the source becomes ready")
    func opensThenFills() async throws {
        let container = makeContainer()
        let (window, _) = hostContainer(container, compact: false)
        defer { withExtendedLifetime(container) { tearDown(window) } }
        provider.closed = [Self.letters.id]

        let entry = EntryReference(sourceID: Self.letters.id, key: Self.reply.key)
        container.openPage(provider.page(for: entry, sourceTitle: Self.letters.title), animated: false)
        await Self.turns(2)
        #expect(container.allPages.first?.content == .pending)

        provider.closed = []
        provider.sourceChanged(Self.letters.id)
        await Self.turns(2)

        let waited = try #require(Self.line("] Pending on box-letters: keepWaiting", in: container))
        let resolved = try #require(Self.line("] Pending on box-letters: resolve", in: container))
        let filled = try #require(Self.line("Loaded waiting page: \(Self.reply.key) from box-letters", in: container))
        #expect(waited < resolved)
        #expect(resolved < filled)
        #expect(container.allPages.first?.content == .loaded(html: "<p>\(Self.reply.title)</p>", css: nil))
    }

    @Test("A page whose source fails to open is marked failed, and the grid shows it so")
    func sourceFails() async throws {
        let container = makeContainer()
        let (window, _) = hostContainer(container, compact: false)
        defer { withExtendedLifetime(container) { tearDown(window) } }
        provider.failed = [Self.letters.id]

        container.openPage(Self.waiting(Self.reply, in: Self.letters), animated: false)
        #expect(try Self.gridItems(of: container).map(\.content) == [.pending])
        await Self.turns(2)

        #expect(container.logLines(endingWith: "] Pending on box-letters: giveUp").count == 1)
        #expect(container.logLines.contains("Source failed to load: \(Self.reply.key) in box-letters"))
        #expect(container.allPages.first?.content == .loadFailed)
        #expect(try Self.gridItems(of: container).map(\.content) == [.loadFailed])
    }

    @Test("When a source leaves, an opened page says so and stays, a restored one closes, and an emptied list is reported once")
    func sourceLeaves() async throws {
        let container = makeContainer()
        let (window, _) = hostContainer(container, compact: false)
        let emptied = makeContainer()
        let (emptiedWindow, _) = hostContainer(emptied, compact: false)
        defer { withExtendedLifetime([container, emptied]) { tearDown(window, emptiedWindow) } }
        var emptiedCalls = 0
        container.onPagesEmptied = { emptiedCalls += 1 }
        provider.closed = [Self.letters.id]

        let opened = Self.waiting(Self.reply, in: Self.letters, origin: .opened)
        let restored = Self.waiting(Self.harbour, in: Self.letters, origin: .restored)
        let other = Self.loaded(Self.march, in: Self.ledgers)
        container.restorePages([opened, restored, other], currentIndex: 0)
        await Self.turns(2)
        #expect(container.logLines(endingWith: "] Pending on box-letters: keepWaiting").count == 1)

        provider.listed[Self.letters.id] = nil
        provider.libraryChanged()
        await Self.turns(2)

        #expect(container.logLines(endingWith: "] Pending on box-letters: sourceGone").count == 1)
        #expect(container.logLines.contains("Source not present: \(Self.reply.key) in box-letters"))
        #expect(container.logLines.contains(
            "Removing orphaned page: \(Self.harbour.key) (source box-letters not present)"))
        #expect(container.allPages.map(\.id) == [opened.id, other.id])
        #expect(container.allPages.first?.content == .unavailable)
        #expect(emptiedCalls == 0)

        // Only restored pages of the gone source: the list ends up empty.
        var emptiedCount = 0
        emptied.onPagesEmptied = { emptiedCount += 1 }
        emptied.restorePages([restored], currentIndex: 0)
        await Self.turns(2)
        #expect(emptied.allPages.isEmpty)
        #expect(emptiedCount == 1)
    }

    @Test("A replaced source is followed to its new instance")
    func replacedSource() async throws {
        let container = makeContainer()
        let (window, _) = hostContainer(container, compact: false)
        defer { withExtendedLifetime(container) { tearDown(window) } }
        provider.closed = [Self.letters.id]

        container.openPage(Self.waiting(Self.reply, in: Self.letters), animated: false)
        await Self.turns(2)
        #expect(container.logLines(endingWith: "] Pending on box-letters: keepWaiting").count == 1)

        provider.replace(Self.letters.id)
        provider.libraryChanged()
        await Self.turns(2)
        #expect(container.logLines(endingWith: "] Pending on box-letters: keepWaiting").count == 2)
        #expect(provider.requests.filter { $0 == .changes(Self.letters.id) }.count == 2)

        // The earlier instance is not followed.
        provider.sourceChanged(Self.letters.id, instance: 1)
        await Self.turns(2)
        #expect(container.logLines(endingWith: "] Pending on box-letters: keepWaiting").count == 2)
        #expect(container.logLines(endingWith: "] Pending on box-letters: resolve").isEmpty)

        provider.closed = []
        provider.sourceChanged(Self.letters.id)
        await Self.turns(2)
        #expect(container.logLines(endingWith: "] Pending on box-letters: resolve").count == 1)
        #expect(container.allPages.first?.content == .loaded(html: "<p>\(Self.reply.title)</p>", css: nil))
    }

    @Test("Content that arrives later fills its page when it arrives, without asking in a loop")
    func asynchronousContent() async throws {
        let container = makeContainer()
        let (window, _) = hostContainer(container, compact: false)
        defer { withExtendedLifetime(container) { tearDown(window) } }
        provider.defersContent = true
        let source = Self.letters.id
        let entry = EntryReference(sourceID: source, key: Self.reply.key)

        let mark = provider.requests.count
        container.openPage(provider.page(for: entry, sourceTitle: Self.letters.title), animated: false)
        await Self.turns(4)

        let page = try #require(container.allPages.first)
        #expect(page.content == .pending)
        #expect(page.title == Self.reply.title)
        // Open; the first check; the fill asks again; the watch follows the
        // instance without checking at once.
        #expect(Array(provider.requests[mark...]) == [
            .content(entry), .listed(source), .changes(source),
            .content(entry), .listed(source), .changes(source),
        ])

        provider.completeFetches()
        provider.sourceChanged(source)
        await Self.turns(2)

        let requests = Array(provider.requests[mark...])
        #expect(Array(requests.suffix(2)) == [.listed(source), .content(entry)])
        #expect(requests.filter { $0 == .content(entry) }.count == 3)
        #expect(container.allPages.first?.content == .loaded(html: "<p>\(Self.reply.title)</p>", css: nil))
    }

    @Test("A page opened while its source's content is still to come is decided without any change")
    func missingPageWhileContentIsToCome() async throws {
        let container = makeContainer()
        let (window, _) = hostContainer(container, compact: false)
        defer { withExtendedLifetime(container) { tearDown(window) } }
        provider.defersContent = true
        let source = Self.letters.id
        let entry = EntryReference(sourceID: source, key: Self.reply.key)
        container.openPage(provider.page(for: entry, sourceTitle: Self.letters.title), animated: false)
        await Self.turns(4)
        // The fill left the page waiting, so the watch follows the instance
        // without checking at once.
        #expect(container.allPages.first?.content == .pending)
        #expect(container.logLines.filter { $0.hasSuffix("] Pending on \(source): resolve") }.count == 1)

        let absent = EntryReference(sourceID: source, key: "1999/12/31-absent.txt")
        container.openPage(provider.page(for: absent, sourceTitle: Self.letters.title), animated: false)
        #expect(container.allPages.first?.content == .pending)
        await Self.turns(2)

        #expect(container.logLines.filter { $0.hasSuffix("] Pending on \(source): resolve") }.count == 2)
        #expect(Self.line("Key not found: \(absent.key) in \(source)", in: container) != nil)
        let missing = try #require(container.allPages.first)
        #expect(missing.entry == absent)
        #expect(missing.content == .notFound)
        #expect(container.allPages.last?.content == .pending)
    }

    @Test("The fill reads every answer before it changes the list, so a provider may read the container while it answers")
    func providerReadsContainer() async throws {
        let reading = ContainerReadingProvider(base: provider)
        let container = RecordingPageContainer(provider: reading, environment: environment,
                                               pageLimit: 10, appearance: .system)
        reading.container = container
        let (window, _) = hostContainer(container, compact: false)
        defer { withExtendedLifetime(container) { tearDown(window) } }
        provider.closed = [Self.letters.id]

        let waiting = Self.waiting(Self.reply, in: Self.letters)
        container.openPage(Self.loaded(Self.march, in: Self.ledgers), animated: false)
        container.openPage(waiting, animated: false)
        await Self.turns(2)
        #expect(container.logLines(endingWith: "] Pending on box-letters: keepWaiting").count == 1)
        #expect(reading.pagesSeen.isEmpty)

        provider.closed = []
        provider.sourceChanged(Self.letters.id)
        await Self.turns(2)

        #expect(container.logLines(endingWith: "] Pending on box-letters: resolve").count == 1)
        // The provider answers while the page still waits in the list.
        #expect(reading.pagesSeen == [[waiting.id, Self.id(Self.march, in: Self.ledgers)]])
        #expect(container.allPages.first?.content == .loaded(html: "<p>\(Self.reply.title)</p>", css: nil))
    }

    // MARK: - Links and searches

    @Test("A link followed in the grid or the pager opens its page and records it under the link's source and the search scope")
    func followLinks() throws {
        let container = makeContainer()
        let (window, _) = hostContainer(container, compact: false)
        defer { withExtendedLifetime(container) { tearDown(window) } }
        let scope = LookupScope.collection(FakeReferenceDomain.everything.id)
        container.lookupScope = scope
        container.openPage(Self.loaded(Self.harbour, in: Self.letters), animated: false)
        let grid = container.grid

        grid.delegate?.pageGrid(grid, didFollowLinkToEntry: Self.reply.key, fragment: "p2",
                                inSource: Self.letters.id)
        #expect(container.logLines.contains("Entry link (grid): \(Self.reply.key)#p2 in box-letters"))
        #expect(container.allPages.first?.id == Self.id(Self.reply, in: Self.letters))

        // A loose key records the key the source found.
        grid.delegate?.pageGrid(grid, didFollowLinkToEntry: "ledger-a/folio-003", fragment: nil,
                                inSource: Self.ledgers.id)
        #expect(container.allPages.first?.id == Self.id(Self.march, in: Self.ledgers))

        let pager = container.pager
        pager.delegate?.pagePager(pager, didFollowLinkToEntry: Self.harbour.key, fragment: nil,
                                  inSource: Self.letters.id)
        #expect(container.logLines.contains("Entry link (pager): \(Self.harbour.key) in box-letters"))
        #expect(container.allPages.first?.id == Self.id(Self.harbour, in: Self.letters))

        #expect(container.opened == [
            .init(pageID: Self.id(Self.reply, in: Self.letters), sourceID: Self.letters.id, scope: scope),
            .init(pageID: Self.id(Self.march, in: Self.ledgers), sourceID: Self.ledgers.id, scope: scope),
            .init(pageID: Self.id(Self.harbour, in: Self.letters), sourceID: Self.letters.id, scope: scope),
        ])
    }

    @Test("A link to a page whose source is opening watches the source, and the page fills when the source is ready")
    func linkWhileSourceOpens() async throws {
        let container = makeContainer()
        let (window, _) = hostContainer(container, compact: false)
        defer { withExtendedLifetime(container) { tearDown(window) } }
        provider.closed = [Self.letters.id]
        container.openPage(Self.loaded(Self.march, in: Self.ledgers), animated: false)
        let grid = container.grid

        grid.delegate?.pageGrid(grid, didFollowLinkToEntry: Self.reply.key, fragment: nil,
                                inSource: Self.letters.id)
        #expect(container.allPages.first?.id == Self.id(Self.reply, in: Self.letters))
        #expect(container.allPages.first?.content == .pending)
        await Self.turns(2)
        #expect(container.logLines(endingWith: "] Pending on box-letters: keepWaiting").count == 1)

        provider.closed = []
        provider.sourceChanged(Self.letters.id)
        await Self.turns(2)

        #expect(container.logLines(endingWith: "] Pending on box-letters: resolve").count == 1)
        #expect(container.allPages.first?.content == .loaded(html: "<p>\(Self.reply.title)</p>", css: nil))
    }

    @Test("A jump search opens and records the page it leads to under the search scope; a selection that leads nowhere goes to onJumpSearchFallback")
    func jumpSearch() throws {
        let container = makeContainer()
        let (window, _) = hostContainer(container, compact: false)
        defer { withExtendedLifetime(container) { tearDown(window) } }
        var handedOn: [String] = []
        container.onJumpSearchFallback = { handedOn.append($0) }
        let scope = LookupScope.collection(FakeReferenceDomain.everything.id)
        container.lookupScope = scope
        container.openPage(Self.loaded(Self.harbour, in: Self.letters), animated: false)
        let grid = container.grid

        grid.delegate?.pageGrid(grid, didRequestSearchFor: Self.reply.title, inSource: Self.letters.id)
        #expect(container.allPages.first?.id == Self.id(Self.reply, in: Self.letters))
        #expect(container.opened == [
            .init(pageID: Self.id(Self.reply, in: Self.letters), sourceID: Self.letters.id, scope: scope),
        ])
        #expect(handedOn.isEmpty)

        grid.delegate?.pageGrid(grid, didRequestSearchFor: "Nothing by that name", inSource: Self.letters.id)
        #expect(handedOn == ["Nothing by that name"])
        #expect(container.opened.count == 1)
        #expect(container.allPages.count == 2)
    }

    // MARK: - Page limit

    @Test("Lowering the page limit takes pages off the end and redraws, and reports an empty list only when no page is left")
    func lowerLimit() throws {
        let container = makeContainer()
        let (window, _) = hostContainer(container, compact: false)
        defer { withExtendedLifetime(container) { tearDown(window) } }
        var emptiedCalls = 0
        container.onPagesEmptied = { emptiedCalls += 1 }
        let last = Self.loaded(Self.reply, in: Self.letters)
        container.openPage(Self.loaded(Self.harbour, in: Self.letters), animated: false)
        container.openPage(Self.loaded(Self.march, in: Self.ledgers), animated: false)
        container.openPage(last, animated: false)
        #expect(try Self.gridItems(of: container).count == 3)

        container.pageLimit = 1
        #expect(container.pageLimit == 1)
        #expect(container.allPages.map(\.id) == [last.id])
        #expect(try Self.gridItems(of: container).map(\.id) == [last.id])
        #expect(container.logLines(endingWith: "] Evicted 2 oldest pages (capacity: 1)").count == 1)
        #expect(emptiedCalls == 0)

        container.pageLimit = 0
        #expect(container.allPages.isEmpty)
        #expect(try Self.gridItems(of: container).isEmpty)
        #expect(container.logLines(endingWith: "] Evicted 1 oldest pages (capacity: 0)").count == 1)
        #expect(emptiedCalls == 1)
    }

    // MARK: - Appearance and zoom

    @Test("An appearance chosen in one container is stored once and shown by every container")
    func sharedAppearance() async throws {
        let first = makeContainer()
        let second = makeContainer(environment: FakePageEnvironment())
        let (firstWindow, _) = hostContainer(first, compact: false, style: .light)
        let (secondWindow, _) = hostContainer(second, compact: false, style: .light)
        defer { withExtendedLifetime([first, second]) { tearDown(firstWindow, secondWindow) } }
        #expect(first.appearanceMode == .system)
        #expect(second.appearanceMode == .system)

        first.toggleAppearance()
        #expect(first.storedAppearances == [.dark])
        #expect(second.storedAppearances.isEmpty)

        try await PageInspection.waitUntil { first.appearanceMode == .dark && second.appearanceMode == .dark }
        #expect(first.appearanceMode == .dark)
        #expect(second.appearanceMode == .dark)
        #expect(firstWindow.overrideUserInterfaceStyle == .dark)
        #expect(secondWindow.overrideUserInterfaceStyle == .dark)
        #expect(first.storedAppearances == [.dark])
        #expect(second.storedAppearances.isEmpty)
    }

    @Test("Zoom is per container: each starts at its own layout's step and stores only its own changes")
    func zoomPerContainer() throws {
        let compactEnvironment = FakePageEnvironment()
        compactEnvironment.initialZoomLevels = [.grid: 75, .pager: 150]
        let regularEnvironment = FakePageEnvironment()
        regularEnvironment.initialZoomLevels = [.grid: 50, .pager: 200]
        let compact = makeContainer(compact: true, environment: compactEnvironment)
        let regular = makeContainer(environment: regularEnvironment)
        let (compactWindow, _) = hostContainer(compact, compact: true, size: CGSize(width: 400, height: 700))
        let (regularWindow, _) = hostContainer(regular, compact: false)
        defer { withExtendedLifetime([compact, regular]) { tearDown(compactWindow, regularWindow) } }

        // Nothing while no page is open.
        compact.zoomIn()
        regular.zoomOut()
        regular.resetZoom()
        #expect(compact.storedZoomLevels.isEmpty)
        #expect(regular.storedZoomLevels.isEmpty)

        compact.openPage(Self.loaded(Self.reply, in: Self.letters), animated: false)
        regular.openPage(Self.loaded(Self.march, in: Self.ledgers), animated: false)
        compact.zoomIn()
        #expect(compact.storedZoomLevels == [175])
        #expect(regular.storedZoomLevels.isEmpty)
        regular.zoomIn()
        #expect(regular.storedZoomLevels == [75])
        regular.resetZoom()
        #expect(regular.storedZoomLevels == [75, ZoomLevel.defaultLevel])
        #expect(compact.storedZoomLevels == [175])
        #expect(compact.logLines.contains("Zoom level: 175%"))
    }

    // MARK: - Open hooks and other windows

    @Test("A page moved out of this window closes only when the session ids match")
    func movedPage() throws {
        let container = makeContainer()
        let (window, _) = hostContainer(container, compact: false)
        defer { withExtendedLifetime(container) { tearDown(window) } }
        let kept = Self.loaded(Self.harbour, in: Self.letters)
        let moved = Self.loaded(Self.reply, in: Self.letters)
        container.openPage(kept, animated: false)
        container.openPage(moved, animated: false)

        container.removeMovedPage(id: moved.id, sourceSessionID: "desk-1", currentSessionID: "desk-2")
        container.removeMovedPage(id: moved.id, sourceSessionID: nil, currentSessionID: "desk-1")
        container.removeMovedPage(id: moved.id, sourceSessionID: "desk-1", currentSessionID: nil)
        container.removeMovedPage(id: nil, sourceSessionID: "desk-1", currentSessionID: "desk-1")
        container.removeMovedPage(id: "box-none:absent.txt", sourceSessionID: "desk-1", currentSessionID: "desk-1")
        #expect(container.allPages.map(\.id) == [moved.id, kept.id])
        #expect(container.logLines(endingWith: "Removed dragged page: \(moved.id)").isEmpty)

        container.removeMovedPage(id: moved.id, sourceSessionID: "desk-1", currentSessionID: "desk-1")
        #expect(container.allPages.map(\.id) == [kept.id])
        #expect(container.logLines(endingWith: "] Removed dragged page: \(moved.id)").count == 1)
    }

    @Test("The moved-page notification closes the page named under its key in the window it names, redraws, and reports an emptied list once")
    func movedPageNotification() async throws {
        let container = makeContainer()
        let (window, _) = hostContainer(container, compact: false)
        defer { withExtendedLifetime(container) { tearDown(window) } }
        let session = "desk-\(UUID().uuidString)"
        container.sessionID = session
        var emptiedCalls = 0
        container.onPagesEmptied = { emptiedCalls += 1 }
        let kept = Self.loaded(Self.harbour, in: Self.letters)
        let moved = Self.loaded(Self.reply, in: Self.letters)
        container.openPage(kept, animated: false)
        container.openPage(moved, animated: false)
        func post(_ pageID: String, from sourceSessionID: String) {
            NotificationCenter.default.post(
                name: .readerPageMovedToNewScene, object: nil,
                userInfo: [ReaderNotificationKey.pageID: pageID,
                           ReaderNotificationKey.sourceSessionID: sourceSessionID])
        }

        // Another window's page: nothing closes here.
        post(moved.id, from: "desk-\(UUID().uuidString)")
        await Self.turns(2)
        #expect(container.allPages.map(\.id) == [moved.id, kept.id])

        post(moved.id, from: session)
        await Self.turns(2)
        #expect(container.allPages.map(\.id) == [kept.id])
        #expect(try Self.gridItems(of: container).map(\.id) == [kept.id])
        #expect(container.logLines(endingWith: "] Removed dragged page: \(moved.id)").count == 1)
        #expect(emptiedCalls == 0)

        post(kept.id, from: session)
        await Self.turns(2)
        #expect(container.allPages.isEmpty)
        #expect(try Self.gridItems(of: container).isEmpty)
        #expect(emptiedCalls == 1)
    }

    @Test("Closing a page through the grid redraws, and closing the last one reports an empty list once")
    func closeThroughGrid() throws {
        let container = makeContainer()
        let (window, _) = hostContainer(container, compact: false)
        defer { withExtendedLifetime(container) { tearDown(window) } }
        var emptiedCalls = 0
        container.onPagesEmptied = { emptiedCalls += 1 }
        let first = Self.loaded(Self.harbour, in: Self.letters)
        let second = Self.loaded(Self.march, in: Self.ledgers)
        container.openPage(first, animated: false)
        container.openPage(second, animated: false)
        let grid = container.grid

        grid.delegate?.pageGrid(grid, didClose: second)
        #expect(container.allPages.map(\.id) == [first.id])
        #expect(try Self.gridItems(of: container).map(\.id) == [first.id])
        #expect(emptiedCalls == 0)

        grid.delegate?.pageGrid(grid, didClose: first)
        #expect(container.allPages.isEmpty)
        #expect(try Self.gridItems(of: container).isEmpty)
        #expect(emptiedCalls == 1)
    }

    @Test("A page sent to a new window closes here only when the window opened")
    func newWindow() throws {
        let container = makeContainer()
        let (window, _) = hostContainer(container, compact: false)
        defer { withExtendedLifetime(container) { tearDown(window) } }
        let page = Self.loaded(Self.reply, in: Self.letters)
        let other = Self.loaded(Self.march, in: Self.ledgers)
        container.openPage(page, animated: false)
        container.openPage(other, animated: false)
        let grid = container.grid

        container.opensNewWindows = false
        grid.delegate?.pageGrid(grid, didRequestNewWindowFor: page)
        #expect(container.newWindowPages == [page.id])
        #expect(container.allPages.map(\.id) == [other.id, page.id])

        container.opensNewWindows = true
        grid.delegate?.pageGrid(grid, didRequestNewWindowFor: page)
        #expect(container.newWindowPages == [page.id, page.id])
        #expect(container.allPages.map(\.id) == [other.id])
    }

    @Test("Links the pages hand back reach handleInterceptedLink from the grid and from the pager")
    func interceptedLinks() throws {
        let container = makeContainer()
        let (window, _) = hostContainer(container, compact: false)
        defer { withExtendedLifetime(container) { tearDown(window) } }
        let page = Self.loaded(Self.reply, in: Self.letters)
        container.openPage(page, animated: false)
        let url = try #require(URL(string: "archive-audio://box-letters/reading.wav"))

        container.grid.delegate?.pageGrid(container.grid, didInterceptLink: url, scheme: "archive-audio", on: page)
        container.pager.delegate?.pagePager(container.pager, didInterceptLink: url, scheme: "archive-audio", on: page)
        #expect(container.interceptedLinks == [
            .init(url: url, scheme: "archive-audio", pageID: page.id),
            .init(url: url, scheme: "archive-audio", pageID: page.id),
        ])
    }

    // MARK: - Keyboard commands

    @Test("The page commands page through the pager in compact width, scroll the list one screen in regular width, and do nothing in columns or grid")
    func keyboardPaging() throws {
        let compact = makeContainer(compact: true)
        let (compactWindow, _) = hostContainer(compact, compact: true, size: CGSize(width: 400, height: 700))
        let regular = makeContainer()
        let (regularWindow, _) = hostContainer(regular, compact: false)
        defer { withExtendedLifetime([compact, regular]) { tearDown(compactWindow, regularWindow) } }

        compact.openPage(Self.loaded(Self.harbour, in: Self.letters), animated: false)
        compact.openPage(Self.loaded(Self.reply, in: Self.letters), animated: false)
        compact.nextPageShortcut()
        #expect(compact.pager.currentPageIndex == 1)
        #expect(compact.currentPageIndex == 1)
        compact.previousPageShortcut()
        #expect(compact.currentPageIndex == 0)

        for page in [Self.loaded(Self.harbour, in: Self.letters),
                     Self.loaded(Self.march, in: Self.ledgers),
                     Self.loaded(Self.reply, in: Self.letters)] {
            regular.openPage(page, animated: false)
        }
        regularWindow.layoutIfNeeded()

        // Columns and grid: nothing.
        regular.nextPageShortcut()
        regular.previousPageShortcut()
        regular.switchLayout(to: .grid)
        regular.nextPageShortcut()
        regular.previousPageShortcut()
        #expect(regular.listPagingCalls.isEmpty)

        // List: each command asks the grid for one animated screen among
        // the open pages. A package test bundle runs no scroll animations,
        // so the grid's own test pins the screen arithmetic, scrolling
        // without animation.
        regular.switchLayout(to: .list)
        regular.nextPageShortcut()
        #expect(regular.listPagingCalls == [.init(direction: 1, count: 3, animated: true)])
        regular.previousPageShortcut()
        #expect(regular.listPagingCalls == [.init(direction: 1, count: 3, animated: true),
                                            .init(direction: -1, count: 3, animated: true)])
    }

    @Test("Commands are claimed only by the container matching the layout")
    func claimedCommands() throws {
        let compact = makeContainer(compact: true)
        let (compactWindow, _) = hostContainer(compact, compact: true, size: CGSize(width: 400, height: 700))
        let regular = makeContainer()
        let (regularWindow, _) = hostContainer(regular, compact: false)
        defer { withExtendedLifetime([compact, regular]) { tearDown(compactWindow, regularWindow) } }
        for container in [compact, regular] {
            container.openPage(Self.loaded(Self.harbour, in: Self.letters), animated: false)
            container.openPage(Self.loaded(Self.reply, in: Self.letters), animated: false)
        }
        let find = #selector(PageContainerViewController.handleFindShortcut)
        let previous = #selector(PageContainerViewController.previousPageShortcut)
        let next = #selector(PageContainerViewController.nextPageShortcut)

        // Outside a split view nothing is collapsed: the compact layout's
        // container claims nothing.
        #expect(!compact.canPerformAction(find, withSender: nil))
        #expect(!compact.canPerformAction(previous, withSender: nil))
        #expect(!compact.canPerformAction(next, withSender: nil))

        if #available(iOS 16, *) {
            #expect(regular.canPerformAction(find, withSender: nil))
        }
        #expect(!regular.canPerformAction(previous, withSender: nil))
        #expect(!regular.canPerformAction(next, withSender: nil))
        regular.switchLayout(to: .list)
        #expect(regular.canPerformAction(previous, withSender: nil))
        #expect(regular.canPerformAction(next, withSender: nil))
    }

    // MARK: - Watches across hand-overs

    @Test("stopWatchingSources leaves waiting pages alone after their source becomes ready")
    func stopWatching() async throws {
        let container = makeContainer()
        let (window, _) = hostContainer(container, compact: false)
        defer { withExtendedLifetime(container) { tearDown(window) } }
        provider.closed = [Self.letters.id]
        container.openPage(Self.waiting(Self.reply, in: Self.letters), animated: false)
        await Self.turns(2)
        #expect(container.logLines(endingWith: "] Pending on box-letters: keepWaiting").count == 1)

        container.stopWatchingSources()
        provider.closed = []
        provider.sourceChanged(Self.letters.id)
        provider.libraryChanged()
        await Self.turns(3)

        #expect(container.logLines(endingWith: "] Pending on box-letters: resolve").isEmpty)
        #expect(container.allPages.first?.content == .pending)
    }

    @Test("restorePages watches every waiting source and, with the view loaded, fills the ready ones at once")
    func restoreWatchesAndFills() async throws {
        let container = makeContainer()
        let (window, _) = hostContainer(container, compact: false)
        defer { withExtendedLifetime(container) { tearDown(window) } }
        provider.closed = [Self.ledgers.id]

        container.restorePages([Self.waiting(Self.reply, in: Self.letters, origin: .restored),
                                Self.waiting(Self.march, in: Self.ledgers, origin: .restored)],
                               currentIndex: 0)
        #expect(container.allPages[0].content == .loaded(html: "<p>\(Self.reply.title)</p>", css: nil))
        #expect(container.allPages[1].content == .pending)
        #expect(container.logLines.contains("Loaded waiting page: \(Self.reply.key) from box-letters"))

        await Self.turns(2)
        #expect(container.logLines(endingWith: "] Pending on box-ledgers: keepWaiting").count == 1)
        // Nothing waits on the filled source, so its check ends silently.
        #expect(container.logLines.allSatisfy { !$0.contains("Pending on box-letters") })

        provider.closed = []
        provider.sourceChanged(Self.ledgers.id)
        await Self.turns(2)
        #expect(container.allPages[1].content == .loaded(html: "<p>\(Self.march.title)</p>", css: nil))
    }

    @Test("A page preloaded before the view loads waits, and loading the view fills it when its source is ready")
    func preloadThenLoad() async throws {
        let container = makeContainer()
        let page = Self.waiting(Self.reply, in: Self.letters, origin: .restored)
        container.preloadPage(page)
        #expect(!container.isViewLoaded)
        #expect(container.allPages.map(\.content) == [.pending])

        let (window, _) = hostContainer(container, compact: false)
        defer { withExtendedLifetime(container) { tearDown(window) } }
        #expect(container.allPages.map(\.content) == [.loaded(html: "<p>\(Self.reply.title)</p>", css: nil)])
        #expect(container.logLines.contains("Loaded waiting page: \(Self.reply.key) from box-letters"))
        #expect(try Self.gridItems(of: container).map(\.content) == [
            .loaded(html: "<p>\(Self.reply.title)</p>", css: nil),
        ])

        await Self.turns(2)
        #expect(container.logLines.allSatisfy { !$0.contains("Pending on") })
    }

    @Test("restorePages redraws the pages it is handed even when none of them waits")
    func restoreRedrawsWithoutFill() throws {
        let container = makeContainer()
        let (window, _) = hostContainer(container, compact: false)
        defer { withExtendedLifetime(container) { tearDown(window) } }
        let shown = Self.loaded(Self.harbour, in: Self.letters)
        let handed = Self.loaded(Self.march, in: Self.ledgers)
        container.openPage(shown, animated: false)
        #expect(try Self.gridItems(of: container).map(\.id) == [shown.id])

        container.restorePages([handed], currentIndex: 0)
        #expect(container.allPages.map(\.id) == [handed.id])
        #expect(try Self.gridItems(of: container).map(\.id) == [handed.id])
    }

    @Test("restorePages drops the earlier watches and watches each waiting source afresh, checking it at once")
    func restoreReplacesWatches() async throws {
        let container = makeContainer()
        let (window, _) = hostContainer(container, compact: false)
        defer { withExtendedLifetime(container) { tearDown(window) } }
        provider.closed = [Self.letters.id]
        container.openPage(Self.waiting(Self.reply, in: Self.letters), animated: false)
        await Self.turns(2)
        #expect(container.logLines(endingWith: "] Pending on box-letters: keepWaiting").count == 1)

        let mark = provider.requests.count
        container.restorePages([Self.waiting(Self.reply, in: Self.letters, origin: .restored)],
                               currentIndex: 0)
        await Self.turns(2)

        #expect(container.logLines(endingWith: "] Pending on box-letters: keepWaiting").count == 2)
        // The fill's readiness question, then the new watch's check.
        #expect(Array(provider.requests[mark...]) == [
            .listed(Self.letters.id), .listed(Self.letters.id), .changes(Self.letters.id),
        ])

        provider.closed = []
        provider.sourceChanged(Self.letters.id)
        await Self.turns(2)
        #expect(container.logLines(endingWith: "] Pending on box-letters: resolve").count == 1)
        #expect(container.allPages.first?.content == .loaded(html: "<p>\(Self.reply.title)</p>", css: nil))
    }

    @Test("Loading the view asks only for the preloaded pages whose source is ready; one whose source is opening is watched and fills when it is ready")
    func preloadWhileSourceOpens() async throws {
        let container = makeContainer()
        provider.closed = [Self.ledgers.id]
        let ready = Self.waiting(Self.reply, in: Self.letters, origin: .restored)
        let opening = Self.waiting(Self.march, in: Self.ledgers, origin: .restored)
        container.preloadPage(ready)
        container.preloadPage(opening)
        #expect(!container.isViewLoaded)

        let (window, _) = hostContainer(container, compact: false)
        defer { withExtendedLifetime(container) { tearDown(window) } }
        #expect(container.allPages.map(\.content) == [
            .loaded(html: "<p>\(Self.reply.title)</p>", css: nil), .pending,
        ])
        #expect(provider.requests.contains(.content(ready.entry)))
        #expect(!provider.requests.contains(.content(opening.entry)))

        await Self.turns(2)
        #expect(container.logLines(endingWith: "] Pending on box-ledgers: keepWaiting").count == 1)

        provider.closed = []
        provider.sourceChanged(Self.ledgers.id)
        await Self.turns(2)
        #expect(container.logLines(endingWith: "] Pending on box-ledgers: resolve").count == 1)
        #expect(container.allPages[1].content == .loaded(html: "<p>\(Self.march.title)</p>", css: nil))
    }

    // MARK: - Diagnostics

    @Test("A log that reads the container runs through every pass and sees each pass's lines before the redraw")
    func logDuringPasses() async throws {
        struct Seen {
            let message: String
            let pages: [PageItem]
        }
        let container = makeContainer()
        var seen: [Seen] = []
        container.log = { [unowned container] message, _, _ in
            _ = container.currentPageIndex
            _ = container.pageLimit
            seen.append(Seen(message: message, pages: container.allPages))
        }
        let (window, _) = hostContainer(container, compact: false)
        defer { withExtendedLifetime(container) { tearDown(window) } }
        provider.failed = [Self.ledgers.id]

        let gone = FakeReferenceDomain.Box(id: "box-gone", title: "Gone Papers", papers: [
            FakeReferenceDomain.Paper(key: "a.txt", title: "First", fragment: nil),
            FakeReferenceDomain.Paper(key: "b.txt", title: "Second", fragment: nil),
        ])
        let filled = Self.waiting(Self.reply, in: Self.letters)
        let failed = Self.waiting(Self.march, in: Self.ledgers)
        let marked = Self.waiting(gone.papers[0], in: gone, origin: .opened)
        let orphan = Self.waiting(gone.papers[1], in: gone, origin: .restored)
        seen = []
        container.restorePages([filled, failed, marked, orphan], currentIndex: 0)
        await Self.turns(3)

        let messages = seen.map(\.message)
        func index(_ text: String) -> Int? { messages.firstIndex { $0.hasSuffix(text) } }
        func redraw(after position: Int) -> Int? {
            messages[(position + 1)...].firstIndex { $0.contains("] refreshActiveChild: ") }
        }

        let fill = try #require(index("Loaded waiting page: \(Self.reply.key) from box-letters"))
        #expect(seen[fill].pages.first { $0.id == filled.id }?.content != .pending)
        let fillRedraw = try #require(redraw(after: fill))
        #expect(messages[fill..<fillRedraw].allSatisfy { !$0.contains("refreshActiveChild") })

        let failure = try #require(index("Source failed to load: \(Self.march.key) in box-ledgers"))
        #expect(seen[failure].pages.first { $0.id == failed.id }?.content == .loadFailed)
        // The failure pass redraws before the watch acts on the next source.
        let failureRedraw = try #require(redraw(after: failure))
        let nextDecision = messages[(failure + 1)...].firstIndex { $0.contains("] Pending on ") }
        #expect(failureRedraw < (nextDecision ?? messages.endIndex))

        let goneLine = try #require(index("Source not present: a.txt in box-gone"))
        #expect(seen[goneLine].pages.first { $0.id == marked.id }?.content == .unavailable)
        let goneRedraw = try #require(redraw(after: goneLine))
        let orphanLine = try #require(index("Removing orphaned page: b.txt (source box-gone not present)"))
        #expect(goneRedraw < orphanLine)
        #expect(!seen[orphanLine].pages.contains { $0.id == orphan.id })
        #expect(redraw(after: orphanLine) != nil)

        #expect(container.allPages.map(\.id) == [filled.id, failed.id, marked.id])
    }
}

/// A provider that reads its container's pages each time it answers for
/// content, as an app's provider may, and otherwise answers as `base`.
@MainActor
private final class ContainerReadingProvider: PageContentProvider {
    let base: FakePageContentProvider
    weak var container: PageContainerViewController?
    /// The ids of the container's pages, front first, at each answer.
    private(set) var pagesSeen: [[String]] = []

    init(base: FakePageContentProvider) {
        self.base = base
    }

    func pageContent(for entry: EntryReference) -> PageLookupResult? {
        if let container {
            _ = container.currentPageIndex
            pagesSeen.append(container.allPages.map(\.id))
        }
        return base.pageContent(for: entry)
    }

    func listedSource(_ sourceID: String) -> ListedSource? { base.listedSource(sourceID) }
    func isSourceExpected(_ sourceID: String) -> Bool { base.isSourceExpected(sourceID) }
    var libraryChanges: AnyPublisher<Void, Never> { base.libraryChanges }
    func sourceChanges(of sourceID: String) -> AnyPublisher<Void, Never> { base.sourceChanges(of: sourceID) }
    func resolveSelection(_ text: String, inSource sourceID: String) -> PageLookupResult? {
        base.resolveSelection(text, inSource: sourceID)
    }
}
#endif
