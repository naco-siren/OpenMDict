#if os(iOS)
import Foundation
import Testing
import UIKit
import WebKit
import PadReaderCore
@testable import PadReaderUI

/// Pins the pager: the page it shows after `showPage(at:)`, a swipe or a
/// change on its page control, and the page control itself; the in-place
/// reload of a page whose content changes and the enhance strength read
/// then and when a page comes into view; the page views' callbacks
/// reaching the delegate with the pager's copy of the page; the header's
/// bookmark and enhance buttons; the subscriptions and refreshes of the
/// annotations' publishers; the empty state, size changes, the zoom step,
/// and configuring before the view loads.
@MainActor
@Suite
struct PagePagerViewControllerTests {

    // MARK: - Helpers

    private static let phone = CGSize(width: 390, height: 844)

    private let environment = FakePageEnvironment()
    private let delegate = FakePagePagerDelegate()
    private let pages = FakeReferenceDomain.openPages()

    private var annotations: FakePageAnnotations { environment.fakeAnnotations }
    private var page0: PageItem { pages[0] }
    private var entry0: EntryReference { pages[0].entry }
    private var lettersID: String { FakeReferenceDomain.letters.id }

    private func makePager(environment: FakePageEnvironment? = nil) -> PagePagerViewController {
        let pager = PagePagerViewController(environment: environment ?? self.environment,
                                            strings: FakeReferenceDomain.collectionStrings,
                                            symbols: FakeReferenceDomain.collectionSymbols)
        pager.delegate = delegate
        return pager
    }

    /// A hosted pager showing `pages` at `currentIndex`, laid out.
    private func hostedPager(_ pages: [PageItem]? = nil, currentIndex: Int = 0,
                             style: UIUserInterfaceStyle = .light) throws -> (PagePagerViewController, UIWindow, UICollectionView) {
        let pager = makePager()
        let window = PageInspection.hostController(pager, size: Self.phone, style: style)
        pager.configure(pages: pages ?? self.pages, currentIndex: currentIndex)
        let collectionView = try #require(PageInspection.collectionView(in: pager.view))
        window.layoutIfNeeded()
        collectionView.layoutIfNeeded()
        return (pager, window, collectionView)
    }

    private func unhost(_ window: UIWindow) {
        window.isHidden = true
        window.rootViewController = nil
    }

    private func cell(_ item: Int, in collectionView: UICollectionView) throws -> PagerPageCell {
        try #require(collectionView.cellForItem(at: IndexPath(item: item, section: 0)) as? PagerPageCell)
    }

    private func pageView(_ item: Int, in collectionView: UICollectionView) throws -> PageView {
        try #require(try cell(item, in: collectionView).pageView)
    }

    private func pageControl(_ pager: PagePagerViewController) throws -> UIPageControl {
        try #require(PageInspection.descendants(of: pager.view).lazy.compactMap { $0 as? UIPageControl }.first)
    }

    /// The effect view the page control sits on.
    private func backdrop(_ pager: PagePagerViewController) throws -> UIVisualEffectView {
        var view = try pageControl(pager).superview
        while let candidate = view, !(candidate is UIVisualEffectView) {
            view = candidate.superview
        }
        return try #require(view as? UIVisualEffectView)
    }

    private func placeholder(_ pager: PagePagerViewController) throws -> PagePlaceholderView {
        try #require(PageInspection.descendants(of: pager.view).lazy.compactMap { $0 as? PagePlaceholderView }.first)
    }

    /// Waits until the collection view shows the page at `index`, then lays
    /// out the cells at that offset.
    private func waitForPage(_ index: Int, in collectionView: UICollectionView) async throws {
        try await PageInspection.waitUntil {
            collectionView.bounds.width > 0
                && collectionView.contentOffset.x == CGFloat(index) * collectionView.bounds.width
        }
        collectionView.layoutIfNeeded()
    }

    // MARK: - Current page and page control

    @Test("The current index is clamped, and the page control shows it on its backdrop unless one page is open")
    func currentPageAndControl() throws {
        let (pager, window, _) = try hostedPager(currentIndex: 9)
        defer { unhost(window) }

        #expect(pager.currentPageIndex == 3)
        let control = try pageControl(pager)
        let backdrop = try backdrop(pager)
        #expect(control.numberOfPages == 4)
        #expect(control.currentPage == 3)
        #expect(!control.isHidden)
        #expect(!backdrop.isHidden)

        pager.configure(pages: [page0], currentIndex: 0)
        #expect(control.isHidden)
        #expect(backdrop.isHidden)
    }

    @Test("The collection view scrolls to the current page")
    func scrollsToCurrentPage() async throws {
        let (_, window, collectionView) = try hostedPager(currentIndex: 9)
        defer { unhost(window) }

        try await waitForPage(3, in: collectionView)
        #expect(collectionView.contentOffset.x == 3 * collectionView.bounds.width)
    }

    // MARK: - In-place reload

    @Test("A visible page whose content changes reloads in the cell it has")
    func reconfigureInPlace() async throws {
        var pages = FakeReferenceDomain.openPages()
        pages[1].content = .pending
        let (pager, window, collectionView) = try hostedPager(pages, currentIndex: 1)
        defer { unhost(window) }
        try await waitForPage(1, in: collectionView)
        let shown = try cell(1, in: collectionView)

        environment.resetRecords()
        pages[1].content = .loaded(html: "Dear sir", css: nil)
        pager.configure(pages: pages, currentIndex: 1)

        #expect(collectionView.cellForItem(at: IndexPath(item: 1, section: 0)) === shown)
        #expect(environment.renders == [.loaded(id: pages[1].id, html: "Dear sir", css: nil, style: .light)])
    }

    @Test("A visible page reloaded in place reads and applies its source's enhance strength, with no display")
    func reconfigureInPlaceAppliesEnhance() async throws {
        var pages = FakeReferenceDomain.openPages()
        pages[1].content = .pending
        let (pager, window, collectionView) = try hostedPager(pages, currentIndex: 1, style: .dark)
        defer { unhost(window) }
        try await waitForPage(1, in: collectionView)
        let shown = try cell(1, in: collectionView)
        let webView = try #require(shown.pageView?.webView)
        #expect(webView.overrideUserInterfaceStyle == .unspecified)

        // The strength appears while the page is shown, so only the
        // reconfigure can apply it.
        annotations.strengths[lettersID] = .standard
        annotations.resetReads()
        pages[1].content = .loaded(html: "Dear sir", css: nil)
        pager.configure(pages: pages, currentIndex: 1)

        #expect(collectionView.cellForItem(at: IndexPath(item: 1, section: 0)) === shown)
        let entry1 = pages[1].entry
        #expect(annotations.reads == [.bookmark(entry1), .openCount(entry1), .enhance(lettersID)])
        #expect(webView.overrideUserInterfaceStyle == .light)
    }

    // MARK: - Showing a page

    @Test("showPage(at:) shows the page and tells the delegate; an index out of range does nothing")
    func showPage() async throws {
        let (pager, window, collectionView) = try hostedPager()
        defer { unhost(window) }
        delegate.reset()

        pager.showPage(at: 1)
        #expect(delegate.calls == [.showPage(1)])
        #expect(pager.currentPageIndex == 1)
        #expect(try pageControl(pager).currentPage == 1)
        try await waitForPage(1, in: collectionView)

        delegate.reset()
        pager.showPage(at: 9)
        #expect(delegate.calls.isEmpty)
        #expect(pager.currentPageIndex == 1)
    }

    @Test("A swipe that ends on another page and a change on the page control show that page and tell the delegate")
    func showPageFromSwipeAndControl() async throws {
        let (pager, window, collectionView) = try hostedPager()
        defer { unhost(window) }
        try await waitForPage(0, in: collectionView)
        let control = try pageControl(pager)
        let width = collectionView.bounds.width
        delegate.reset()

        // A swipe that decelerates onto page 2.
        collectionView.contentOffset = CGPoint(x: 2 * width, y: 0)
        collectionView.delegate?.scrollViewDidEndDecelerating?(collectionView)
        #expect(delegate.calls == [.showPage(2)])
        #expect(pager.currentPageIndex == 2)
        #expect(control.currentPage == 2)

        // A drag that ends on page 3: a drag end that leaves the view to
        // decelerate says nothing, a drag end with no deceleration shows the
        // page, and a later scroll end on the page shown says nothing.
        delegate.reset()
        collectionView.contentOffset = CGPoint(x: 3 * width, y: 0)
        collectionView.delegate?.scrollViewDidEndDragging?(collectionView, willDecelerate: true)
        #expect(delegate.calls.isEmpty)
        collectionView.delegate?.scrollViewDidEndDragging?(collectionView, willDecelerate: false)
        #expect(delegate.calls == [.showPage(3)])
        #expect(pager.currentPageIndex == 3)
        #expect(control.currentPage == 3)
        collectionView.delegate?.scrollViewDidEndDecelerating?(collectionView)
        #expect(delegate.calls == [.showPage(3)])

        // The page control, as when the user taps it. sendActions(for:)
        // does not reach the target in the test host, so its actions run
        // directly, with the control as sender.
        delegate.reset()
        control.currentPage = 1
        for target in control.allTargets {
            for action in control.actions(forTarget: target, forControlEvent: .valueChanged) ?? [] {
                _ = (target as NSObject).perform(Selector(action), with: control)
            }
        }
        #expect(delegate.calls == [.showPage(1)])
        #expect(pager.currentPageIndex == 1)
        #expect(control.currentPage == 1)
    }

    // MARK: - Page view callbacks

    @Test("Closing a page whose content changed reports the current copy")
    func closeReportsCurrentCopy() async throws {
        var pages = FakeReferenceDomain.openPages()
        pages[1].content = .pending
        let (pager, window, collectionView) = try hostedPager(pages, currentIndex: 1)
        defer { unhost(window) }
        try await waitForPage(1, in: collectionView)

        pages[1].content = .loaded(html: "Dear sir", css: nil)
        pager.configure(pages: pages, currentIndex: 1)
        delegate.reset()
        PageInspection.tap(try PageInspection.headerButton(try pageView(1, in: collectionView), symbol: "xmark.circle.fill"))

        #expect(delegate.calls == [.close(pages[1])])
    }

    @Test("Closing a page reports the pager's current copy after a change that keeps the cell as it is")
    func closeReportsCopyWithoutReload() async throws {
        var pages = FakeReferenceDomain.openPages()
        let (pager, window, collectionView) = try hostedPager(pages, currentIndex: 1)
        defer { unhost(window) }
        try await waitForPage(1, in: collectionView)
        let shown = try cell(1, in: collectionView)

        // The content is the same, so configure does not configure the cell
        // again, and the page its callbacks captured keeps the old title.
        let oldTitle = pages[1].title
        pages[1].title = "Renamed in the pager's copy"
        pager.configure(pages: pages, currentIndex: 1)
        #expect(collectionView.cellForItem(at: IndexPath(item: 1, section: 0)) === shown)
        delegate.reset()
        PageInspection.tap(try PageInspection.headerButton(try pageView(1, in: collectionView), symbol: "xmark.circle.fill"))

        // PageItem's == leaves the title out, so compare it directly.
        #expect(delegate.calls.count == 1)
        guard case .close(let closed)? = delegate.calls.first else {
            Issue.record("Expected a close, got \(delegate.calls)")
            return
        }
        #expect(closed.title == "Renamed in the pager's copy")
        #expect(closed.title != oldTitle)
    }

    @Test("Closing a page reports the page at the cell's index, even before a scroll end moves the current index there")
    func closeReportsCellIndex() async throws {
        let (pager, window, collectionView) = try hostedPager(currentIndex: 1)
        defer { unhost(window) }
        try await waitForPage(1, in: collectionView)

        // A swipe onto page 2 whose scroll end has not arrived yet.
        collectionView.contentOffset = CGPoint(x: 2 * collectionView.bounds.width, y: 0)
        collectionView.layoutIfNeeded()
        #expect(pager.currentPageIndex == 1)
        let pageView2 = try pageView(2, in: collectionView)
        delegate.reset()
        PageInspection.tap(try PageInspection.headerButton(pageView2, symbol: "xmark.circle.fill"))

        #expect(delegate.calls == [.close(pages[2])])
    }

    @Test("Each page view callback reaches the delegate or the annotations with its page")
    func callbacks() throws {
        let (_, window, collectionView) = try hostedPager()
        defer { unhost(window) }
        let pageView0 = try pageView(0, in: collectionView)
        delegate.reset()

        pageView0.onOpenEntry?("1931/01/02-reply.txt", "p2")
        pageView0.onJumpSearch?("Harbour")
        let bell = try #require(URL(string: "bell://ring"))
        pageView0.onInterceptedLink?(bell, "bell")
        #expect(delegate.calls == [
            .followLink(key: "1931/01/02-reply.txt", fragment: "p2", sourceID: "box-letters"),
            .search(selection: "Harbour", sourceID: "box-letters"),
            .interceptedLink(url: bell, scheme: "bell", pageID: page0.id),
        ])

        annotations.resetWrites()
        pageView0.onEnhanceDarkModeStrengthChanged?(.bright)
        #expect(annotations.writes == [.setEnhance(lettersID, .bright)])
    }

    @Test("The header's bookmark button bookmarks the page and counts it")
    func headerBookmark() throws {
        let (_, window, collectionView) = try hostedPager()
        defer { unhost(window) }

        let button = try PageInspection.headerButton(try pageView(0, in: collectionView), symbol: "bookmark")
        annotations.resetWrites()
        PageInspection.tap(button)

        #expect(annotations.writes == [.toggleBookmark(entry0), .didBookmark(entry0)])
        #expect(PageInspection.symbolName(button.configuration?.image) == "bookmark.fill")
    }

    /// The test host never finishes a presentation, and UIKit drops a
    /// dismissal asked for during one, so the alert stays until the test
    /// takes the window down.
    @Test("The header's bookmark button on a bookmarked page makes the pager present the removal confirmation")
    func headerRemovalPresents() throws {
        annotations.bookmarked.insert(entry0)
        let (pager, window, collectionView) = try hostedPager()
        defer { unhost(window) }

        let button = try PageInspection.headerButton(try pageView(0, in: collectionView), symbol: "bookmark.fill")
        annotations.resetWrites()
        PageInspection.tap(button)

        let alert = try #require(pager.presentedViewController as? UIAlertController)
        #expect(alert.title == "Unflag?")
        #expect(annotations.writes.isEmpty)
    }

    // MARK: - Enhance and refreshes

    @Test("Configure reads the source's strength, and a change to the strengths applies it again")
    func enhance() async throws {
        annotations.strengths[lettersID] = .standard
        let (_, window, collectionView) = try hostedPager(style: .dark)
        defer { unhost(window) }

        #expect(annotations.reads.contains(.enhance(lettersID)))
        let webView = try pageView(0, in: collectionView).webView!
        #expect(webView.overrideUserInterfaceStyle == .light)

        annotations.strengths[lettersID] = nil
        annotations.enhanceSubject.send()
        try await PageInspection.waitUntil { webView.overrideUserInterfaceStyle == .unspecified }
    }

    @Test("A page coming into view reads and applies its source's enhance strength")
    func willDisplayAppliesEnhance() throws {
        let (_, window, collectionView) = try hostedPager(style: .dark)
        defer { unhost(window) }
        let cell0 = try cell(0, in: collectionView)
        let webView = try #require(cell0.pageView?.webView)
        #expect(webView.overrideUserInterfaceStyle == .unspecified)

        // The strength changes with no publisher emitting, as for a page
        // that was off screen when the source's setting changed.
        annotations.strengths[lettersID] = .standard
        annotations.resetReads()
        collectionView.delegate?.collectionView?(collectionView, willDisplay: cell0, forItemAt: IndexPath(item: 0, section: 0))

        #expect(annotations.reads == [.enhance(lettersID)])
        #expect(webView.overrideUserInterfaceStyle == .light)
    }

    @Test("refreshEnhanceDarkModeVisibility hides the header's enhance button once the control is not allowed, and shows it again")
    func enhanceVisibility() throws {
        let (pager, window, collectionView) = try hostedPager(style: .dark)
        defer { unhost(window) }
        let button = try PageInspection.headerButton(try pageView(0, in: collectionView), symbol: "moon.stars")
        #expect(!button.isHidden)

        environment.allowsEnhanceControl = false
        pager.refreshEnhanceDarkModeVisibility()
        #expect(button.isHidden)

        environment.allowsEnhanceControl = true
        pager.refreshEnhanceDarkModeVisibility()
        #expect(!button.isHidden)
    }

    @Test("The bookmark and open-count publishers refresh visible pages; a pager subscribes once its view loads, and one never loaded neither subscribes nor reads")
    func publishers() async throws {
        let (_, window, collectionView) = try hostedPager()
        defer { unhost(window) }
        #expect(annotations.subscriptions == [.bookmark: 1, .openCount: 1, .enhance: 1])
        let pageView0 = try pageView(0, in: collectionView)
        let button = try PageInspection.headerButton(pageView0, symbol: "bookmark")

        annotations.bookmarked.insert(entry0)
        annotations.bookmarkSubject.send()
        try await PageInspection.waitUntil { PageInspection.symbolName(button.configuration?.image) == "bookmark.fill" }

        annotations.openCounts[entry0] = 3
        annotations.openCountSubject.send()
        try await PageInspection.waitUntil { PageInspection.openCountLabel(pageView0)?.text == "Read 3 times" }

        let otherEnvironment = FakePageEnvironment()
        let unloaded = makePager(environment: otherEnvironment)
        #expect(otherEnvironment.fakeAnnotations.subscriptions.isEmpty)
        otherEnvironment.fakeAnnotations.bookmarkSubject.send()
        otherEnvironment.fakeAnnotations.openCountSubject.send()
        otherEnvironment.fakeAnnotations.enhanceSubject.send()
        try await Task.sleep(nanoseconds: 200_000_000)
        #expect(otherEnvironment.fakeAnnotations.reads.isEmpty)
        #expect(otherEnvironment.fakeAnnotations.subscriptions.isEmpty)
        unloaded.loadViewIfNeeded()
        #expect(otherEnvironment.fakeAnnotations.subscriptions == [.bookmark: 1, .openCount: 1, .enhance: 1])
    }

    // MARK: - Empty state

    @Test("With no page open the placeholder covers the pager, and the pages and page control hide")
    func emptyState() throws {
        let (pager, window, collectionView) = try hostedPager()
        defer { unhost(window) }

        pager.configure(pages: [], currentIndex: 0)
        let empty = try placeholder(pager)
        #expect(!empty.isHidden)
        #expect(empty.backgroundColor == .systemBackground)
        #expect(PageInspection.texts(empty).contains("Pick a paper from a box"))
        #expect(collectionView.isHidden)
        #expect(try pageControl(pager).isHidden)
        #expect(try backdrop(pager).isHidden)
        #expect(pager.currentPageIndex == 0)
    }

    // MARK: - Size

    @Test("A size change makes each page fill the collection view and keeps the current page in view")
    func sizeChange() async throws {
        let (pager, window, collectionView) = try hostedPager(currentIndex: 2)
        defer { unhost(window) }
        try await waitForPage(2, in: collectionView)

        PageInspection.resize(window, to: CGSize(width: 844, height: 390))
        #expect(collectionView.bounds.width == 844)
        try await waitForPage(pager.currentPageIndex, in: collectionView)
        #expect(pager.currentPageIndex == 2)
        let shown = try cell(2, in: collectionView)
        #expect(shown.bounds.size == collectionView.bounds.size)
    }

    // MARK: - Find, zoom, early configure

    @Test("Toggling find with no cell does nothing")
    func toggleFindWithoutCells() {
        let pager = makePager()
        let window = PageInspection.hostController(pager, size: Self.phone)
        defer { unhost(window) }
        if #available(iOS 16, *) {
            pager.toggleFind()
        }
    }

    @Test("The zoom step is read once, for the pager, when the first cell needs it, and not after setZoomLevel; it reaches the pages")
    func zoom() async throws {
        environment.initialZoomLevels[.pager] = 150
        let pager = makePager()
        let window = PageInspection.hostController(pager, size: Self.phone)
        defer { unhost(window) }
        #expect(environment.zoomRequests.isEmpty)
        pager.configure(pages: pages, currentIndex: 0)
        let collectionView = try #require(PageInspection.collectionView(in: pager.view))
        window.layoutIfNeeded()
        collectionView.layoutIfNeeded()
        #expect(environment.zoomRequests == [.pager])
        #expect(try pageView(0, in: collectionView).currentZoomLevel == 150)

        pager.setZoomLevel(125)
        #expect(try pageView(0, in: collectionView).currentZoomLevel == 125)

        pager.showPage(at: 2)
        try await waitForPage(2, in: collectionView)
        #expect(try pageView(2, in: collectionView).currentZoomLevel == 125)
        #expect(environment.zoomRequests == [.pager])

        let otherEnvironment = FakePageEnvironment()
        otherEnvironment.initialZoomLevels[.pager] = 150
        let zoomedFirst = makePager(environment: otherEnvironment)
        zoomedFirst.setZoomLevel(175)
        let otherWindow = PageInspection.hostController(zoomedFirst, size: Self.phone)
        defer { unhost(otherWindow) }
        zoomedFirst.configure(pages: pages, currentIndex: 0)
        let zoomedCollectionView = try #require(PageInspection.collectionView(in: zoomedFirst.view))
        otherWindow.layoutIfNeeded()
        zoomedCollectionView.layoutIfNeeded()
        #expect(otherEnvironment.zoomRequests.isEmpty)
        #expect(try pageView(0, in: zoomedCollectionView).currentZoomLevel == 175)
    }

    @Test("Configuring before the view loads works; loading the view then starts empty")
    func configureBeforeLoad() throws {
        let pager = makePager()
        pager.configure(pages: pages, currentIndex: 2)
        #expect(!pager.isViewLoaded)
        #expect(pager.currentPageIndex == 2)

        let window = PageInspection.hostController(pager, size: Self.phone)
        defer { unhost(window) }
        #expect(pager.currentPageIndex == 0)
        #expect(try !placeholder(pager).isHidden)
    }
}
#endif
