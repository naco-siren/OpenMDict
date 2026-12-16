import Combine
@preconcurrency import CoreData
import Foundation
import PadReaderCore
@testable import PadReaderData
@testable import PadReaderUI
import Testing
#if os(iOS)
import UIKit
#endif

/// Pins what the store-backed providers read from the framework's stores:
/// rows, titles, sources, openings, removals and when they report changes;
/// on iOS, also the saved-entry list shown over them.
@MainActor
@Suite(.serialized)
struct StoreBackedProvidersTests {

    typealias Domain = FakeReferenceDomain

    /// The three stores over one fresh stack.
    @MainActor
    struct Stores {
        let persistence: ListTestPersistence
        let bookmarks: BookmarkStore
        let history: LookupHistoryStore
        let sources: SourceMetadataStore

        var saved: StoreBackedSavedEntryListProvider {
            StoreBackedSavedEntryListProvider(bookmarks: bookmarks, history: history, sources: sources)
        }

        var historyList: StoreBackedHistoryListProvider {
            StoreBackedHistoryListProvider(history: history, sources: sources)
        }

        /// Writes every recorded opening and waits until the writes, and the
        /// record ids they bring back, have landed.
        func settle() async {
            history.flush()
            await history.waitForPendingWrites()
        }
    }

    func makeStores() throws -> Stores {
        let persistence = try ListTestPersistence()
        return Stores(
            persistence: persistence,
            bookmarks: BookmarkStore(persistence: persistence),
            history: LookupHistoryStore(persistence: persistence),
            sources: SourceMetadataStore(persistence: persistence)
        )
    }

    nonisolated static func at(_ seconds: TimeInterval) -> Date {
        Date(timeIntervalSince1970: 1_700_000_000 + seconds)
    }

    nonisolated static func entry(_ paper: FakeReferenceDomain.Paper, in box: FakeReferenceDomain.Box) -> EntryReference {
        EntryReference(sourceID: box.id, key: paper.key)
    }

    static let letterA = entry(Domain.letters.papers[0], in: Domain.letters)
    static let letterB = entry(Domain.letters.papers[2], in: Domain.letters)
    static let ledgerA = entry(Domain.ledgers.papers[0], in: Domain.ledgers)
    static let ledgerB = entry(Domain.ledgers.papers[1], in: Domain.ledgers)

    /// Stores a source record for `box`, so its rows are available.
    @discardableResult
    func insertSource(_ box: FakeReferenceDomain.Box, into stores: Stores) throws -> NSManagedObjectID {
        try stores.persistence.insert(stores.sources.schema.entityName, [
            stores.sources.schema.idAttribute: box.id,
            stores.sources.schema.displayNameAttribute: box.title,
            stores.sources.schema.originalFileNameAttribute: "\(box.id).box",
            stores.sources.schema.importedAtAttribute: Self.at(0),
            stores.sources.schema.updatedAtAttribute: Self.at(0),
        ])
    }

    /// Stores a bookmark record directly, as sync would.
    @discardableResult
    func insertBookmark(
        _ entry: EntryReference, createdAt: Date?, title: String? = nil, into stores: Stores
    ) throws -> NSManagedObjectID {
        let schema = stores.bookmarks.schema
        var values: [String: Any?] = [
            schema.sourceIDAttribute: entry.sourceID,
            schema.keyAttribute: entry.key,
            schema.createdAtAttribute: createdAt,
        ]
        if let titleAttribute = schema.titleAttribute {
            values[titleAttribute] = title
        }
        return try stores.persistence.insert(schema.entityName, values)
    }

    // MARK: - Saved entries

    @Test("Saved rows come newest first with their source's name and presence")
    func savedRows() throws {
        let stores = try makeStores()
        try insertSource(Domain.letters, into: stores)
        let olderLetter = try insertBookmark(Self.letterA, createdAt: Self.at(100), into: stores)
        let ledger = try insertBookmark(Self.ledgerA, createdAt: Self.at(300), into: stores)
        let newerLetter = try insertBookmark(Self.letterB, createdAt: Self.at(200), into: stores)
        let undated = try insertBookmark(Self.ledgerB, createdAt: nil, into: stores)

        let rows = stores.saved.savedEntries()
        #expect(rows.count == 4)
        #expect(rows.filter { $0.date != nil }.map(\.entry) == [Self.ledgerA, Self.letterB, Self.letterA])
        #expect(rows.compactMap(\.date) == [Self.at(300), Self.at(200), Self.at(100)])

        let byEntry = Dictionary(uniqueKeysWithValues: rows.map { ($0.entry, $0) })
        #expect(byEntry[Self.letterA]?.sourceTitle == Domain.letters.title)
        #expect(byEntry[Self.letterA]?.isSourceAvailable == true)
        #expect(byEntry[Self.ledgerA]?.sourceTitle == "")
        #expect(byEntry[Self.ledgerA]?.isSourceAvailable == false)
        #expect(byEntry[Self.ledgerB]?.date == nil)

        #expect(byEntry[Self.letterA]?.recordID as? NSManagedObjectID == olderLetter)
        #expect(byEntry[Self.ledgerA]?.recordID as? NSManagedObjectID == ledger)
        #expect(byEntry[Self.letterB]?.recordID as? NSManagedObjectID == newerLetter)
        #expect(byEntry[Self.ledgerB]?.recordID as? NSManagedObjectID == undated)
    }

    @Test("A saved row has a title only when a non-empty one was stored and it differs from the key")
    func savedTitles() throws {
        let stores = try makeStores()
        try insertBookmark(Self.ledgerB, createdAt: Self.at(300), title: "Stock Taken at Midsummer", into: stores)
        try insertBookmark(Self.ledgerA, createdAt: Self.at(200), title: nil, into: stores)
        try insertBookmark(Self.letterB, createdAt: Self.at(100), title: Self.letterB.key, into: stores)
        try insertBookmark(Self.letterA, createdAt: Self.at(50), title: "", into: stores)
        #expect(Self.ledgerB.key == "ledger-b/folio-117.txt")

        let rows = stores.saved.savedEntries()
        #expect(rows.map(\.entry) == [Self.ledgerB, Self.ledgerA, Self.letterB, Self.letterA])
        #expect(rows.map(\.title) == ["Stock Taken at Midsummer", nil, nil, nil])

        let untitled = BookmarkStore(schema: BookmarkSchema(titleAttribute: nil), persistence: stores.persistence)
        let provider = StoreBackedSavedEntryListProvider(
            bookmarks: untitled, history: stores.history, sources: stores.sources
        )
        let untitledRows = provider.savedEntries()
        #expect(untitledRows.map(\.entry) == [Self.ledgerB, Self.ledgerA, Self.letterB, Self.letterA])
        #expect(untitledRows.allSatisfy { $0.title == nil })
    }

    @Test("Usage adds openings in every scope together and keeps the latest")
    func usage() async throws {
        let stores = try makeStores()
        stores.history.record(Self.letterA, scope: .source(Domain.letters.id), at: Self.at(100))
        stores.history.record(Self.letterA, scope: .source(Domain.letters.id), at: Self.at(100))
        stores.history.record(Self.letterA, scope: .collection(Domain.everything.id), at: Self.at(200))

        let provider = stores.saved
        let usage = provider.usage(of: [Self.letterA, Self.ledgerA])
        #expect(usage[Self.letterA] == EntryUsage(lastOpenedAt: Self.at(200), openCount: 3))
        #expect(usage[Self.ledgerA] == nil)
        #expect(usage.count == 1)
        #expect(provider.usage(of: []).isEmpty)

        await stores.settle()
    }

    @Test("Several records for one entry give one row, read from the newest")
    func savedRowPerEntry() throws {
        let stores = try makeStores()
        try insertSource(Domain.letters, into: stores)
        try insertBookmark(Self.letterA, createdAt: Self.at(100), title: "Older copy", into: stores)
        let newest = try insertBookmark(Self.letterA, createdAt: Self.at(300), title: "Newest copy", into: stores)
        let letter = try insertBookmark(Self.letterB, createdAt: Self.at(200), into: stores)
        try insertBookmark(Self.letterA, createdAt: Self.at(150), into: stores)
        let undated = try insertBookmark(Self.ledgerB, createdAt: nil, into: stores)
        try insertBookmark(Self.ledgerB, createdAt: nil, into: stores)
        #expect(stores.bookmarks.all().count == 6)

        let rows = stores.saved.savedEntries()
        #expect(rows.map(\.entry) == [Self.letterA, Self.letterB, Self.ledgerB])
        #expect(rows.map(\.date) == [Self.at(300), Self.at(200), nil])
        #expect(rows.map(\.title) == ["Newest copy", nil, nil])
        #expect(rows[0].recordID as? NSManagedObjectID == newest)
        #expect(rows[1].recordID as? NSManagedObjectID == letter)
        #expect(rows[0].sourceTitle == Domain.letters.title)
        #expect(rows[0].isSourceAvailable)
        // The undated copies are told apart only by the store's order.
        let undatedIDs = stores.bookmarks.all().filter { $0.entry == Self.ledgerB }.map(\.objectID)
        #expect(rows[2].recordID as? NSManagedObjectID == undatedIDs.first)
        #expect(undatedIDs.contains(undated))
    }

    @Test("Removing a saved row deletes every record of its entry in one change")
    func savedRemove() throws {
        let stores = try makeStores()
        try insertBookmark(Self.letterA, createdAt: Self.at(200), into: stores)
        try insertBookmark(Self.letterA, createdAt: Self.at(100), into: stores)
        let ledger = try insertBookmark(Self.ledgerA, createdAt: Self.at(50), into: stores)
        let provider = stores.saved
        var changes = 0
        let subscription = provider.changes.sink { changes += 1 }
        defer { subscription.cancel() }

        let rows = provider.savedEntries()
        #expect(rows.map(\.entry) == [Self.letterA, Self.ledgerA])
        let revision = stores.bookmarks.revision
        provider.remove(rows[0])

        #expect(stores.bookmarks.all().filter { $0.entry == Self.letterA }.isEmpty)
        #expect(stores.bookmarks.revision == revision + 1)
        #expect(changes == 1)
        #expect(provider.savedEntries().map { $0.recordID as? NSManagedObjectID } == [ledger])

        // Removing it again, or a row this store did not make, changes nothing.
        provider.remove(rows[0])
        provider.remove(EntryRow(
            entry: Self.ledgerA, date: nil, sourceTitle: "", isSourceAvailable: false, recordID: "x"
        ))
        provider.remove(EntryRow(entry: Self.ledgerA, date: nil, sourceTitle: "", isSourceAvailable: false))
        #expect(stores.bookmarks.revision == revision + 1)
        #expect(changes == 1)
        #expect(provider.savedEntries().map { $0.recordID as? NSManagedObjectID } == [ledger])
    }

    @Test("Removing every saved entry empties the list once the background delete lands")
    func savedRemoveAll() async throws {
        let stores = try makeStores()
        try insertBookmark(Self.letterA, createdAt: Self.at(200), into: stores)
        try insertBookmark(Self.ledgerA, createdAt: Self.at(100), into: stores)
        let provider = stores.saved
        #expect(provider.savedEntries().count == 2)

        let revision = stores.bookmarks.revision
        provider.removeAll()
        try await ListTestPersistence.waitUntil("the saved entries are gone") {
            stores.bookmarks.revision != revision && provider.savedEntries().isEmpty
        }
        #expect(provider.savedEntries().isEmpty)
    }

#if os(iOS)
    @Test("The saved-entry list over these stores shows one row for two records of one entry, and removing it removes both")
    func hostedSavedRowPerEntry() throws {
        let stores = try makeStores()
        try insertBookmark(Self.letterA, createdAt: Self.at(300), title: "Newest copy", into: stores)
        try insertBookmark(Self.letterB, createdAt: Self.at(200), into: stores)
        try insertBookmark(Self.letterA, createdAt: Self.at(100), title: "Older copy", into: stores)

        // Every record falls under one date heading, so repeated rows would
        // reach the data source in one section.
        let list = SavedEntryListViewController(provider: stores.saved, strings: Domain.savedEntryStrings)
        list.now = { Self.at(400) }
        list.calendar = {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "UTC")!
            return calendar
        }
        let window = PageInspection.hostController(list)
        defer {
            list.presentedViewController?.dismiss(animated: false)
            window.isHidden = true
            window.rootViewController = nil
        }
        list.collectionView.layoutIfNeeded()

        let shown = list.dataSource.snapshot().itemIdentifiers
        #expect(list.dataSource.snapshot().numberOfSections == 1)
        #expect(shown.map(\.entry) == [Self.letterA, Self.letterB])
        #expect(shown.map(\.date) == [Self.at(300), Self.at(200)])
        let texts = list.collectionView.indexPathsForVisibleItems.sorted().compactMap { indexPath in
            let cell = list.collectionView.cellForItem(at: indexPath) as? UICollectionViewListCell
            return (cell?.contentConfiguration as? UIListContentConfiguration)?.text
        }
        #expect(texts == ["Newest copy", Self.letterB.key])

        // Delete in the confirmation, as a tap on it would. UIAlertAction
        // offers no public way to run its handler; it keeps it under the
        // key `handler`.
        let row = try #require(shown.first)
        let alert = list.removalAlert(for: row) { _ in }
        let delete = alert.actions[1]
        typealias Handler = @convention(block) (UIAlertAction) -> Void
        let handler = try #require(delete.value(forKey: "handler") as AnyObject?)
        unsafeBitCast(handler, to: Handler.self)(delete)

        #expect(stores.bookmarks.all().map(\.entry) == [Self.letterB])
        #expect(list.dataSource.snapshot().itemIdentifiers.map(\.entry) == [Self.letterB])
    }
#endif

    // MARK: - History

    /// Two scopes for the first letter, then one ledger opened later.
    func recordHistory(in stores: Stores) throws {
        try insertSource(Domain.letters, into: stores)
        stores.history.record(Self.letterA, scope: .source(Domain.letters.id), at: Self.at(100))
        stores.history.record(Self.letterA, scope: .collection(Domain.everything.id), at: Self.at(200))
        stores.history.record(Self.ledgerA, scope: .source(Domain.ledgers.id), at: Self.at(300))
    }

    /// Writes the history and polls until the rows carry record ids. The
    /// ids arrive without a revision change, so `changes` cannot say when.
    func storeHistory(_ stores: Stores, provider: StoreBackedHistoryListProvider) async throws {
        await stores.settle()
        try await ListTestPersistence.waitUntil("the rows carry record ids") {
            provider.historyEntries().first?.recordID != nil
        }
    }

    @Test("History rows are one per entry, latest opening first, with no title")
    func historyRows() async throws {
        let stores = try makeStores()
        try recordHistory(in: stores)
        // Opened first before the other letter and again after it, so the
        // row is dated and placed by the later opening.
        stores.history.record(Self.letterB, scope: .source(Domain.letters.id), at: Self.at(100))
        stores.history.record(Self.letterB, scope: .source(Domain.letters.id), at: Self.at(250))
        let provider = stores.historyList

        let rows = provider.historyEntries()
        #expect(rows.map(\.entry) == [Self.ledgerA, Self.letterB, Self.letterA])
        #expect(rows.map(\.date) == [Self.at(300), Self.at(250), Self.at(200)])
        #expect(rows.allSatisfy { $0.title == nil })
        #expect(rows.map(\.sourceTitle) == ["", Domain.letters.title, Domain.letters.title])
        #expect(rows.map(\.isSourceAvailable) == [false, true, true])
        #expect(rows.allSatisfy { $0.recordID == nil })

        try await storeHistory(stores, provider: provider)
        let stored = provider.historyEntries()
        #expect(stored.map(\.entry) == [Self.ledgerA, Self.letterB, Self.letterA])
        #expect(stored.map(\.date) == [Self.at(300), Self.at(250), Self.at(200)])
        #expect(stored.allSatisfy { $0.recordID as? NSManagedObjectID != nil })
    }

    @Test("Removing a history row deletes its record; an unstored row is left alone")
    func historyRemove() async throws {
        let stores = try makeStores()
        try recordHistory(in: stores)
        let provider = stores.historyList

        let unstored = try #require(provider.historyEntries().last)
        #expect(unstored.recordID == nil)
        provider.remove(unstored)
        #expect(provider.historyEntries().map(\.entry) == [Self.ledgerA, Self.letterA])
        #expect(provider.historyEntries().map(\.date) == [Self.at(300), Self.at(200)])

        try await storeHistory(stores, provider: provider)
        let stored = try #require(provider.historyEntries().last)
        #expect(stored.entry == Self.letterA)
        #expect(stored.recordID as? NSManagedObjectID != nil)
        provider.remove(stored)

        // The entry's record in its other scope brings it back, older.
        let rows = provider.historyEntries()
        #expect(rows.map(\.entry) == [Self.ledgerA, Self.letterA])
        #expect(rows.map(\.date) == [Self.at(300), Self.at(100)])

        await stores.settle()
    }

    @Test("A query list reads every record of one scope, newest first, and all of them without a scope")
    func scopedHistoryRows() async throws {
        let stores = try makeStores()
        try insertSource(Domain.letters, into: stores)
        let shelf = LookupScope.collection(Domain.everything.id), box = LookupScope.source(Domain.letters.id)
        stores.history.record(Self.letterA, scope: shelf, at: Self.at(100))
        stores.history.record(Self.ledgerA, scope: shelf, at: Self.at(200))
        stores.history.record(Self.letterA, scope: box, at: Self.at(300))
        await stores.settle()
        let provider: any QueryHistoryProvider = stores.historyList

        let rows = provider.entries(openedIn: shelf)
        #expect(rows.map(\.entry) == [Self.ledgerA, Self.letterA])
        #expect(rows.map(\.date) == [Self.at(200), Self.at(100)])
        #expect(rows.map(\.title) == [nil, nil])
        #expect(rows.map(\.isSourceAvailable) == [false, true])
        #expect(rows.last?.sourceTitle == Domain.letters.title)
        #expect(provider.entries(openedIn: box).map(\.date) == [Self.at(300)])
        #expect(provider.entries(openedIn: nil).map(\.date) == [Self.at(300), Self.at(200), Self.at(100)])

        provider.remove(try #require(rows.last))
        await stores.settle()
        #expect(provider.entries(openedIn: shelf).map(\.entry) == [Self.ledgerA])
        #expect(provider.entries(openedIn: box).map(\.entry) == [Self.letterA])
    }

    @Test("Removing the whole history empties the list at once")
    func historyRemoveAll() async throws {
        let stores = try makeStores()
        try recordHistory(in: stores)
        let provider = stores.historyList
        try await storeHistory(stores, provider: provider)
        #expect(provider.historyEntries().count == 2)

        provider.removeAll()
        #expect(provider.historyEntries().isEmpty)

        await stores.settle()
        #expect(provider.historyEntries().isEmpty)
    }

    // MARK: - Changes

    @Test("Each provider reports the changes to the stores it reads, never on subscription")
    func changes() async throws {
        let stores = try makeStores()
        var savedCount = 0
        var historyCount = 0
        var subscriptions = Set<AnyCancellable>()
        stores.saved.changes.sink { savedCount += 1 }.store(in: &subscriptions)
        stores.historyList.changes.sink { historyCount += 1 }.store(in: &subscriptions)
        #expect(savedCount == 0)
        #expect(historyCount == 0)

        stores.history.record(Self.letterA, scope: .source(Domain.letters.id), at: Self.at(100))
        #expect(savedCount == 1)
        #expect(historyCount == 1)

        stores.bookmarks.toggle(Self.letterA)
        #expect(savedCount == 2)
        #expect(historyCount == 1)

        stores.sources.markDownloading(Domain.letters.id)
        #expect(savedCount == 3)
        #expect(historyCount == 2)

        subscriptions.removeAll()
        await stores.settle()
    }
}
