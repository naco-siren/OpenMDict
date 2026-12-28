#if os(iOS)
import Foundation
import Testing
import UIKit
import WebKit
import PadReaderCore
@testable import PadReaderUI

/// Pins the page grid: its empty state, its three layouts and their size
/// changes, the list's scroll end and paging, selection, the context
/// menu's items, actions and find, the removal confirmation the grid
/// presents, the header gate, the page views' callbacks reaching the
/// delegate, drag, when the source's enhance strength is applied, the
/// enhance button's refresh, the refreshes the annotations' publishers
/// start, the zoom step, the highlight, the unique-id check, and its
/// diagnostics.
@MainActor
@Suite
struct PageGridViewControllerTests {

    // MARK: - Helpers

    private let environment = FakePageEnvironment()
    private let delegate = FakePageGridDelegate()
    private let pages = FakeReferenceDomain.openPages()

    private var annotations: FakePageAnnotations { environment.fakeAnnotations }
    private var page0: PageItem { pages[0] }
    private var entry0: EntryReference { pages[0].entry }
    private var lettersID: String { FakeReferenceDomain.letters.id }

    private func makeGrid(environment: FakePageEnvironment? = nil) -> PageGridViewController {
        let grid = PageGridViewController(environment: environment ?? self.environment,
                                          strings: FakeReferenceDomain.collectionStrings,
                                          symbols: FakeReferenceDomain.collectionSymbols)
        grid.delegate = delegate
        return grid
    }

    /// A hosted grid showing the four open pages, laid out.
    private func hostedGrid(size: CGSize = CGSize(width: 1024, height: 768),
                            style: UIUserInterfaceStyle = .light) throws -> (PageGridViewController, UIWindow, UICollectionView) {
        let grid = makeGrid()
        let window = PageInspection.hostController(grid, size: size, style: style)
        grid.configure(pages: pages, animated: false)
        let collectionView = try #require(PageInspection.collectionView(in: grid.view))
        window.layoutIfNeeded()
        collectionView.layoutIfNeeded()
        return (grid, window, collectionView)
    }

    private func unhost(_ window: UIWindow) {
        window.isHidden = true
        window.rootViewController = nil
    }

    private func cell(_ item: Int, in collectionView: UICollectionView) throws -> PageCell {
        try #require(collectionView.cellForItem(at: IndexPath(item: item, section: 0)) as? PageCell)
    }

    private func pageView(_ item: Int, in collectionView: UICollectionView) throws -> PageView {
        try #require(try cell(item, in: collectionView).pageView)
    }

    private func visiblePageCells(_ collectionView: UICollectionView) -> [PageCell] {
        collectionView.visibleCells.compactMap { $0 as? PageCell }
    }

    private func pageControl(_ grid: PageGridViewController) -> UIPageControl? {
        PageInspection.descendants(of: grid.view).lazy.compactMap { $0 as? UIPageControl }.first
    }

    private func placeholder(_ grid: PageGridViewController) throws -> PagePlaceholderView {
        try #require(PageInspection.descendants(of: grid.view).lazy.compactMap { $0 as? PagePlaceholderView }.first)
    }

    private func item(_ items: [PageMenuItem], titled title: String) throws -> PageMenuItem {
        try #require(items.first { $0.title == title })
    }

    private static let origin = IndexPath(item: 0, section: 0)

    // MARK: - Empty state

    @Test("The placeholder shows while no page is open, and the collection view while one is")
    func emptyState() throws {
        let grid = makeGrid()
        let window = PageInspection.hostController(grid)
        defer { unhost(window) }
        let collectionView = try #require(PageInspection.collectionView(in: grid.view))
        let empty = try placeholder(grid)

        #expect(!empty.isHidden)
        #expect(collectionView.isHidden)
        #expect(PageInspection.texts(empty).contains("Pick a paper from a box"))
        let symbols = PageInspection.descendants(of: empty).compactMap { ($0 as? UIImageView)?.image }
        #expect(symbols.contains { PageInspection.symbolName($0) == "archivebox" })

        grid.configure(pages: pages, animated: false)
        #expect(empty.isHidden)
        #expect(!collectionView.isHidden)

        grid.configure(pages: [], animated: false)
        #expect(!empty.isHidden)
        #expect(collectionView.isHidden)
    }

    // MARK: - Layouts

    @Test("Columns scroll sideways, 400 pt wide, without paging, selection or a page control")
    func columns() throws {
        let (grid, window, collectionView) = try hostedGrid()
        defer { unhost(window) }

        let layout = try #require(collectionView.collectionViewLayout as? UICollectionViewCompositionalLayout)
        #expect(layout.configuration.scrollDirection == .horizontal)
        let cells = visiblePageCells(collectionView)
        #expect(!cells.isEmpty)
        for cell in cells {
            #expect(cell.frame.width == 400)
        }
        #expect(!collectionView.isPagingEnabled)
        #expect(!collectionView.allowsSelection)
        #expect(pageControl(grid)?.isHidden ?? true)
    }

    @Test("A size change lays the pages out again: column heights and the grid's column count follow")
    func sizeChange() throws {
        let (grid, window, collectionView) = try hostedGrid()
        defer { unhost(window) }

        // The columns fill the height inside the safe area, which a window
        // attached to the screen's scene can have, and which changes with
        // the window's size.
        let heights = try (0..<2).map { try cell($0, in: collectionView).frame.height }
        let insets = verticalSafeArea(collectionView)
        PageInspection.resize(window, to: CGSize(width: 768, height: 1024))
        collectionView.layoutIfNeeded()
        let newHeights = try (0..<2).map { try cell($0, in: collectionView).frame.height }
        let growth = 256 + insets - verticalSafeArea(collectionView)
        #expect(newHeights == heights.map { $0 + growth })

        PageInspection.resize(window, to: CGSize(width: 1024, height: 768))
        grid.applyLayout(.grid, animated: false)
        collectionView.layoutIfNeeded()
        #expect(firstRowColumns(collectionView) == 3)

        PageInspection.resize(window, to: CGSize(width: 700, height: 768))
        collectionView.layoutIfNeeded()
        #expect(firstRowColumns(collectionView) == 2)
    }

    private func verticalSafeArea(_ view: UIView) -> CGFloat {
        view.safeAreaInsets.top + view.safeAreaInsets.bottom
    }

    private func firstRowColumns(_ collectionView: UICollectionView) -> Int {
        let frames = visiblePageCells(collectionView).map { $0.frame }
        guard let top = frames.map(\.minY).min() else { return 0 }
        return Set(frames.filter { $0.minY == top }.map(\.minX)).count
    }

    @Test("The list pages vertically with a page control on the left; columns hide it")
    func list() throws {
        let (grid, window, collectionView) = try hostedGrid()
        defer { unhost(window) }

        grid.applyLayout(.list, animated: false)
        #expect(collectionView.isPagingEnabled)
        if #available(iOS 16, *) {
            let control = try #require(pageControl(grid))
            #expect(!control.isHidden)
            #expect(control.numberOfPages == 4)
            #expect(control.currentPage == 0)
            #expect(control.direction == .topToBottom)

            grid.applyLayout(.columns, animated: false)
            #expect(control.isHidden)
        }
    }

    @Test("The list layout scrolls one screen per call and stops at the ends")
    func scrollListPage() throws {
        let grid = makeGrid()
        let window = PageInspection.hostController(grid, size: CGSize(width: 400, height: 600))
        defer { unhost(window) }
        grid.configure(pages: Array(pages.prefix(3)), animated: false)
        grid.applyLayout(.list, animated: false)
        window.layoutIfNeeded()
        #expect(grid.currentScrollOffset.y == 0)

        grid.scrollListPage(by: 1, count: 3, animated: false)
        #expect(grid.currentScrollOffset.y == 600)
        grid.scrollListPage(by: 1, count: 3, animated: false)
        #expect(grid.currentScrollOffset.y == 1200)
        grid.scrollListPage(by: 1, count: 3, animated: false)
        #expect(grid.currentScrollOffset.y == 1200)
        grid.scrollListPage(by: -1, count: 3, animated: false)
        #expect(grid.currentScrollOffset.y == 600)

        // A grid with no height has no screen to scroll by.
        let unhosted = makeGrid()
        unhosted.view.frame = CGRect(x: 0, y: 0, width: 400, height: 0)
        unhosted.configure(pages: Array(pages.prefix(3)), animated: false)
        unhosted.applyLayout(.list, animated: false)
        let before = unhosted.currentScrollOffset
        unhosted.scrollListPage(by: 1, count: 3, animated: false)
        #expect(unhosted.currentScrollOffset == before)
    }

    @Test("In the list, the end of a scroll moves the page control to the page shown and lets exactly that page take touches")
    func listScrollEnd() throws {
        let (grid, window, collectionView) = try hostedGrid()
        defer { unhost(window) }
        guard #available(iOS 16, *) else { return }
        let control = try #require(pageControl(grid))

        grid.applyLayout(.list, animated: false)
        collectionView.layoutIfNeeded()
        let pageHeight = collectionView.bounds.height

        collectionView.contentOffset = CGPoint(x: 0, y: pageHeight)
        collectionView.layoutIfNeeded()
        try invertInteractivity(shown: 1, in: collectionView)
        collectionView.delegate?.scrollViewDidEndDecelerating?(collectionView)
        #expect(control.currentPage == 1)
        #expect(interactivePages(collectionView) == [1])
        #expect(grid.visiblePageIndex == 1)

        collectionView.contentOffset = CGPoint(x: 0, y: 2 * pageHeight)
        collectionView.layoutIfNeeded()
        try invertInteractivity(shown: 2, in: collectionView)
        collectionView.delegate?.scrollViewDidEndDragging?(collectionView, willDecelerate: true)
        #expect(control.currentPage == 1)
        collectionView.delegate?.scrollViewDidEndDragging?(collectionView, willDecelerate: false)
        #expect(control.currentPage == 2)
        #expect(interactivePages(collectionView) == [2])
        #expect(grid.visiblePageIndex == 2)

        collectionView.contentOffset = .zero
        collectionView.layoutIfNeeded()
        try invertInteractivity(shown: 0, in: collectionView)
        collectionView.delegate?.scrollViewDidEndDecelerating?(collectionView)
        #expect(control.currentPage == 0)
        #expect(interactivePages(collectionView) == [0])

        try invertInteractivity(shown: 0, in: collectionView)
        collectionView.delegate?.scrollViewDidEndDragging?(collectionView, willDecelerate: false)
        #expect(interactivePages(collectionView) == [0])
    }

    /// Sets every visible page's web view to the opposite of what the end
    /// of a scroll to page `shown` gives it: `shown` takes no touches, the
    /// others do.
    private func invertInteractivity(shown: Int, in collectionView: UICollectionView) throws {
        _ = try cell(shown, in: collectionView)
        for cell in visiblePageCells(collectionView) {
            cell.setWebViewInteractive(collectionView.indexPath(for: cell)?.item != shown)
        }
    }

    /// The items of the visible pages whose web views take touches.
    private func interactivePages(_ collectionView: UICollectionView) -> [Int] {
        visiblePageCells(collectionView)
            .filter { $0.pageView?.webView.isUserInteractionEnabled ?? false }
            .compactMap { collectionView.indexPath(for: $0)?.item }
            .sorted()
    }

    @Test("Only the grid layout selects, and a selection asks to focus the page")
    func selection() throws {
        let (grid, window, collectionView) = try hostedGrid()
        defer { unhost(window) }

        grid.applyLayout(.grid, animated: false)
        collectionView.layoutIfNeeded()
        #expect(collectionView.allowsSelection)
        collectionView.delegate?.collectionView?(collectionView, didSelectItemAt: Self.origin)
        #expect(delegate.calls == [.focus(page0)])

        delegate.reset()
        grid.applyLayout(.columns, animated: false)
        collectionView.layoutIfNeeded()
        collectionView.delegate?.collectionView?(collectionView, didSelectItemAt: Self.origin)
        #expect(delegate.calls.isEmpty)
    }

    @Test("Grid cells are previews: they neither scroll nor take touches")
    func gridCells() throws {
        let (grid, window, collectionView) = try hostedGrid()
        defer { unhost(window) }

        grid.applyLayout(.grid, animated: false)
        collectionView.layoutIfNeeded()
        let cells = visiblePageCells(collectionView)
        #expect(!cells.isEmpty)
        for cell in cells {
            let pageView = try #require(cell.pageView)
            #expect(!pageView.webView.scrollView.isScrollEnabled)
            #expect(!pageView.webView.isUserInteractionEnabled)
        }
    }

    // MARK: - Context menu

    @Test("The menu of a page that is not bookmarked, in light appearance")
    func menuLight() throws {
        let (grid, window, _) = try hostedGrid()
        defer { unhost(window) }

        annotations.resetReads()
        let items = grid.contextMenuItems(for: page0, at: Self.origin)
        #expect(items.map { $0.title } == ["Flag paper", "Search paper", "Open on another desk", "Put back"])
        #expect(items.map { $0.symbol } == ["bookmark", "magnifyingglass", "rectangle.badge.plus", "xmark"])
        #expect(items.map { $0.attributes } == [[], [], [], .destructive])
        #expect(annotations.reads == [.bookmark(entry0)])
    }

    @Test("In dark appearance outside the grid layout the menu offers the enhance toggle while the control is allowed")
    func menuDark() throws {
        let (grid, window, collectionView) = try hostedGrid(style: .dark)
        defer { unhost(window) }

        var items = grid.contextMenuItems(for: page0, at: Self.origin)
        #expect(items.map { $0.title }
            == ["Flag paper", "Darken paper", "Search paper", "Open on another desk", "Put back"])
        #expect(items[1].symbol == "moon.stars")
        #expect(items[1].state == .off)

        annotations.strengths[lettersID] = .bright
        items = grid.contextMenuItems(for: page0, at: Self.origin)
        #expect(items[1].title == "Darken paper")
        #expect(items[1].symbol == "moon.stars.fill")
        #expect(items[1].state == .on)

        grid.applyLayout(.grid, animated: false)
        collectionView.layoutIfNeeded()
        #expect(!grid.contextMenuItems(for: page0, at: Self.origin).map { $0.title }.contains("Darken paper"))

        grid.applyLayout(.columns, animated: false)
        collectionView.layoutIfNeeded()
        environment.allowsEnhanceControl = false
        #expect(!grid.contextMenuItems(for: page0, at: Self.origin).map { $0.title }.contains("Darken paper"))

        environment.supportsMultipleWindows = false
        #expect(!grid.contextMenuItems(for: page0, at: Self.origin).map { $0.title }.contains("Open on another desk"))
    }

    @Test("The menu's actions carry each item's title, symbol, destructive styling and on/off state")
    func menuUIActions() throws {
        let (grid, window, _) = try hostedGrid(style: .dark)
        defer { unhost(window) }

        annotations.strengths[lettersID] = .bright
        var actions = grid.contextMenuItems(for: page0, at: Self.origin).map { $0.action }
        #expect(actions.map { $0.title }
            == ["Flag paper", "Darken paper", "Search paper", "Open on another desk", "Put back"])
        #expect(actions.map { PageInspection.symbolName($0.image) }
            == ["bookmark", "moon.stars.fill", "magnifyingglass", "rectangle.badge.plus", "xmark"])
        #expect(actions.map { $0.attributes } == [[], [], [], [], .destructive])
        #expect(actions.map { $0.state } == [.off, .on, .off, .off, .off])

        annotations.strengths[lettersID] = nil
        annotations.bookmarked.insert(entry0)
        actions = grid.contextMenuItems(for: page0, at: Self.origin).map { $0.action }
        #expect(actions.map { $0.title }
            == ["Unflag paper", "Darken paper", "Search paper", "Open on another desk", "Put back"])
        #expect(actions.map { PageInspection.symbolName($0.image) }
            == ["bookmark.slash", "moon.stars", "magnifyingglass", "rectangle.badge.plus", "xmark"])
        #expect(actions.map { $0.attributes } == [.destructive, [], [], [], .destructive])
        #expect(actions.map { $0.state } == [.off, .off, .off, .off, .off])
    }

    @Test("A bookmarked page's menu offers removal, which asks only with a window to present in")
    func menuBookmarked() throws {
        annotations.bookmarked.insert(entry0)
        let grid = makeGrid()
        grid.loadViewIfNeeded()
        grid.view.frame = CGRect(x: 0, y: 0, width: 1024, height: 768)
        grid.configure(pages: pages, animated: false)
        grid.view.layoutIfNeeded()

        let items = grid.contextMenuItems(for: page0, at: Self.origin)
        let bookmark = try #require(items.first)
        #expect(bookmark.title == "Unflag paper")
        #expect(bookmark.symbol == "bookmark.slash")
        #expect(bookmark.attributes == .destructive)

        annotations.resetWrites()
        bookmark.perform()
        #expect(grid.presentedViewController == nil)
        #expect(annotations.writes.isEmpty)
    }

    @Test("In a window, a bookmarked page's removal item makes the grid present the confirmation")
    func menuRemovalPresents() throws {
        annotations.bookmarked.insert(entry0)
        let (grid, window, _) = try hostedGrid()
        defer { unhost(window) }

        annotations.resetWrites()
        try item(grid.contextMenuItems(for: page0, at: Self.origin), titled: "Unflag paper").perform()

        try expectRemovalConfirmation(presentedBy: grid)
    }

    @Test("Each menu action does what its title says")
    func menuActions() throws {
        let (grid, window, _) = try hostedGrid(style: .dark)
        defer { unhost(window) }

        try item(grid.contextMenuItems(for: page0, at: Self.origin), titled: "Flag paper").perform()
        #expect(annotations.writes == [.toggleBookmark(entry0), .didBookmark(entry0)])

        // The add is counted even when the store has the bookmark by the
        // time the action runs.
        annotations.bookmarked = []
        annotations.resetWrites()
        let flag = try item(grid.contextMenuItems(for: page0, at: Self.origin), titled: "Flag paper")
        annotations.bookmarked.insert(entry0)
        flag.perform()
        #expect(annotations.writes == [.toggleBookmark(entry0), .didBookmark(entry0)])

        annotations.resetWrites()
        try item(grid.contextMenuItems(for: page0, at: Self.origin), titled: "Darken paper").perform()
        #expect(annotations.writes == [.setEnhance(lettersID, .standard)])
        annotations.resetWrites()
        try item(grid.contextMenuItems(for: page0, at: Self.origin), titled: "Darken paper").perform()
        #expect(annotations.writes == [.setEnhance(lettersID, nil)])

        try item(grid.contextMenuItems(for: page0, at: Self.origin), titled: "Open on another desk").perform()
        #expect(delegate.calls == [.newWindow(page0)])
        delegate.reset()
        try item(grid.contextMenuItems(for: page0, at: Self.origin), titled: "Put back").perform()
        #expect(delegate.calls == [.close(page0)])

        try item(grid.contextMenuItems(for: page0, at: Self.origin), titled: "Search paper").perform()
        #expect(grid.pendingFindIndexPath == Self.origin)
    }

    @Test("Search paper presents find on its page once the menu has closed; any other close reloads the visible pages")
    func menuFind() async throws {
        let (grid, window, collectionView) = try hostedGrid()
        defer { unhost(window) }
        window.makeKey()
        let configuration = UIContextMenuConfiguration()
        let pageView0 = try pageView(0, in: collectionView)
        let searchPaper = try item(grid.contextMenuItems(for: page0, at: Self.origin), titled: "Search paper")

        // Without an animator the request is dropped.
        searchPaper.perform()
        collectionView.delegate?.collectionView?(collectionView, willEndContextMenuInteraction: configuration, animator: nil)
        #expect(grid.pendingFindIndexPath == nil)

        searchPaper.perform()
        let animator = FakeContextMenuAnimator()
        collectionView.delegate?.collectionView?(collectionView, willEndContextMenuInteraction: configuration, animator: animator)
        #expect(grid.pendingFindIndexPath == nil)
        #expect(!pageView0.isFindNavigatorVisible)
        environment.resetRecords()
        animator.complete()
        try await PageInspection.waitUntil { pageView0.isFindNavigatorVisible }
        #expect(environment.renders.isEmpty)

        let shown = Set(visiblePageCells(collectionView).compactMap { collectionView.indexPath(for: $0)?.item })
        #expect(!shown.isEmpty)
        let closing = FakeContextMenuAnimator()
        collectionView.delegate?.collectionView?(collectionView, willEndContextMenuInteraction: configuration, animator: closing)
        #expect(environment.renders.isEmpty)
        closing.complete()
        #expect(Set(environment.renders.compactMap { render -> String? in
            if case .loaded(let id, _, _, _) = render { id } else { nil }
        }) == Set(shown.map { pages[$0].id }))
    }

    @Test("Outside the grid layout the menu opens only from the header; in it, anywhere")
    func headerGate() throws {
        let (grid, window, collectionView) = try hostedGrid()
        defer { unhost(window) }

        var cell0 = try cell(0, in: collectionView)
        let pageView0 = try #require(cell0.pageView)
        let body = collectionView.convert(CGPoint(x: cell0.bounds.midX, y: cell0.bounds.maxY - 20), from: cell0)
        let headerCentre = pageView0.headerView.convert(
            CGPoint(x: pageView0.headerView.bounds.midX, y: pageView0.headerView.bounds.midY), to: cell0)
        let header = collectionView.convert(headerCentre, from: cell0)

        #expect(grid.contextMenuConfiguration(forItemAt: Self.origin, point: body) == nil)
        #expect(grid.contextMenuConfiguration(forItemAt: Self.origin, point: header) != nil)

        grid.applyLayout(.grid, animated: false)
        collectionView.layoutIfNeeded()
        cell0 = try cell(0, in: collectionView)
        let gridBody = collectionView.convert(CGPoint(x: cell0.bounds.midX, y: cell0.bounds.maxY - 20), from: cell0)
        #expect(grid.contextMenuConfiguration(forItemAt: Self.origin, point: gridBody) != nil)

        #expect(grid.contextMenuConfiguration(forItemAt: IndexPath(item: pages.count, section: 0), point: gridBody) == nil)
    }

    // MARK: - Page view callbacks

    @Test("The header's bookmark button bookmarks the page and counts it")
    func headerBookmark() throws {
        let (_, window, collectionView) = try hostedGrid()
        defer { unhost(window) }

        let button = try PageInspection.headerButton(try pageView(0, in: collectionView), symbol: "bookmark")
        annotations.resetWrites()
        PageInspection.tap(button)

        #expect(annotations.writes == [.toggleBookmark(entry0), .didBookmark(entry0)])
        #expect(PageInspection.symbolName(button.configuration?.image) == "bookmark.fill")
    }

    @Test("In a window, the header's button on a bookmarked page makes the grid present the confirmation")
    func headerRemovalPresents() throws {
        annotations.bookmarked.insert(entry0)
        let (grid, window, collectionView) = try hostedGrid()
        defer { unhost(window) }

        let button = try PageInspection.headerButton(try pageView(0, in: collectionView), symbol: "bookmark.fill")
        annotations.resetWrites()
        PageInspection.tap(button)

        try expectRemovalConfirmation(presentedBy: grid)
    }

    /// Expects `grid` to present the removal confirmation, with nothing
    /// written yet. The test host never finishes a presentation, and UIKit
    /// drops a dismissal asked for during one, so the alert stays until the
    /// test takes the window down.
    private func expectRemovalConfirmation(presentedBy grid: PageGridViewController) throws {
        let alert = try #require(grid.presentedViewController as? UIAlertController)
        #expect(alert.title == "Unflag?")
        #expect(annotations.writes.isEmpty)
    }

    @Test("Each page view callback reaches the delegate or the annotations with its page")
    func callbacks() throws {
        let (_, window, collectionView) = try hostedGrid()
        defer { unhost(window) }
        let pageView0 = try pageView(0, in: collectionView)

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

        delegate.reset()
        PageInspection.tap(try PageInspection.headerButton(pageView0, symbol: "xmark.circle.fill"))
        PageInspection.tap(try PageInspection.headerButton(pageView0, symbol: "rectangle.badge.plus"))
        #expect(delegate.calls == [.close(page0), .newWindow(page0)])
    }

    @Test("A dragged page carries the environment's activity and the page itself")
    func drag() throws {
        let (_, window, collectionView) = try hostedGrid()
        defer { unhost(window) }

        let dragItem = try #require(try pageView(0, in: collectionView).onDragItemRequested?())
        #expect(dragItem.localObject as? PageItem == page0)
        // A test window joins the test host's scene when it has one.
        let sessionID = window.windowScene?.session.persistentIdentifier
        #expect(environment.activityRequests == [.init(pageID: page0.id, sessionID: sessionID)])
    }

    // MARK: - Enhance and refreshes

    @Test("The source's strength is applied as a page is displayed and after the strengths change, not on a reconfigure")
    func enhance() async throws {
        annotations.strengths[lettersID] = .standard
        let (grid, window, collectionView) = try hostedGrid(style: .dark)
        defer { unhost(window) }

        let webView = try pageView(0, in: collectionView).webView!
        #expect(webView.overrideUserInterfaceStyle == .light)

        annotations.resetReads()
        grid.applyLayout(.columns, animated: false)
        collectionView.layoutIfNeeded()
        #expect(annotations.reads.contains(.bookmark(entry0)))
        #expect(annotations.reads.contains(.openCount(entry0)))
        #expect(!annotations.reads.contains { if case .enhance = $0 { true } else { false } })

        annotations.strengths[lettersID] = nil
        annotations.enhanceSubject.send()
        try await PageInspection.waitUntil { webView.overrideUserInterfaceStyle == .unspecified }
    }

    @Test("refreshEnhanceDarkModeVisibility hides the enhance buttons once the control is not allowed, and shows them again")
    func enhanceVisibility() throws {
        let (grid, window, collectionView) = try hostedGrid(style: .dark)
        defer { unhost(window) }
        let buttons = try visiblePageCells(collectionView).map {
            try PageInspection.headerButton(try #require($0.pageView), symbol: "moon.stars")
        }
        #expect(!buttons.isEmpty)
        #expect(buttons.allSatisfy { !$0.isHidden })

        environment.allowsEnhanceControl = false
        grid.refreshEnhanceDarkModeVisibility()
        #expect(buttons.allSatisfy { $0.isHidden })

        environment.allowsEnhanceControl = true
        grid.refreshEnhanceDarkModeVisibility()
        #expect(buttons.allSatisfy { !$0.isHidden })
    }

    @Test("The publishers refresh visible pages; a grid subscribes once its view loads, and one never loaded neither subscribes nor reads")
    func publishers() async throws {
        let (_, window, collectionView) = try hostedGrid()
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
        let unloaded = makeGrid(environment: otherEnvironment)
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

    // MARK: - Zoom, anchors, index

    @Test("The zoom step is read once, when the first cell needs it, and not after setZoomLevel; it reaches every visible page")
    func zoom() throws {
        environment.initialZoomLevels[.grid] = 150
        let grid = makeGrid()
        let window = PageInspection.hostController(grid)
        defer { unhost(window) }
        #expect(environment.zoomRequests.isEmpty)
        grid.configure(pages: pages, animated: false)
        window.layoutIfNeeded()
        let collectionView = try #require(PageInspection.collectionView(in: grid.view))
        #expect(visiblePageCells(collectionView).count > 1)
        #expect(environment.zoomRequests == [.grid])
        #expect(zoomLevels(collectionView) == [150])

        grid.setZoomLevel(125)
        #expect(zoomLevels(collectionView) == [125])
        #expect(environment.zoomRequests == [.grid])

        let otherEnvironment = FakePageEnvironment()
        let zoomedFirst = makeGrid(environment: otherEnvironment)
        zoomedFirst.setZoomLevel(175)
        let otherWindow = PageInspection.hostController(zoomedFirst)
        defer { unhost(otherWindow) }
        zoomedFirst.configure(pages: pages, animated: false)
        otherWindow.layoutIfNeeded()
        let zoomedCollectionView = try #require(PageInspection.collectionView(in: zoomedFirst.view))
        #expect(visiblePageCells(zoomedCollectionView).count > 1)
        #expect(otherEnvironment.zoomRequests.isEmpty)
        #expect(zoomLevels(zoomedCollectionView) == [175])
    }

    /// The distinct zoom steps of the visible pages.
    private func zoomLevels(_ collectionView: UICollectionView) -> Set<Int> {
        Set(visiblePageCells(collectionView).compactMap { $0.pageView?.currentZoomLevel })
    }

    @Test("A page displayed after highlightKeyword is highlighted too")
    func highlightOnDisplay() throws {
        let (grid, window, collectionView) = try hostedGrid()
        defer { unhost(window) }
        let cell0 = try cell(0, in: collectionView)
        let pageView0 = try #require(cell0.pageView)

        grid.highlightKeyword("Harbour")
        #expect(pageView0.pendingHighlightKeyword == "Harbour")

        // As a page that was off screen when the keyword was set.
        pageView0.highlightKeyword(nil)
        collectionView.delegate?.collectionView?(collectionView, willDisplay: cell0, forItemAt: Self.origin)
        #expect(pageView0.pendingHighlightKeyword == "Harbour")
    }

    @Test("configure's DEBUG check accepts distinct ids and rejects a repeated one")
    func uniqueIDs() {
        #expect(PageItem.idsAreUnique([]))
        #expect(PageItem.idsAreUnique(pages))
        #expect(!PageItem.idsAreUnique(pages + [pages[1]]))
        // Ids come from the entry, so a page of the same entry repeats one
        // whatever its content.
        let sameEntry = FakeReferenceDomain.page(FakeReferenceDomain.letters.papers[2], in: FakeReferenceDomain.letters,
                                                 content: .loadFailed)
        #expect(sameEntry.id == page0.id)
        #expect(!PageItem.idsAreUnique([page0, sameEntry]))
    }

    @Test("A missing or empty anchor does nothing, and columns report the page at the middle as visible")
    func anchorsAndIndex() throws {
        // 800 pt wide: the middle falls in the first 400 pt column.
        let (grid, window, _) = try hostedGrid(size: CGSize(width: 800, height: 768))
        defer { unhost(window) }

        grid.scroll(toAnchor: nil)
        grid.scroll(toAnchor: "")
        #expect(grid.visiblePageIndex == 0)
    }

    @Test("Scrolled columns report the page at the middle of the view as visible")
    func scrolledColumnsIndex() throws {
        // 600 pt wide: narrower than two columns, so the middle falls in
        // the page whose leading edge is at the view's leading edge.
        let (grid, window, collectionView) = try hostedGrid(size: CGSize(width: 600, height: 768))
        defer { unhost(window) }
        let width = collectionView.bounds.width

        let page2 = try #require(collectionView.layoutAttributesForItem(at: IndexPath(item: 2, section: 0))).frame
        collectionView.contentOffset = CGPoint(x: page2.minX, y: 0)
        collectionView.layoutIfNeeded()
        #expect(grid.visiblePageIndex == 2)

        let page1 = try #require(collectionView.layoutAttributesForItem(at: IndexPath(item: 1, section: 0))).frame
        collectionView.contentOffset = CGPoint(x: page1.midX - width / 2, y: 0)
        collectionView.layoutIfNeeded()
        #expect(grid.visiblePageIndex == 1)
    }

    // MARK: - Diagnostics

    @Test("Diagnostics name the grid and its file, and nothing else, with no pictographs")
    func log() throws {
        var entries: [(message: String, file: String, line: Int)] = []
        let grid = makeGrid()
        grid.log = { message, file, line in entries.append((message, file, line)) }
        let window = PageInspection.hostController(grid)
        defer { unhost(window) }
        grid.configure(pages: pages, animated: false)
        window.layoutIfNeeded()

        let didLoad = try #require(entries.first { $0.message.contains("] PageGrid.viewDidLoad - safeArea:") })
        #expect(didLoad.message.hasPrefix("["))
        #expect(didLoad.file.hasSuffix("PageGridViewController.swift"))
        #expect(didLoad.line > 0)
        // Every message is the grid's own: its eight-character id in
        // brackets, then a grid method or one of the layout notes.
        let ownNotes = ["PageGrid.", "Safe area changed: ", "Size changed: ", "checkAndFixSafeAreaLayout - "]
        for entry in entries {
            let note = entry.message.dropFirst(11)
            #expect(entry.message.hasPrefix("[") && entry.message.dropFirst(9).hasPrefix("] "), "\(entry.message)")
            #expect(ownNotes.contains { note.hasPrefix($0) }, "\(entry.message)")
            #expect(!entry.message.unicodeScalars.contains { (0x1F000...0x1FAFF).contains($0.value) || (0x2600...0x27BF).contains($0.value) })
        }
    }
}

/// A context menu animator that keeps its completions until the test runs
/// them, as the menu's dismissal would.
@MainActor
private final class FakeContextMenuAnimator: NSObject, UIContextMenuInteractionAnimating {
    private var completions: [() -> Void] = []

    var previewViewController: UIViewController? { nil }

    func addAnimations(_ animations: @escaping () -> Void) {}

    func addCompletion(_ completion: @escaping () -> Void) {
        completions.append(completion)
    }

    func complete() {
        let pending = completions
        completions = []
        pending.forEach { $0() }
    }
}
#endif
