//
//  OpenMDictEntryLists.swift
//  OpenMDict-iOS
//
//  OpenMDict's wording for PadReaderUI's bookmarks and lookup history
//  lists, from the existing L10n strings, and the names the shells use for
//  a row's word, dictionary and availability.
//

import PadReaderCore
import PadReaderUI

extension SavedEntryListStrings {
    static var openMDict: SavedEntryListStrings {
        SavedEntryListStrings(
            title: L10n.Bookmarks.title,
            sortMenu: L10n.BookmarkSort.sortBy,
            bySavedDate: L10n.BookmarkSort.byBookmarkDate,
            byLastOpened: L10n.BookmarkSort.byLastLookup,
            byOpenCount: L10n.BookmarkSort.byLookupCount,
            ascending: L10n.BookmarkSort.ascending,
            descending: L10n.BookmarkSort.descending,
            clearAll: L10n.Bookmarks.clearAll,
            clearAllMessage: L10n.Bookmarks.clearAllConfirm,
            remove: L10n.Bookmarks.removeBookmark,
            removeMessage: { L10n.Bookmarks.removeBookmarkMessage(word: $0, dictName: $1) },
            cancel: L10n.cancel,
            delete: L10n.delete,
            emptyTitle: L10n.Bookmarks.empty,
            emptyMessage: L10n.Bookmarks.emptySubtitle,
            sourceUnavailable: L10n.dictUnavailable,
            dateTitle: { $0.openMDictTitle },
            undatedTitle: L10n.HistorySection.unknown
        )
    }
}

extension HistoryListStrings {
    static var openMDict: HistoryListStrings {
        HistoryListStrings(
            title: L10n.LookupHistory.title,
            clearAll: L10n.History.clearAll,
            clearAllTitle: L10n.LookupHistory.clearAllConfirmTitle,
            clearAllMessage: L10n.LookupHistory.clearAllConfirmMessage,
            delete: L10n.delete,
            cancel: L10n.cancel,
            emptyTitle: L10n.LookupHistory.empty,
            emptyMessage: L10n.LookupHistory.emptySubtitle,
            sourceUnavailable: L10n.dictUnavailable,
            dateTitle: { $0.openMDictTitle }
        )
    }
}

/// The shells' names for a row: its word (the entry's key), its
/// dictionary's id and name, and whether that dictionary is on this device.
extension EntryRow {
    nonisolated var word: String { entry.key }
    nonisolated var dictId: String { entry.sourceID }
    nonisolated var dictName: String { sourceTitle }
    nonisolated var isDictAvailable: Bool { isSourceAvailable }
}
