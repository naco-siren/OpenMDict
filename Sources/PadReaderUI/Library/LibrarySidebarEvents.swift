//
//  LibrarySidebarEvents.swift
//  PadReaderUI
//
//  Receives what UIKit reports to the sidebar's list: whether a row can be
//  selected, taps, the context menu, and rows about to show.
//
//  Why: conforming the open sidebar itself would make every delegate method
//  part of its interface, for each app's subclass to see and collide with.
//

#if os(iOS)
import UIKit

/// The delegate of the sidebar's list. UIKit holds it weakly, the sidebar
/// strongly, and it holds the sidebar weakly.
@MainActor
final class LibrarySidebarEvents: NSObject, UICollectionViewDelegate {
    weak var sidebar: LibrarySidebarViewController?

    /// A row made ahead of time may have missed a change: the sidebar tells
    /// only the rows on screen to update.
    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell,
                        forItemAt indexPath: IndexPath) {
        cell.setNeedsUpdateConfiguration()
    }

    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        sidebar?.canSelectRow(at: indexPath) ?? false
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        sidebar?.selectRow(at: indexPath)
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemAt indexPath: IndexPath,
                        point: CGPoint) -> UIContextMenuConfiguration? {
        sidebar?.contextMenu(at: indexPath)
    }
}
#endif
