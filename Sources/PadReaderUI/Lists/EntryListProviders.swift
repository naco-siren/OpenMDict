//
//  EntryListProviders.swift
//  PadReaderUI
//
//  Where the saved-entry list, the history list and the query list get
//  their rows: the entries, the title to show for each, when each was
//  saved or last opened, its source's name and whether that source is
//  available.
//
//  Why: the lists look the same for any content. Keys are opaque, so a
//  row carries its title, and a list shows the key only when it has none.
//  An app uses the store-backed providers or supplies its own; tests use
//  fakes. A list holds its provider strongly and never compares providers,
//  so a provider may be any type.
//

import Combine
import Foundation
import PadReaderCore

/// The rows of a saved-entry list, and the changes to them.
///
/// Saved entries are the bookmarks a page's bookmark control makes
/// (`PageAnnotations.toggleBookmark(_:)`). An entry's openings are what the
/// app records each time one of its pages is opened, such as the records a
/// LookupHistoryStore keeps. Whether a row's source is available is the
/// provider's own test; it need not match `PageContentProvider.listedSource(_:)`.
@MainActor
public protocol SavedEntryListProvider {
    /// Emits after each change that can add, remove or alter a row: to the
    /// saved entries, to when and how often an entry was opened, or to a
    /// source's name or availability. Never on subscription. It may emit
    /// before the change can be read: the list receives it a main-queue
    /// turn later and reads every row again.
    var changes: AnyPublisher<Void, Never> { get }

    /// Every saved entry, most recently saved first, one row per entry:
    /// rows compare by entry, and the list's data source refuses two equal
    /// rows. A provider whose store can hold several records for one entry
    /// lists one of them. A row's date is when it was saved; nil when that
    /// is not known.
    func savedEntries() -> [EntryRow]

    /// When and how often each of `entries` was opened. Entries never
    /// opened are absent.
    func usage(of entries: [EntryReference]) -> [EntryReference: EntryUsage]

    /// Removes the saved entry `row` stands for, with every record of it
    /// the provider keeps, so the row does not come back. The list reads
    /// its rows again right after.
    func remove(_ row: EntryRow)

    /// Removes every saved entry. The removal may complete later: the list
    /// reads its rows again at once, and again when `changes` emits.
    func removeAll()
}

/// The rows of a history list, and the changes to them.
///
/// The history is what the app records each time one of an entry's pages
/// is opened, such as the records a LookupHistoryStore keeps. Whether a
/// row's source is available is the provider's own test; it need not
/// match `PageContentProvider.listedSource(_:)`.
@MainActor
public protocol HistoryListProvider {
    /// Emits after each change that can add, remove or alter a row: to the
    /// history, or to a source's name or availability. Never on
    /// subscription. It may emit before the change can be read: the list
    /// receives it a main-queue turn later and reads every row again.
    var changes: AnyPublisher<Void, Never> { get }

    /// One row per entry, for its most recent opening, most recent first.
    /// A row's date is when it was opened; a row without one is not listed.
    func historyEntries() -> [EntryRow]

    /// Removes the record `row` stands for. A row read before its record
    /// was stored (nil `recordID`) is left alone. The list reads its rows
    /// again right after.
    func remove(_ row: EntryRow)

    /// Removes the whole history. The list reads its rows again at once,
    /// and again when `changes` emits.
    func removeAll()
}

/// What was opened from one source or collection, for a query list to show
/// while nothing is typed, and the changes to it.
@MainActor
public protocol QueryHistoryProvider {
    /// As `HistoryListProvider.changes`.
    var changes: AnyPublisher<Void, Never> { get }

    /// What was opened from `scope`, most recent first. With nil, what was
    /// opened from any scope: an entry opened from several has a row for
    /// each. A row's date is when it was opened; a row without one is not
    /// listed, nor is one whose source is not available.
    func entries(openedIn scope: LookupScope?) -> [EntryRow]

    /// Removes the record `row` stands for. A row read before its record
    /// was stored (nil `recordID`) is left alone. The list reads its rows
    /// again when `changes` emits.
    func remove(_ row: EntryRow)
}
