//
//  StoreBackedProviders.swift
//  PadReaderUI
//
//  The saved-entry and history lists, and a query list's history, over the
//  framework's stores: saved entries from a BookmarkStore, when and how
//  often entries were opened from a LookupHistoryStore, and each source's
//  name and presence from a SourceMetadataStore.
//
//  Why: an app that keeps what its user saves and opens in these stores
//  gets these lists without writing a provider. It passes its own stores
//  in; the providers keep nothing between calls, so several lists can read
//  the same stores. A saved entry shows the title its bookmark was stored
//  with, when the schema keeps one that is not empty and differs from the
//  key. That title is whatever the app passed to
//  `BookmarkStore.toggle(_:title:)`, so an app whose keys are paths
//  supplies a readable title there. The history store keeps no titles, so
//  history rows show keys; an app whose keys are not meant to be read
//  supplies its own history provider. A source counts as available while
//  the source store has a record for it.
//

import Combine
@preconcurrency import CoreData
import Foundation
import PadReaderCore
import PadReaderData

/// A saved-entry list over a bookmark store, a history store and a source
/// store: the bookmarks are the saved entries, and the history store's
/// records are the openings.
@MainActor
public final class StoreBackedSavedEntryListProvider: SavedEntryListProvider {

    private let bookmarks: BookmarkStore
    private let history: LookupHistoryStore
    private let sources: SourceMetadataStore

    /// - Parameters:
    ///   - bookmarks: The saved entries, and where removals go.
    ///   - history: When and how often each entry was opened.
    ///   - sources: Each source's name, and whether it is available.
    public init(bookmarks: BookmarkStore, history: LookupHistoryStore, sources: SourceMetadataStore) {
        self.bookmarks = bookmarks
        self.history = history
        self.sources = sources
    }

    /// After each change to any of the three stores.
    public var changes: AnyPublisher<Void, Never> {
        Publishers.Merge3(
            history.$revision.dropFirst().map { _ in () },
            bookmarks.$revision.dropFirst().map { _ in () },
            sources.$revision.dropFirst().map { _ in () }
        )
        .eraseToAnyPublisher()
    }

    /// The bookmarks, newest first, one row per entry. Sync can leave
    /// several records for one entry; the row is read from the newest of
    /// them, the first `all()` returns. A row's title is that record's
    /// stored title when it is not empty and differs from the key; its
    /// source's name and availability come from the source store; its
    /// record id marks it as read from this store.
    public func savedEntries() -> [EntryRow] {
        var listed = Set<EntryReference>()
        return bookmarks.all().compactMap { bookmark in
            guard listed.insert(bookmark.entry).inserted else { return nil }
            let source = sources.metadata(for: bookmark.entry.sourceID)
            return EntryRow(
                entry: bookmark.entry,
                title: bookmark.title.isEmpty || bookmark.title == bookmark.entry.key ? nil : bookmark.title,
                date: bookmark.createdAt,
                sourceTitle: source?.displayName ?? "",
                isSourceAvailable: source != nil,
                recordID: bookmark.objectID
            )
        }
    }

    /// Openings in every scope added together, with the latest of them: a
    /// history summary's `count` is the usage's opening count, and its
    /// `lastLookedUpAt` is the usage's last opening.
    public func usage(of entries: [EntryReference]) -> [EntryReference: EntryUsage] {
        history.summaries(for: entries).mapValues {
            EntryUsage(lastOpenedAt: $0.lastLookedUpAt, openCount: $0.count)
        }
    }

    /// Deletes every bookmark record of the row's entry, the one the row
    /// was read from and any other copy, in one change: a copy left behind
    /// would bring the row back. A row without a managed-object record id
    /// (none, or an id of another kind) is left alone.
    public func remove(_ row: EntryRow) {
        guard row.recordID is NSManagedObjectID else { return }
        let records = bookmarks.all().filter { $0.entry == row.entry }.map(\.objectID)
        bookmarks.delete(objectIDs: records)
    }

    /// Deletes every bookmark in the background; `changes` emits once they
    /// are gone.
    public func removeAll() {
        bookmarks.clearAll()
    }
}

/// A history list, and a query list's history, over a history store and a
/// source store.
@MainActor
public final class StoreBackedHistoryListProvider: HistoryListProvider, QueryHistoryProvider {

    private let history: LookupHistoryStore
    private let sources: SourceMetadataStore

    /// - Parameters:
    ///   - history: The rows, and where removals go.
    ///   - sources: Each source's name, and whether it is available.
    public init(history: LookupHistoryStore, sources: SourceMetadataStore) {
        self.history = history
        self.sources = sources
    }

    /// After each change to either store.
    public var changes: AnyPublisher<Void, Never> {
        Publishers.Merge(
            history.$revision.dropFirst().map { _ in () },
            sources.$revision.dropFirst().map { _ in () }
        )
        .eraseToAnyPublisher()
    }

    /// Each entry's most recent record, whatever its scope, newest first,
    /// with no title. A record not written yet has no record id.
    public func historyEntries() -> [EntryRow] {
        rows(of: history.latestRecordPerEntry())
    }

    /// The records of `scope`, newest first, with no title; every record
    /// when it is nil.
    public func entries(openedIn scope: LookupScope?) -> [EntryRow] {
        rows(of: history.records(in: scope))
    }

    private func rows(of records: [LookupHistoryRecord]) -> [EntryRow] {
        records.map { record in
            let source = sources.metadata(for: record.entry.sourceID)
            return EntryRow(
                entry: record.entry,
                date: record.lastLookedUpAt,
                sourceTitle: source?.displayName ?? "",
                isSourceAvailable: source != nil,
                recordID: record.objectID
            )
        }
    }

    /// Deletes the record the row was read from, and its sync duplicates.
    /// A row read before its record was stored (nil `recordID`) is left
    /// alone.
    public func remove(_ row: EntryRow) {
        guard let objectID = row.recordID as? NSManagedObjectID else { return }
        history.delete(objectID: objectID)
    }

    /// Clears the history at once and deletes its records in the
    /// background.
    public func removeAll() {
        history.clearAll()
    }
}
