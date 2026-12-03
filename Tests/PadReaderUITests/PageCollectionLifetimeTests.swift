#if os(iOS)
import Testing
import UIKit
import PadReaderCore
@testable import PadReaderUI

/// Pins that the grid and the pager free their cells, and the page views
/// in them, when they are freed: no callback a cell's page view holds keeps
/// the cell alive.
@MainActor
@Suite
struct PageCollectionLifetimeTests {

    /// Gives UIKit a few turns of the main queue to release what it holds
    /// until then.
    private func settle(until freed: @MainActor () -> Bool) async throws {
        for _ in 0..<20 where !freed() {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    @Test("A grid's cells and page views are freed with the grid")
    func gridFreesCells() async throws {
        weak var weakGrid: PageGridViewController?
        weak var weakCell: PageCell?
        weak var weakPageView: PageView?
        try autoreleasepool {
            let grid = PageGridViewController(environment: FakePageEnvironment(),
                                              strings: FakeReferenceDomain.collectionStrings,
                                              symbols: FakeReferenceDomain.collectionSymbols)
            grid.view.frame = CGRect(x: 0, y: 0, width: 1024, height: 768)
            grid.configure(pages: FakeReferenceDomain.openPages(), animated: false)
            grid.view.layoutIfNeeded()
            let collectionView = try #require(PageInspection.collectionView(in: grid.view))
            let cell = try #require(collectionView.visibleCells.compactMap { $0 as? PageCell }.first)
            try #require(cell.pageView?.onFindTapped != nil)
            weakGrid = grid
            weakCell = cell
            weakPageView = cell.pageView
        }
        try await settle { weakGrid == nil && weakCell == nil && weakPageView == nil }
        #expect(weakGrid == nil)
        #expect(weakCell == nil)
        #expect(weakPageView == nil)
    }

    @Test("A pager's cells and page views are freed with the pager")
    func pagerFreesCells() async throws {
        weak var weakPager: PagePagerViewController?
        weak var weakCell: PagerPageCell?
        weak var weakPageView: PageView?
        try autoreleasepool {
            let pager = PagePagerViewController(environment: FakePageEnvironment(),
                                                strings: FakeReferenceDomain.collectionStrings,
                                                symbols: FakeReferenceDomain.collectionSymbols)
            pager.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
            pager.configure(pages: FakeReferenceDomain.openPages(), currentIndex: 0)
            pager.view.layoutIfNeeded()
            let collectionView = try #require(PageInspection.collectionView(in: pager.view))
            let cell = try #require(collectionView.visibleCells.compactMap { $0 as? PagerPageCell }.first)
            try #require(cell.pageView?.onFindTapped != nil)
            weakPager = pager
            weakCell = cell
            weakPageView = cell.pageView
        }
        try await settle { weakPager == nil && weakCell == nil && weakPageView == nil }
        #expect(weakPager == nil)
        #expect(weakCell == nil)
        #expect(weakPageView == nil)
    }
}
#endif
