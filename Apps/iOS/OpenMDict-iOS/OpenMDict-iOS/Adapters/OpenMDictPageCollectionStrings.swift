//
//  OpenMDictPageCollectionStrings.swift
//  OpenMDict-iOS
//
//  OpenMDict's wording and symbols for PadReaderUI's page grid, pager and
//  page container: the empty detail area, the grid's context menu, the
//  confirmation before a bookmark is removed and the detail area's
//  navigation bar, from the existing L10n strings.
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

extension PageContainerStrings {
    /// The detail area's navigation bar copy, from the existing L10n
    /// strings. The layout names keep the framework's English, as the
    /// layout picker shows them; the Jump Search title is the page views'
    /// own, so the edit menu shows one title before and after iOS 26.
    static var openMDict: PageContainerStrings {
        PageContainerStrings(
            menus: .openMDict,
            layoutGroup: L10n.Detail.layout,
            zoomGroup: L10n.Detail.zoom,
            currentZoomLevel: { L10n.Detail.currentLevel($0) },
            highlightPlaceholder: L10n.Detail.keywordsPlaceholder,
            jumpSearch: PageViewStrings.openMDict.jumpSearch)
    }
}
