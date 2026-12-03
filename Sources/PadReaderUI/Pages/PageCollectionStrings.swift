//
//  PageCollectionStrings.swift
//  PadReaderUI
//
//  The copy and symbols of the page grid and the pager: their empty
//  state, the grid's context menu, and the confirmation before a bookmark
//  is removed.
//
//  The framework ships no string catalog, so the defaults are plain
//  English; an app that localizes passes its own strings.
//

import Foundation

/// The text the page grid and the pager show.
public struct PageCollectionStrings: Sendable {
    /// The line under the empty state's symbol, shown while no page is open.
    public var emptyMessage: String
    /// The context-menu action that bookmarks a page.
    public var bookmark: String
    /// The context-menu action that removes a page's bookmark.
    public var removeBookmark: String
    /// The context-menu toggle for the source's dark-appearance recolouring.
    public var enhanceDarkMode: String
    /// The context-menu action that finds text in the page.
    public var findInPage: String
    /// The context-menu action that opens the page in a new window.
    public var openInNewWindow: String
    /// The context-menu action that closes the page.
    public var close: String
    /// The title of the alert that confirms removing a bookmark.
    public var removeBookmarkTitle: String
    /// The alert's message. Receives the page's title, or its key when it
    /// has none, and its source's title.
    public var removeBookmarkMessage: @Sendable (_ title: String, _ sourceTitle: String) -> String
    /// The alert's button that keeps the bookmark.
    public var cancel: String
    /// The alert's button that removes the bookmark.
    public var delete: String

    public init(
        emptyMessage: String = "Select an entry to view",
        bookmark: String = "Bookmark",
        removeBookmark: String = "Remove Bookmark",
        enhanceDarkMode: String = "Enhance Dark Mode",
        findInPage: String = "Find in Page",
        openInNewWindow: String = "Open in New Window",
        close: String = "Close",
        removeBookmarkTitle: String = "Remove Bookmark",
        removeBookmarkMessage: @escaping @Sendable (_ title: String, _ sourceTitle: String) -> String = { title, sourceTitle in
            "\u{201C}\(title)\u{201D}\nfrom \(sourceTitle)\nwill be removed from your bookmarks."
        },
        cancel: String = "Cancel",
        delete: String = "Delete"
    ) {
        self.emptyMessage = emptyMessage
        self.bookmark = bookmark
        self.removeBookmark = removeBookmark
        self.enhanceDarkMode = enhanceDarkMode
        self.findInPage = findInPage
        self.openInNewWindow = openInNewWindow
        self.close = close
        self.removeBookmarkTitle = removeBookmarkTitle
        self.removeBookmarkMessage = removeBookmarkMessage
        self.cancel = cancel
        self.delete = delete
    }

    /// The English defaults.
    public static let english = PageCollectionStrings()
}

/// The SF Symbols the page grid and the pager show.
public struct PageCollectionSymbols: Sendable {
    /// Above the empty state's message.
    public var empty: String
    /// Beside the title in a page's context-menu preview.
    public var preview: String

    public init(empty: String = "doc.text", preview: String = "doc") {
        self.empty = empty
        self.preview = preview
    }

    /// The symbols used when an app passes none.
    public static let standard = PageCollectionSymbols()
}
