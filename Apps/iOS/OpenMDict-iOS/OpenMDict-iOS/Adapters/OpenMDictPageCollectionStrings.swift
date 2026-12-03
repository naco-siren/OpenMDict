//
//  OpenMDictPageCollectionStrings.swift
//  OpenMDict-iOS
//
//  OpenMDict's wording and symbols for PadReaderUI's page grid and pager:
//  the empty detail area, the grid's context menu and the confirmation
//  before a bookmark is removed, from the existing L10n strings.
//

import PadReaderUI

extension PageCollectionStrings {
    static var openMDict: PageCollectionStrings {
        PageCollectionStrings(
            emptyMessage: L10n.Articles.selectWord,
            bookmark: L10n.Articles.bookmark,
            removeBookmark: L10n.Articles.removeBookmark,
            enhanceDarkMode: L10n.DictInfo.enhanceDarkMode,
            findInPage: L10n.Articles.findInPage,
            openInNewWindow: L10n.Articles.openInNewWindow,
            close: L10n.Articles.close,
            removeBookmarkTitle: L10n.Bookmarks.removeBookmark,
            removeBookmarkMessage: { L10n.Bookmarks.removeBookmarkMessage(word: $0, dictName: $1) },
            cancel: L10n.cancel,
            delete: L10n.delete
        )
    }
}

extension PageCollectionSymbols {
    /// A closed book over the empty detail area, and the preview's page
    /// icon, which iOS 16 does not have.
    static var openMDict: PageCollectionSymbols {
        let preview: String = if #available(iOS 17.0, *) { "book.pages" } else { "menucard" }
        return PageCollectionSymbols(empty: "book.closed", preview: preview)
    }
}
