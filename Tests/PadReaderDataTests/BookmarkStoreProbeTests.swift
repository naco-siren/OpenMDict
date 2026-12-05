import Testing
import Foundation
@preconcurrency import CoreData
import PadReaderCore
@testable import PadReaderData

@MainActor
@Suite
struct BookmarkStoreProbeTests {

    static let schema = BookmarkSchema()

    func makeStore(_ schema: BookmarkSchema = schema) throws -> (BookmarkStore, GatedPersistence) {
        let persistence = try GatedPersistence(bookmark: schema)
        return (BookmarkStore(schema: schema, persistence: persistence), persistence)
    }

    @Test("A bookmark made right after clearAll must survive the batch delete", .timeLimit(.minutes(1)))
    func bookmarkAfterClearAllSurvives() async throws {
        let (store, persistence) = try makeStore()
        defer { persistence.releaseAll() }
        let old = EntryReference(sourceID: "s", key: "old")
        let entry = EntryReference(sourceID: "s", key: "kept")
        store.toggle(old)

        let gate = persistence.gateNextBackgroundContext()
        store.clearAll()                         // batch delete held back
        #expect(store.toggle(entry) == true)     // saved synchronously
        #expect(store.isBookmarked(entry))
        let before = store.revision
        gate.signal()
        try await waitUntil("clearAll finishes") { store.revision != before }

        #expect(!store.isBookmarked(old))
        #expect(store.isBookmarked(entry), "the bookmark made after clearAll was deleted by it")
    }

    @Test("Keys and ids with special characters toggle on and off exactly",
          arguments: ["it's", "100%", "a\"b", "line\nbreak", "📚🇯🇵", "%@", "%K", "' OR 1==1", "\\",
                      "dir/page.html#anchor", String(repeating: "x", count: 20_000), ""])
    func specialKeys(key: String) throws {
        let (store, _) = try makeStore()
        let entry = EntryReference(sourceID: "src '%' \"", key: key)
        let near = EntryReference(sourceID: "src '%' \"", key: key + "x")

        #expect(store.toggle(entry) == true)
        #expect(store.isBookmarked(entry))
        #expect(!store.isBookmarked(near))
        #expect(store.all().map(\.entry) == [entry])
        #expect(store.toggle(entry) == false)
        #expect(store.all().isEmpty)
    }

    @Test("Keys differing only by case are separate bookmarks")
    func caseSensitivity() throws {
        let (store, _) = try makeStore()
        store.toggle(EntryReference(sourceID: "s", key: "Polish"))
        #expect(!store.isBookmarked(EntryReference(sourceID: "s", key: "polish")))
    }

    @Test("Keys containing NUL are kept apart")
    func nul() throws {
        let (store, _) = try makeStore()
        store.toggle(EntryReference(sourceID: "s", key: "a\u{0}b"))
        #expect(store.isBookmarked(EntryReference(sourceID: "s", key: "a\u{0}b")))
        withKnownIssue("Core Data's SQLite store truncates strings at NUL") {
            #expect(!store.isBookmarked(EntryReference(sourceID: "s", key: "a\u{0}c")))
            #expect(!store.isBookmarked(EntryReference(sourceID: "s", key: "a")))
        }
        #expect(store.all().first?.entry.key == "a\u{0}b")
    }

    @Test("Canonically equal keys: the store and the value type disagree about identity")
    func normalizationForms() throws {
        let (store, _) = try makeStore()
        let nfc = EntryReference(sourceID: "s", key: "caf\u{E9}")
        let nfd = EntryReference(sourceID: "s", key: "cafe\u{301}")
        #expect(nfc == nfd)                       // Swift: one entry

        store.toggle(nfc)
        let bookmarkedViaTwin = store.isBookmarked(nfd)
        let created = store.toggle(nfd)           // "the same" entry: should un-bookmark
        let all = store.all()

        withKnownIssue("EntryReference compares canonically, the fetch predicate by bytes") {
            #expect(bookmarkedViaTwin, "isBookmarked is false for an EntryReference equal to the bookmarked one")
            #expect(created == false, "toggle added a second bookmark for an equal entry")
            // Two records whose Bookmark values compare equal: an
            // NSDiffableDataSourceSnapshot rejects duplicate identifiers.
            #expect(Set(all).count == all.count, "all() returned \(all.count) bookmarks that are all ==")
        }
    }

    @Test("all() can return bookmarks that are equal to each other (sync duplicates)")
    func allReturnsEqualDuplicates() throws {
        let (store, persistence) = try makeStore()
        for _ in 0..<2 {
            try persistence.insert(Self.schema.entityName, [
                Self.schema.sourceIDAttribute: "s", Self.schema.keyAttribute: "dup",
                Self.schema.createdAtAttribute: Date(),
            ])
        }
        let all = store.all()
        // Hashable says these are one item; a diffable snapshot built from
        // `all()` gets the same identifier twice.
        withKnownIssue("all() does not collapse the duplicates its Hashable conformance equates") {
            #expect(Set(all).count == all.count, "all() has \(all.count) items but \(Set(all).count) distinct")
        }
    }

    @Test("An empty stored title is shown as empty rather than falling back to the key")
    func emptyTitle() throws {
        let (store, _) = try makeStore()
        store.toggle(EntryReference(sourceID: "s", key: "k"), title: "")
        #expect(store.all().first?.title == "")
    }

    @Test("A record with a missing key or source comes back with empty strings")
    func nullColumns() throws {
        let (store, persistence) = try makeStore()
        try persistence.insert(Self.schema.entityName, [Self.schema.createdAtAttribute: Date()])
        let all = store.all()
        #expect(all.map(\.entry) == [EntryReference(sourceID: "", key: "")])
        // Toggling the empty entry must not touch the NULL record silently
        // either way; pin what happens.
        #expect(store.isBookmarked(EntryReference(sourceID: "", key: "")) == false)
    }

    @Test("Deleting a bookmark after clearAll removed it is harmless", .timeLimit(.minutes(1)))
    func deleteAfterClear() async throws {
        let (store, _) = try makeStore()
        store.toggle(EntryReference(sourceID: "s", key: "k"))
        let id = try #require(store.all().first?.objectID)
        let before = store.revision
        store.clearAll()
        try await waitUntil("cleared") { store.revision != before }
        store.delete(objectIDs: [id])
        #expect(store.all().isEmpty)
    }
}
