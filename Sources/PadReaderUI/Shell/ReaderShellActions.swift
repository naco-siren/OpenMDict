//
//  ReaderShellActions.swift
//  PadReaderUI
//
//  The commands of the split shell that a menu item or a key cannot run as
//  they are, because they take an argument: one action for each value the
//  main menu offers.
//

#if os(iOS)
import PadReaderCore
import UIKit

extension ReaderSplitViewController {

    // MARK: - Collections and sources

    @objc func searchInFirstCollection() { searchInCollection(at: 0) }

    @objc func searchInCollection1() { searchInCollection(at: 1) }
    @objc func searchInCollection2() { searchInCollection(at: 2) }
    @objc func searchInCollection3() { searchInCollection(at: 3) }
    @objc func searchInCollection4() { searchInCollection(at: 4) }
    @objc func searchInCollection5() { searchInCollection(at: 5) }
    @objc func searchInCollection6() { searchInCollection(at: 6) }
    @objc func searchInCollection7() { searchInCollection(at: 7) }
    @objc func searchInCollection8() { searchInCollection(at: 8) }
    @objc func searchInCollection9() { searchInCollection(at: 9) }

    @objc func searchInSource1() { searchInSource(at: 0) }
    @objc func searchInSource2() { searchInSource(at: 1) }
    @objc func searchInSource3() { searchInSource(at: 2) }
    @objc func searchInSource4() { searchInSource(at: 3) }
    @objc func searchInSource5() { searchInSource(at: 4) }
    @objc func searchInSource6() { searchInSource(at: 5) }
    @objc func searchInSource7() { searchInSource(at: 6) }
    @objc func searchInSource8() { searchInSource(at: 7) }
    @objc func searchInSource9() { searchInSource(at: 8) }

    @objc func searchInPreviousScope() { searchInNeighbour(.previous) }
    @objc func searchInNextScope() { searchInNeighbour(.next) }

    static let firstCollectionAction = #selector(searchInFirstCollection)

    /// The actions for the collections after the first, in their order.
    static let collectionActions = [
        #selector(searchInCollection1), #selector(searchInCollection2), #selector(searchInCollection3),
        #selector(searchInCollection4), #selector(searchInCollection5), #selector(searchInCollection6),
        #selector(searchInCollection7), #selector(searchInCollection8), #selector(searchInCollection9),
    ]

    /// The actions for the sources of the default collection, in their
    /// order.
    static let sourceActions = [
        #selector(searchInSource1), #selector(searchInSource2), #selector(searchInSource3),
        #selector(searchInSource4), #selector(searchInSource5), #selector(searchInSource6),
        #selector(searchInSource7), #selector(searchInSource8), #selector(searchInSource9),
    ]

    // MARK: - Page layouts

    @objc func showColumnsLayout() { setPageLayout(.columns) }
    @objc func showGridLayout() { setPageLayout(.grid) }
    @objc func showListLayout() { setPageLayout(.list) }

    private static let layoutActions = [
        #selector(showColumnsLayout), #selector(showGridLayout), #selector(showListLayout),
    ]

    // MARK: - Availability

    /// The command behind `action` whose availability depends on the layout
    /// or on the library, if it is one.
    static func command(for action: Selector) -> ShortcutAvailability.Command? {
        if layoutActions.contains(action) {
            return .setPageLayout
        }
        if action == firstCollectionAction {
            return .selectFirstCollection
        }
        if let index = collectionActions.firstIndex(of: action) {
            return .selectCollection(at: index + 1)
        }
        if let index = sourceActions.firstIndex(of: action) {
            return .selectSource(at: index)
        }
        return nil
    }
}
#endif
