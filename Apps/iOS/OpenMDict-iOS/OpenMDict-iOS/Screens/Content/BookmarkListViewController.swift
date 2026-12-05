//
//  BookmarkListViewController.swift
//  OpenMDict-iOS
//
//  OpenMDict's bookmarks: PadReaderUI's saved-entry list over the app's
//  bookmark, lookup history and dictionary metadata stores, in OpenMDict's
//  wording. The regular layout shows it in the supplementary column when
//  "Bookmarks" is selected in the sidebar; the compact layout in the
//  Bookmarks tab.
//

import PadReaderData
import PadReaderUI
import UIKit

final class BookmarkListViewController: SavedEntryListViewController {

    init() {
        super.init(
            provider: StoreBackedSavedEntryListProvider(
                bookmarks: BookmarkService.shared,
                history: LookupHistoryService.shared,
                sources: DictMetadataService.shared
            ),
            strings: .openMDict
        )
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Called with the tapped row, whether or not its dictionary is on this
    /// device; the shells open the article only when it is.
    var onBookmarkSelected: ((EntryRow) -> Void)? {
        get { onSelect }
        set { onSelect = newValue }
    }
}
