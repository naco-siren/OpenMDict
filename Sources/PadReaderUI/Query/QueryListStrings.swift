//
//  QueryListStrings.swift
//  PadReaderUI
//
//  The copy of the query list, and what it needs to know of the app to
//  show it: what is searched, the scopes it offers, and how it treats the
//  clipboard.
//
//  The framework ships no string catalog, so the defaults are plain
//  English; an app that localizes passes its own strings. The headings of
//  found rows are not here: they come with a session's sections.
//

import Foundation
import PadReaderCore

/// The text the query list shows.
public struct QueryListStrings: Sendable {
    /// Shown in the empty query field.
    public var searchPlaceholder: String
    /// The back button of a screen pushed over the list, until the list
    /// has a context whose title takes its place.
    public var backButton: String
    /// The heading of the clipboard row.
    public var clipboardHeader: String
    /// Shown under a clipboard row that holds the text itself.
    public var pasteToSearch: String
    /// The clipboard row that reads the clipboard when tapped.
    public var pasteFromClipboard: String
    /// Shown while the search runs and has found nothing yet.
    public var searching: String
    /// Shown when the search has found nothing. Receives the query.
    public var noResults: @Sendable (_ query: String) -> String
    /// Shown while nothing is chosen to search.
    public var noContext: String
    /// Shown when nothing was opened from this context yet. Receives the
    /// context's title, empty while nothing is chosen.
    public var noHistory: @Sendable (_ contextTitle: String) -> String
    /// The message under `noHistory`.
    public var noHistoryMessage: String
    /// The button under `noHistoryMessage` that leads to the whole history.
    public var viewAllHistory: String
    /// The heading of each date group of the history.
    public var dateTitle: @Sendable (DateBucket) -> String

    public init(
        searchPlaceholder: String = "Search",
        backButton: String = "Search",
        clipboardHeader: String = "Clipboard",
        pasteToSearch: String = "Paste to search",
        pasteFromClipboard: String = "Paste from clipboard",
        searching: String = "Searching\u{2026}",
        noResults: @escaping @Sendable (_ query: String) -> String = { "No results for \u{201C}\($0)\u{201D}" },
        noContext: String = "Choose what to search",
        noHistory: @escaping @Sendable (_ contextTitle: String) -> String = { "No history in \u{201C}\($0)\u{201D}" },
        noHistoryMessage: String = "Pages you open from here appear as recent history.",
        viewAllHistory: String = "View All History",
        dateTitle: @escaping @Sendable (DateBucket) -> String = { EntryListDates.englishTitle($0) }
    ) {
        self.searchPlaceholder = searchPlaceholder
        self.backButton = backButton
        self.clipboardHeader = clipboardHeader
        self.pasteToSearch = pasteToSearch
        self.pasteFromClipboard = pasteFromClipboard
        self.searching = searching
        self.noResults = noResults
        self.noContext = noContext
        self.noHistory = noHistory
        self.noHistoryMessage = noHistoryMessage
        self.viewAllHistory = viewAllHistory
        self.dateTitle = dateTitle
    }

    /// The English defaults.
    public static let english = QueryListStrings()
}

/// What a query list searches now, in values.
public struct QueryListContext: Hashable, Sendable {
    /// The source or collection: the list shows the history of this scope,
    /// and names the source of each found row only in a collection.
    public let scope: LookupScope
    /// Its display name.
    public let title: String
    /// The SF Symbol in front of the name in the title view.
    public let symbol: String

    public init(scope: LookupScope, title: String, symbol: String) {
        self.scope = scope
        self.title = title
        self.symbol = symbol
    }
}

/// One way to search that the bar under the query field offers.
public struct QueryScopeDescriptor: Hashable, Sendable {
    public let id: String
    /// The button's title.
    public let title: String

    public init(id: String, title: String) {
        self.id = id
        self.title = title
    }
}

/// How the row that offers the clipboard, while the field is active and
/// empty, treats the text in it.
///
/// The lengths matter before iOS 16 only, where the list reads the
/// clipboard when the field becomes active and offers the text itself.
/// Later systems ask the user at each read, so there the row is always
/// shown and reads the clipboard when it is tapped, whatever its length.
public struct QueryClipboardPolicy: Hashable, Sendable {
    /// Before iOS 16: the longest text the row offers.
    public let maxCharacters: Int
    /// Before iOS 16: the most words, separated by spaces, such a text has.
    public let maxWords: Int
    /// A text to offer in place of the clipboard's, for a demonstration.
    public let fixedText: String?

    public init(maxCharacters: Int = 50, maxWords: Int = 10, fixedText: String? = nil) {
        self.maxCharacters = maxCharacters
        self.maxWords = maxWords
        self.fixedText = fixedText
    }
}
