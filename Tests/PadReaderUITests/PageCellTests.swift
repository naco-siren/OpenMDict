#if os(iOS)
import Foundation
import Testing
import UIKit
import WebKit
import PadReaderCore
@testable import PadReaderUI

/// Pins the collection cell: it builds its page view once, from the
/// environment's `.pageCell` configuration, sets the header and the
/// open-count row from the annotations, loads content only when the page
/// or its content changes, turns the grid's preview behaviours on and off,
/// and does nothing before its first configure.
@MainActor
@Suite
struct PageCellTests {

    // MARK: - Helpers

    private static let box = FakeReferenceDomain.letters
    private static let paper = FakeReferenceDomain.letters.papers[2]
    private static let otherPaper = FakeReferenceDomain.letters.papers[0]

    private func makeCell() -> PageCell {
        PageCell(frame: CGRect(x: 0, y: 0, width: 400, height: 600))
    }

    private func makePage(_ paper: FakeReferenceDomain.Paper = PageCellTests.paper,
                          content: PageContent = .loaded(html: "Dear sir", css: nil),
                          resolvedFrom: String? = nil) -> PageItem {
        FakeReferenceDomain.page(paper, in: Self.box, content: content, resolvedFrom: resolvedFrom)
    }

    private func renderCount(_ environment: FakePageEnvironment) -> Int {
        environment.renders.count
    }

    // MARK: - Before the first configure

    @Test("A cell that was never configured has no page view and ignores every call")
    func unconfigured() {
        let cell = makeCell()
        #expect(cell.pageView == nil)

        cell.setZoomLevel(120)
        cell.setDarkModeEnhance(strength: .standard)
        cell.scroll(toAnchor: "p2")
        cell.refreshBookmarkState()
        cell.refreshOpenCount()
        cell.reloadPage()
        cell.setWebViewInteractive(false)
        cell.highlightKeyword("winter")
        if #available(iOS 16, *) {
            cell.presentFind()
            cell.dismissFind()
        }
        cell.prepareForReuse()
        cell.traitCollectionDidChange(UITraitCollection(userInterfaceStyle: .dark))

        #expect(cell.pageView == nil)
        #expect(!cell.isPointInHeader(.zero))
    }

    // MARK: - Page view

    @Test("The first configure builds a collection page view filling the content view")
    func firstConfigureBuildsPageView() throws {
        let cell = makeCell()
        let environment = FakePageEnvironment()
        cell.configure(makePage(), layoutMode: .columns, environment: environment)

        #expect(environment.configurationRequests == [.pageCell])
        let pageView = try #require(cell.pageView)
        #expect(pageView.superview === cell.contentView)
        cell.layoutIfNeeded()
        #expect(pageView.frame == cell.contentView.bounds)
    }

    @Test("A reused cell keeps its page view and asks for no new configuration")
    func reuseKeepsPageView() throws {
        let cell = makeCell()
        let environment = FakePageEnvironment()
        cell.configure(makePage(), layoutMode: .columns, environment: environment)
        let first = try #require(cell.pageView)

        cell.prepareForReuse()
        cell.configure(makePage(Self.otherPaper), layoutMode: .columns, environment: environment)

        #expect(cell.pageView === first)
        #expect(environment.configurationRequests == [.pageCell])
    }

    // MARK: - Header

    @Test("The header shows the display title, the box and the bookmark")
    func header() throws {
        let cell = makeCell()
        let environment = FakePageEnvironment()
        let page = makePage()
        environment.fakeAnnotations.bookmarked = [page.entry]
        cell.configure(page, layoutMode: .columns, environment: environment)

        let pageView = try #require(cell.pageView)
        #expect(pageView.titleLabel.text == page.displayTitle)
        #expect(pageView.titleLabel.text == "A Reply in Winter")
        #expect(pageView.subtitleLabel.text == Self.box.title)
        #expect(pageView.currentSourceID == Self.box.id)
        #expect(pageView.isBookmarked)

        let resolved = makePage(resolvedFrom: "reply")
        environment.fakeAnnotations.bookmarked = []
        cell.configure(resolved, layoutMode: .columns, environment: environment)
        #expect(pageView.titleLabel.text == "reply → A Reply in Winter")
        #expect(!pageView.isBookmarked)
    }

    // MARK: - Open count

    @Test("The open-count row follows the annotations, and refreshes read them again")
    func openCount() throws {
        let cell = makeCell()
        let environment = FakePageEnvironment()
        let page = makePage()
        cell.configure(page, layoutMode: .columns, environment: environment)
        let pageView = try #require(cell.pageView)
        #expect(PageInspection.openCountLabel(pageView)?.isHidden == true)

        environment.fakeAnnotations.openCounts[page.entry] = 3
        cell.configure(page, layoutMode: .columns, environment: environment)
        #expect(PageInspection.openCountLabel(pageView)?.isHidden == false)
        #expect(PageInspection.openCountLabel(pageView)?.text == "Read 3 times")

        environment.fakeAnnotations.openCounts[page.entry] = 0
        cell.configure(page, layoutMode: .columns, environment: environment)
        #expect(PageInspection.openCountLabel(pageView)?.isHidden == false)
        #expect(PageInspection.openCountLabel(pageView)?.text == "Read 0 times")

        environment.fakeAnnotations.openCounts[page.entry] = 7
        environment.fakeAnnotations.bookmarked = [page.entry]
        cell.refreshOpenCount()
        cell.refreshBookmarkState()
        #expect(PageInspection.openCountLabel(pageView)?.text == "Read 7 times")
        #expect(pageView.isBookmarked)

        cell.prepareForReuse()
        environment.fakeAnnotations.resetReads()
        cell.refreshOpenCount()
        cell.refreshBookmarkState()
        #expect(environment.fakeAnnotations.reads.isEmpty)
    }

    @Test("A count that goes away hides the open-count row on configure")
    func openCountRemovedOnConfigure() throws {
        let cell = makeCell()
        let environment = FakePageEnvironment()
        let page = makePage()
        environment.fakeAnnotations.openCounts[page.entry] = 3
        cell.configure(page, layoutMode: .columns, environment: environment)
        let pageView = try #require(cell.pageView)
        try #require(PageInspection.openCountLabel(pageView)?.isHidden == false)

        environment.fakeAnnotations.openCounts[page.entry] = nil
        cell.configure(page, layoutMode: .columns, environment: environment)
        #expect(PageInspection.openCountLabel(pageView)?.isHidden == true)
    }

    @Test("A count that goes away hides the open-count row on refresh")
    func openCountRemovedOnRefresh() throws {
        let cell = makeCell()
        let environment = FakePageEnvironment()
        let page = makePage()
        environment.fakeAnnotations.openCounts[page.entry] = 3
        cell.configure(page, layoutMode: .columns, environment: environment)
        let pageView = try #require(cell.pageView)
        try #require(PageInspection.openCountLabel(pageView)?.isHidden == false)

        environment.fakeAnnotations.openCounts[page.entry] = nil
        cell.refreshOpenCount()
        #expect(PageInspection.openCountLabel(pageView)?.isHidden == true)
    }

    // MARK: - Environment

    @Test("With another environment the cell keeps its page view and reads that environment, also on refresh")
    func laterEnvironment() throws {
        let cell = makeCell()
        let first = FakePageEnvironment()
        let second = FakePageEnvironment()
        let page = makePage()
        first.fakeAnnotations.openCounts[page.entry] = 1
        cell.configure(page, layoutMode: .columns, environment: first)
        let pageView = try #require(cell.pageView)

        first.fakeAnnotations.resetReads()
        second.fakeAnnotations.bookmarked = [page.entry]
        second.fakeAnnotations.openCounts[page.entry] = 4
        cell.configure(page, layoutMode: .columns, environment: second)
        #expect(pageView.isBookmarked)
        #expect(PageInspection.openCountLabel(pageView)?.text == "Read 4 times")
        #expect(second.fakeAnnotations.reads == [.bookmark(page.entry), .openCount(page.entry)])
        #expect(second.configurationRequests.isEmpty)

        second.fakeAnnotations.resetReads()
        second.fakeAnnotations.bookmarked = []
        second.fakeAnnotations.openCounts[page.entry] = 5
        cell.refreshOpenCount()
        cell.refreshBookmarkState()
        #expect(second.fakeAnnotations.reads == [.openCount(page.entry), .bookmark(page.entry)])
        #expect(PageInspection.openCountLabel(pageView)?.text == "Read 5 times")
        #expect(!pageView.isBookmarked)
        #expect(first.fakeAnnotations.reads.isEmpty)
    }

    // MARK: - Loading

    @Test("Content loads only when the page or its content changes, and again after reuse")
    func loadRule() {
        let cell = makeCell()
        let environment = FakePageEnvironment()
        let page = makePage()

        cell.configure(page, layoutMode: .columns, environment: environment)
        cell.configure(page, layoutMode: .columns, environment: environment)
        #expect(renderCount(environment) == 1)

        cell.configure(makePage(content: .loaded(html: "Dear madam", css: nil)),
                       layoutMode: .columns, environment: environment)
        #expect(renderCount(environment) == 2)

        cell.configure(makePage(Self.otherPaper), layoutMode: .columns, environment: environment)
        #expect(renderCount(environment) == 3)

        cell.prepareForReuse()
        cell.configure(makePage(Self.otherPaper), layoutMode: .columns, environment: environment)
        #expect(renderCount(environment) == 4)
    }

    // MARK: - Grid

    private func configureHosted(_ layoutMode: PageLayoutMode) throws -> (PageCell, PageView, UIWindow) {
        let cell = makeCell()
        let window = PageInspection.host(cell, style: .dark)
        cell.configure(makePage(), layoutMode: layoutMode, environment: FakePageEnvironment())
        window.layoutIfNeeded()
        let pageView = try #require(cell.pageView)
        try #require(pageView.traitCollection.userInterfaceStyle == .dark)
        return (cell, pageView, window)
    }

    @Test("In the grid a page neither scrolls nor takes touches, and has no find or enhance button")
    func gridBehaviours() throws {
        let (_, pageView, window) = try configureHosted(.grid)
        #expect(!pageView.webView.scrollView.isScrollEnabled)
        #expect(!pageView.webView.isUserInteractionEnabled)
        if #available(iOS 16, *) {
            #expect(try PageInspection.headerButton(pageView, symbol: "magnifyingglass").isHidden)
        }
        #expect(try PageInspection.headerButton(pageView, symbol: "moon.stars").isHidden)
        _ = window
    }

    @Test("In columns and list a page scrolls, takes touches, and has the find and enhance buttons",
          arguments: [PageLayoutMode.columns, .list])
    func nonGridBehaviours(_ layoutMode: PageLayoutMode) throws {
        let (_, pageView, window) = try configureHosted(layoutMode)
        #expect(pageView.webView.scrollView.isScrollEnabled)
        #expect(pageView.webView.isUserInteractionEnabled)
        if #available(iOS 16, *) {
            #expect(try !PageInspection.headerButton(pageView, symbol: "magnifyingglass").isHidden)
        }
        #expect(try !PageInspection.headerButton(pageView, symbol: "moon.stars").isHidden)
        _ = window
    }

    @Test("A cell configured for the grid and then for columns gets the columns behaviours back")
    func gridThenColumns() throws {
        let (cell, pageView, window) = try configureHosted(.grid)
        cell.configure(makePage(), layoutMode: .columns, environment: FakePageEnvironment())
        #expect(pageView.webView.scrollView.isScrollEnabled)
        #expect(pageView.webView.isUserInteractionEnabled)
        if #available(iOS 16, *) {
            #expect(try !PageInspection.headerButton(pageView, symbol: "magnifyingglass").isHidden)
        }
        #expect(try !PageInspection.headerButton(pageView, symbol: "moon.stars").isHidden)
        _ = window
    }

    // MARK: - Enhance

    @Test("The cell reads the bookmark and the open count, never the enhance strength")
    func noEnhanceRead() throws {
        let cell = makeCell()
        let environment = FakePageEnvironment()
        let page = makePage()
        environment.fakeAnnotations.strengths[Self.box.id] = .bright
        cell.configure(page, layoutMode: .columns, environment: environment)

        #expect(environment.fakeAnnotations.reads == [.bookmark(page.entry), .openCount(page.entry)])
        let pageView = try #require(cell.pageView)
        #expect(pageView.webView.overrideUserInterfaceStyle == .unspecified)
    }

    @Test("The forwarders reach the page view")
    func forwarders() throws {
        let cell = makeCell()
        let window = PageInspection.host(cell, style: .light)
        cell.configure(makePage(), layoutMode: .columns, environment: FakePageEnvironment())
        window.layoutIfNeeded()
        let pageView = try #require(cell.pageView)

        cell.setDarkModeEnhance(strength: .standard)
        #expect(pageView.webView.overrideUserInterfaceStyle == .light)

        let headerFrame = pageView.headerView.frame
        let centre = CGPoint(x: headerFrame.midX, y: headerFrame.midY)
        #expect(cell.isPointInHeader(centre))

        cell.setWebViewInteractive(false)
        #expect(!pageView.webView.isUserInteractionEnabled)
        _ = window
    }

    // MARK: - Appearance

    @Test("A change of colour appearance renders the page again; the same appearance does not")
    func traitChangeReload() throws {
        let cell = makeCell()
        let window = PageInspection.host(cell, style: .dark)
        let environment = FakePageEnvironment()
        let page = makePage()
        cell.configure(page, layoutMode: .columns, environment: environment)
        window.layoutIfNeeded()
        try #require(cell.traitCollection.userInterfaceStyle == .dark)
        #expect(environment.renders == [.loaded(id: page.id, html: "Dear sir", css: nil, style: .dark)])
        environment.resetRecords()

        // The previous collections differ from the cell's own only in the
        // style, since any other colour trait, such as the interface level,
        // also counts as a change of colour appearance.
        let light = UITraitCollection(traitsFrom: [cell.traitCollection, UITraitCollection(userInterfaceStyle: .light)])
        cell.traitCollectionDidChange(light)
        #expect(environment.renders == [.loaded(id: page.id, html: "Dear sir", css: nil, style: .dark)])

        environment.resetRecords()
        let dark = UITraitCollection(traitsFrom: [cell.traitCollection, UITraitCollection(userInterfaceStyle: .dark)])
        cell.traitCollectionDidChange(dark)
        #expect(environment.renders.isEmpty)
        _ = window
    }
}
#endif
