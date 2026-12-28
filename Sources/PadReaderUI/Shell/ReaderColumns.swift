//
//  ReaderColumns.swift
//  PadReaderUI
//
//  What the second and third column of the split shell show together.
//

import PadReaderCore

/// One of the pairs of screens the two columns beside the sidebar show.
enum ReaderColumns: CaseIterable {
    /// The query list and the pages.
    case query
    /// The saved entries and the pages.
    case savedEntries
    /// The history and the pages.
    case history
    /// A source's details and the files that belong to it.
    case source
    /// A collection's details and its members.
    case collection

    /// Whether these are management screens. The others have the pages in
    /// the third column.
    var isManagement: Bool {
        switch self {
        case .query, .savedEntries, .history: false
        case .source, .collection: true
        }
    }

    /// The tab of the compact layout that shows the same.
    var tab: ReaderTab {
        switch self {
        case .query: .query
        case .savedEntries: .savedEntries
        case .history: .history
        case .source, .collection: .management
        }
    }

    /// The preferred width of the second column, as a fraction of the
    /// window's. Forms need more room than lists.
    var widthFraction: Double { isManagement ? 0.4 : 0.25 }

    /// The least width of the second column.
    var minimumWidth: Double { isManagement ? 400 : 250 }
}
