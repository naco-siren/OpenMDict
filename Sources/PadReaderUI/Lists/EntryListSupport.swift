//
//  EntryListSupport.swift
//  PadReaderUI
//
//  What the saved-entry list and the history list share: what a row is
//  called, how it looks, the saved-entry list's sections, and the delegate
//  that passes taps on.
//

#if os(iOS)
import PadReaderCore
import UIKit

extension EntryRow {
    /// What a list shows and confirms for the row: its title, or its key
    /// when it has none.
    var listTitle: String { title ?? entry.key }
}

/// A section of the saved-entry list: one per date heading, or the one
/// untitled section of the open-count order. File-scope and nonisolated,
/// so the data source can hash it anywhere.
enum EntryListSection: Hashable, Sendable {
    case dateGroup(String)
    case all

    /// The section's heading; nil for the untitled section.
    static func title(of section: EntryListSection) -> String? {
        switch section {
        case .dateGroup(let title): return title
        case .all: return nil
        }
    }
}

/// How a row looks: its title, then its source's name; when the source is
/// not available, that it is not, after the name when there is one, and
/// the whole row dimmed.
@MainActor
enum EntryListRows {
    static func content(
        of row: EntryRow,
        symbol: String,
        sourceUnavailable: String,
        base: UIListContentConfiguration
    ) -> UIListContentConfiguration {
        var content = base
        content.text = row.listTitle
        if row.isSourceAvailable {
            content.secondaryText = row.sourceTitle
            content.secondaryTextProperties.color = .secondaryLabel
            content.textProperties.color = .label
            content.image = UIImage(systemName: symbol)
            content.imageProperties.tintColor = .secondaryLabel
        } else {
            content.secondaryText = row.sourceTitle.isEmpty
                ? sourceUnavailable
                : "\(row.sourceTitle) · \(sourceUnavailable)"
            content.secondaryTextProperties.color = .tertiaryLabel
            content.textProperties.color = .secondaryLabel
            content.image = UIImage(systemName: symbol)
            content.imageProperties.tintColor = .tertiaryLabel
        }
        return content
    }
}

/// The collection view's delegate for a list of entries. It passes a tap
/// on after deselecting the row, so no delegate method is part of the
/// list's own interface.
@MainActor
final class EntryListSelection: NSObject, UICollectionViewDelegate {
    var onSelectItem: ((IndexPath) -> Void)?

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        onSelectItem?(indexPath)
    }
}
#endif
