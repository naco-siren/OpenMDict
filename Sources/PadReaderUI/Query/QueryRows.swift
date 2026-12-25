//
//  QueryRows.swift
//  PadReaderUI
//
//  What a query session finds, as its list shows it: sections of rows, and
//  what a tap on a row does.
//
//  Why: the kinds of rows a search finds are the app's, so a section
//  brings its heading, and a row its symbol and its action. A row has no
//  identity: the list reaches rows by their place, so several rows may
//  stand for one entry.
//

import Foundation
import PadReaderCore

/// What a tap on a found row does.
public enum QueryRowAction: Hashable, Sendable {
    /// Hands the app the entry to open, and the place in its page the row
    /// leads to when it has one.
    case open(EntryReference, fragment: String?)
    /// Puts the text in the query field, which searches for it: in the
    /// scope `scopeID`, which is selected for it, or in the current one when
    /// there is none or the list does not offer it.
    case search(String, scopeID: String? = nil)

    // Matching a payload enum inline in main-actor code crashes the
    // Swift 6.3.2 optimizer in Release builds, so a list and an app's own
    // code ask these two.

    /// What `open` opens; nil for the other actions.
    public var opened: (entry: EntryReference, fragment: String?)? {
        if case .open(let entry, let fragment) = self { return (entry, fragment) }
        return nil
    }

    /// What `search` searches for, and where; nil for the other actions.
    public var searched: (text: String, scopeID: String?)? {
        if case .search(let text, let scopeID) = self { return (text, scopeID) }
        return nil
    }
}

/// One found row.
public struct QueryRow: Hashable, Sendable {
    /// The row's text.
    public let title: String
    /// The name of the source the row was found in; nil when it stands for
    /// no source in particular. The list shows it while a collection is
    /// searched.
    public let sourceTitle: String?
    /// The SF Symbol in front of the title.
    public let symbol: String
    /// What a tap does.
    public let action: QueryRowAction

    public init(title: String, sourceTitle: String? = nil, symbol: String, action: QueryRowAction) {
        self.title = title
        self.sourceTitle = sourceTitle
        self.symbol = symbol
        self.action = action
    }
}

/// Rows found in one way, under a heading.
public struct QuerySection: Hashable, Sendable {
    /// Tells the sections of one session apart.
    public let id: String
    /// The heading.
    public let title: String
    /// The rows, best first. A list leaves out a section without rows.
    public var rows: [QueryRow]

    public init(id: String, title: String, rows: [QueryRow]) {
        self.id = id
        self.title = title
        self.rows = rows
    }
}

/// An entry a query list opens, from a found row or from its history, or
/// one that a link into the app names.
public struct QueryOpening: Hashable, Sendable {
    public let entry: EntryReference
    /// What the row, or the link, called the entry.
    public let title: String
    /// The name of the entry's source; empty when there was none.
    public let sourceTitle: String
    /// The place in the entry's page the row leads to; nil for the top, as
    /// for every history row. The split shell does not use it yet.
    public let fragment: String?

    public init(entry: EntryReference, title: String, sourceTitle: String, fragment: String? = nil) {
        self.entry = entry
        self.title = title
        self.sourceTitle = sourceTitle
        self.fragment = fragment
    }
}
