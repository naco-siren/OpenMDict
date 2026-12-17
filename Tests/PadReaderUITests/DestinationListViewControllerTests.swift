#if os(iOS)
import Foundation
import Testing
import UIKit
@testable import PadReaderUI

/// The reading room's places as a list, some of which close at times.
@MainActor
private final class ReadingRoomList: DestinationListViewController {
    var places = FakeReferenceDomain.destinations
    var onActivate: (() -> Void)?
    override var destinations: [SidebarDestination] { places }
    override func sceneDidActivate() { onActivate?() }
}

/// Pins the list of destinations: its rows in the app's order, taps, and
/// reading the destinations again when a scene becomes active.
@MainActor
@Suite(.serialized)
struct DestinationListViewControllerTests {

    typealias Domain = FakeReferenceDomain

    private func hosted() -> (ReadingRoomList, UICollectionView, UIWindow) {
        let list = ReadingRoomList(title: "Reading room")
        let window = PageInspection.hostController(UINavigationController(rootViewController: list))
        let collectionView = list.view.subviews.compactMap { $0 as? UICollectionView }[0]
        collectionView.layoutIfNeeded()
        return (list, collectionView, window)
    }

    private func unhost(_ window: UIWindow) {
        window.isHidden = true
        window.rootViewController = nil
    }

    @Test("The list shows the destinations in order, each with its symbol and one accessory")
    func rows() throws {
        let (list, collectionView, window) = hosted()
        defer { unhost(window) }

        #expect(list.title == "Reading room")
        #expect(list.navigationItem.largeTitleDisplayMode == .always)
        #expect(list.dataSource.snapshot().itemIdentifiers == Domain.destinations)
        for (index, destination) in Domain.destinations.enumerated() {
            let cell = try #require(collectionView.cellForItem(at: IndexPath(item: index, section: 0))
                                    as? UICollectionViewListCell)
            let content = try #require(cell.contentConfiguration as? UIListContentConfiguration)
            #expect(content.text == destination.title)
            #expect(PageInspection.symbolName(content.image) == destination.symbol)
            #expect(cell.accessories.count == 1)
        }
    }

    @Test("A tap says which destination and keeps no row selected, whatever the sidebar would do")
    func taps() throws {
        let (list, collectionView, window) = hosted()
        defer { unhost(window) }
        var opened: [SidebarDestination] = []
        list.onSelect = { opened.append($0) }
        for index in Domain.destinations.indices {
            let indexPath = IndexPath(item: index, section: 0)
            collectionView.selectItem(at: indexPath, animated: false, scrollPosition: [])
            collectionView.delegate?.collectionView?(collectionView, didSelectItemAt: indexPath)
            #expect(collectionView.indexPathsForSelectedItems == [])
        }
        #expect(opened == Domain.destinations)
    }

    @Test("A scene that becomes active asks the app first, then brings the destinations offered by then")
    func sceneActivation() {
        let (list, _, window) = hosted()
        defer { unhost(window) }
        var calls = 0
        list.onActivate = { [weak list] in
            calls += 1
            list?.places = [Domain.hours]
        }
        #expect(list.dataSource.snapshot().itemIdentifiers == Domain.destinations)
        NotificationCenter.default.post(name: UIScene.didActivateNotification, object: nil)
        #expect(calls == 1)
        #expect(list.dataSource.snapshot().itemIdentifiers == [Domain.hours])
    }

    @Test("The list is freed after it was used")
    func lifetime() async throws {
        weak var gone: DestinationListViewController?
        weak var view: UICollectionView?
        func use() {
            let (list, collectionView, window) = hosted()
            gone = list
            view = collectionView
            unhost(window)
        }
        use()
        for _ in 0..<50 where gone != nil || view != nil {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        #expect(gone == nil)
        #expect(view == nil)
    }
}
#endif
