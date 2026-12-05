//
//  LookupHistoryListViewController.swift
//  OpenMDict-iOS
//
//  OpenMDict's lookup history: PadReaderUI's history list over the app's
//  lookup history and dictionary metadata stores, in OpenMDict's wording.
//  The regular layout shows it in the supplementary column when "Lookup
//  History" is selected in the sidebar; the compact layout in the History
//  tab.
//

import PadReaderData
import PadReaderUI
import UIKit

final class LookupHistoryListViewController: HistoryListViewController {

    init() {
        super.init(
            provider: StoreBackedHistoryListProvider(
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
    var onHistorySelected: ((EntryRow) -> Void)? {
        get { onSelect }
        set { onSelect = newValue }
    }
}
