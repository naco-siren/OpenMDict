#if os(iOS)
import Foundation
import Testing
import UIKit
import WebKit
import PadReaderCore
@testable import PadReaderUI

/// Pins the pager cell: it builds its page view once, from the
/// environment's `.pagerPageCell` configuration, applies its source's
/// enhance strength when configured, sets the header and the open-count row
/// from the annotations, loads content only when the page or its content
/// changes, and does nothing before its first configure.
@MainActor
@Suite
struct PagerPageCellTests {

    // MARK: - Helpers

    private static let box = FakeReferenceDomain.letters
    private static let paper = FakeReferenceDomain.letters.papers[2]
    private static let otherPaper = FakeReferenceDomain.letters.papers[0]

    private func makeCell() -> PagerPageCell {
        PagerPageCell(frame: CGRect(x: 0, y: 0, width: 400, height: 600))
    }

    private func makePage(_ paper: FakeReferenceDomain.Paper = PagerPageCellTests.paper,
                          content: PageContent = .loaded(html: "Dear sir", css: nil),
                          resolvedFrom: String? = nil) -> PageItem {
        FakeReferenceDomain.page(paper, in: Self.box, content: content, resolvedFrom: resolvedFrom)
    }

    // MARK: - Before the first configure

    @Test("A cell that was never configured has no page view and ignores every call")
    func unconfigured() {
        let cell = makeCell()
        #expect(cell.pageView == nil)
        #expect(!cell.isFindNavigatorVisible)

        cell.setZoomLevel(120)
        cell.setDarkModeEnhance(strength: .standard)
        cell.scroll(toAnchor: "p2")
        cell.refreshBookmarkState()
        cell.refreshOpenCount()
        if #available(iOS 16, *) {
            cell.presentFind()
            cell.dismissFind()
        }
        cell.prepareForReuse()
        cell.traitCollectionDidChange(UITraitCollection(userInterfaceStyle: .dark))

        #expect(cell.pageView == nil)
        #expect(!cell.isFindNavigatorVisible)
    }

    // MARK: - Page view

    @Test("The first configure builds a pager page view filling the content view")
    func firstConfigureBuildsPageView() throws {
        let cell = makeCell()
        let environment = FakePageEnvironment()
        cell.configure(makePage(), environment: environment)

        #expect(environment.configurationRequests == [.pagerPageCell])
        let pageView = try #require(cell.pageView)
        #expect(pageView.superview === cell.contentView)
        cell.layoutIfNeeded()
        #expect(pageView.frame == cell.contentView.bounds)
    }

    @Test("A reused cell keeps its page view and asks for no new configuration")
    func reuseKeepsPageView() throws {
        let cell = makeCell()
        let environment = FakePageEnvironment()
        cell.configure(makePage(), environment: environment)
        let first = try #require(cell.pageView)

        cell.prepareForReuse()
        cell.configure(makePage(Self.otherPaper), environment: environment)

        #expect(cell.pageView === first)
        #expect(environment.configurationRequests == [.pagerPageCell])
    }

    // MARK: - Enhance

    @Test("Configure reads and applies the source's enhance strength")
    func enhanceApplied() throws {
        let cell = makeCell()
        let environment = FakePageEnvironment()
        let page = makePage()
        environment.fakeAnnotations.strengths[Self.box.id] = .bright
        cell.configure(page, environment: environment)

        #expect(environment.fakeAnnotations.reads
                == [.bookmark(page.entry), .openCount(page.entry), .enhance(Self.box.id)])
        let pageView = try #require(cell.pageView)
        #expect(pageView.webView.overrideUserInterfaceStyle == .light)
    }

    @Test("Without a strength configure still reads it and leaves the page unrecoloured")
    func enhanceAbsent() throws {
        let cell = makeCell()
        let environment = FakePageEnvironment()
        let page = makePage()
        cell.configure(page, environment: environment)

        #expect(environment.fakeAnnotations.reads
                == [.bookmark(page.entry), .openCount(page.entry), .enhance(Self.box.id)])
        let pageView = try #require(cell.pageView)
        #expect(pageView.webView.overrideUserInterfaceStyle == .unspecified)
    }

    @Test("A reused cell showing a source without a strength leaves the page unrecoloured")
    func enhanceClearedOnReuse() throws {
        let cell = makeCell()
        let environment = FakePageEnvironment()
        environment.fakeAnnotations.strengths[Self.box.id] = .bright
        cell.configure(makePage(), environment: environment)
        let pageView = try #require(cell.pageView)
        try #require(pageView.webView.overrideUserInterfaceStyle == .light)

        cell.prepareForReuse()
        let ledgers = FakeReferenceDomain.ledgers
        cell.configure(FakeReferenceDomain.page(ledgers.papers[0], in: ledgers,
                                                content: .loaded(html: "Accounts", css: nil)),
                       environment: environment)
        #expect(pageView.webView.overrideUserInterfaceStyle == .unspecified)
    }

    // MARK: - Header

    @Test("The header shows the display title, the box and the bookmark")
    func header() throws {
        let cell = makeCell()
        let environment = FakePageEnvironment()
        let page = makePage()
        environment.fakeAnnotations.bookmarked = [page.entry]
        cell.configure(page, environment: environment)

        let pageView = try #require(cell.pageView)
        #expect(pageView.titleLabel.text == page.displayTitle)
        #expect(pageView.titleLabel.text == "A Reply in Winter")
        #expect(pageView.subtitleLabel.text == Self.box.title)
        #expect(pageView.currentSourceID == Self.box.id)
        #expect(pageView.isBookmarked)

        let resolved = makePage(resolvedFrom: "reply")
        environment.fakeAnnotations.bookmarked = []
        cell.configure(resolved, environment: environment)
        #expect(pageView.titleLabel.text == "reply → A Reply in Winter")
        #expect(!pageView.isBookmarked)
    }

    // MARK: - Open count

    @Test("The open-count row follows the annotations, and refreshes read them again")
    func openCount() throws {
        let cell = makeCell()
        let environment = FakePageEnvironment()
        let page = makePage()
        cell.configure(page, environment: environment)
        let pageView = try #require(cell.pageView)
        #expect(PageInspection.openCountLabel(pageView)?.isHidden == true)

        environment.fakeAnnotations.openCounts[page.entry] = 3
        cell.configure(page, environment: environment)
        #expect(PageInspection.openCountLabel(pageView)?.isHidden == false)
        #expect(PageInspection.openCountLabel(pageView)?.text == "Read 3 times")

        environment.fakeAnnotations.openCounts[page.entry] = 0
        cell.configure(page, environment: environment)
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
        cell.configure(page, environment: environment)
        let pageView = try #require(cell.pageView)
        try #require(PageInspection.openCountLabel(pageView)?.isHidden == false)

        environment.fakeAnnotations.openCounts[page.entry] = nil
        cell.configure(page, environment: environment)
        #expect(PageInspection.openCountLabel(pageView)?.isHidden == true)
    }

    @Test("A count that goes away hides the open-count row on refresh")
    func openCountRemovedOnRefresh() throws {
        let cell = makeCell()
        let environment = FakePageEnvironment()
        let page = makePage()
        environment.fakeAnnotations.openCounts[page.entry] = 3
        cell.configure(page, environment: environment)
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
        cell.configure(page, environment: first)
        let pageView = try #require(cell.pageView)

        first.fakeAnnotations.resetReads()
        second.fakeAnnotations.bookmarked = [page.entry]
        second.fakeAnnotations.openCounts[page.entry] = 4
        second.fakeAnnotations.strengths[Self.box.id] = .bright
        cell.configure(page, environment: second)
        #expect(pageView.isBookmarked)
        #expect(PageInspection.openCountLabel(pageView)?.text == "Read 4 times")
        #expect(pageView.webView.overrideUserInterfaceStyle == .light)
        #expect(second.fakeAnnotations.reads
                == [.bookmark(page.entry), .openCount(page.entry), .enhance(Self.box.id)])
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

        cell.configure(page, environment: environment)
        cell.configure(page, environment: environment)
        #expect(environment.renders.count == 1)

        cell.configure(makePage(content: .loaded(html: "Dear madam", css: nil)), environment: environment)
        #expect(environment.renders.count == 2)

        cell.configure(makePage(Self.otherPaper), environment: environment)
        #expect(environment.renders.count == 3)

        cell.prepareForReuse()
        cell.configure(makePage(Self.otherPaper), environment: environment)
        #expect(environment.renders.count == 4)
    }

    // MARK: - No grid behaviour

    @Test("A pager page scrolls and takes touches")
    func noGridBehaviour() throws {
        let cell = makeCell()
        cell.configure(makePage(), environment: FakePageEnvironment())
        let pageView = try #require(cell.pageView)
        #expect(pageView.webView.scrollView.isScrollEnabled)
        #expect(pageView.webView.isUserInteractionEnabled)
    }

    // MARK: - Appearance

    @Test("A change of colour appearance renders the page again; the same appearance does not")
    func traitChangeReload() throws {
        let cell = makeCell()
        let window = PageInspection.host(cell, style: .dark)
        let environment = FakePageEnvironment()
        let page = makePage()
        cell.configure(page, environment: environment)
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
