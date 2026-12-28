import Testing
import Combine
import Foundation
@preconcurrency import CoreData
import PadReaderCore
@testable import PadReaderData

extension TestPersistence {

    /// A stack whose only entity is the bookmark entity `schema` describes.
    convenience init(schema: BookmarkSchema) throws {
        var attributes: [(String, NSAttributeType)] = [
            (schema.sourceIDAttribute, .stringAttributeType),
            (schema.keyAttribute, .stringAttributeType),
            (schema.createdAtAttribute, .dateAttributeType),
        ]
        if let titleAttribute = schema.titleAttribute {
            attributes.append((titleAttribute, .stringAttributeType))
        }
        try self.init(entities: [Self.entity(schema.entityName, attributes)])
    }

    /// Inserts a record behind the store's back, as sync would.
    func insertRecord(schema: BookmarkSchema, entry: EntryReference, createdAt: Date) throws {
        try insert(schema.entityName, [
            schema.sourceIDAttribute: entry.sourceID,
            schema.keyAttribute: entry.key,
            schema.createdAtAttribute: createdAt,
        ])
    }
}

@MainActor
@Suite
struct BookmarkStoreTests {

    /// A model that predates the framework: its own entity and attribute
    /// names, and no title column.
    nonisolated static let legacySchema = BookmarkSchema(
        entityName: "SavedItem",
        sourceIDAttribute: "ownerId",
        keyAttribute: "term",
        createdAtAttribute: "createdAt",
        titleAttribute: nil
    )

    nonisolated static let entry = EntryReference(sourceID: "source-a", key: "alpha")
    nonisolated static let other = EntryReference(sourceID: "source-b", key: "alpha")

    func makeStore(_ schema: BookmarkSchema = BookmarkSchema()) throws -> (BookmarkStore, TestPersistence) {
        let persistence = try TestPersistence(schema: schema)
        return (BookmarkStore(schema: schema, persistence: persistence), persistence)
    }

    /// Waits until `revision` moves past `value`, or fails after a few seconds.
    func waitForRevision(after value: UInt, in store: BookmarkStore) async throws {
        for _ in 0..<300 {
            if store.revision != value { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        Issue.record("revision did not change")
    }

    @Test("Toggling bookmarks an entry, toggling again removes it", arguments: [BookmarkSchema(), legacySchema])
    func toggle(schema: BookmarkSchema) throws {
        let (store, _) = try makeStore(schema)

        #expect(!store.isBookmarked(Self.entry))
        #expect(store.toggle(Self.entry) == true)
        #expect(store.isBookmarked(Self.entry))
        #expect(store.revision == 1)

        #expect(store.toggle(Self.entry) == false)
        #expect(!store.isBookmarked(Self.entry))
        #expect(store.all().isEmpty)
        #expect(store.revision == 2)
    }

    @Test("The same key in another source is a different entry")
    func entriesAreScopedToTheirSource() throws {
        let (store, _) = try makeStore()

        store.toggle(Self.entry)

        #expect(store.isBookmarked(Self.entry))
        #expect(!store.isBookmarked(Self.other))
    }

    @Test("Bookmarks come back most recent first, with their entry and creation time")
    func listing() throws {
        let (store, persistence) = try makeStore()
        let old = Date(timeIntervalSince1970: 1_000)
        try persistence.insertRecord(schema: store.schema, entry: Self.other, createdAt: old)

        store.toggle(Self.entry)

        let all = store.all()
        #expect(all.map(\.entry) == [Self.entry, Self.other])
        #expect(all.last?.createdAt == old)
        #expect(all.first?.createdAt != nil)
    }

    @Test("A stored title is returned; without one the key stands in")
    func titles() throws {
        let (store, _) = try makeStore()

        store.toggle(Self.entry, title: "Alpha (noun)")
        store.toggle(Self.other)

        let titles = Dictionary(uniqueKeysWithValues: store.all().map { ($0.entry, $0.title) })
        #expect(titles[Self.entry] == "Alpha (noun)")
        #expect(titles[Self.other] == "alpha")
    }

    @Test("A schema without a title attribute ignores the title and uses the key")
    func titleWithoutAttribute() throws {
        let (store, _) = try makeStore(Self.legacySchema)

        store.toggle(Self.entry, title: "ignored")

        #expect(store.all().map(\.title) == ["alpha"])
    }

    @Test("Toggling an entry that sync duplicated removes every copy")
    func duplicatesAreRemovedTogether() throws {
        let (store, persistence) = try makeStore()
        try persistence.insertRecord(schema: store.schema, entry: Self.entry, createdAt: Date())
        try persistence.insertRecord(schema: store.schema, entry: Self.entry, createdAt: Date())
        #expect(store.all().count == 2)

        #expect(store.toggle(Self.entry) == false)

        #expect(store.all().isEmpty)
    }

    @Test("Deleting by record id removes that bookmark; deleting it twice is harmless")
    func deleteByObjectID() throws {
        let (store, _) = try makeStore()
        store.toggle(Self.entry)
        store.toggle(Self.other)
        let target = try #require(store.all().first { $0.entry == Self.entry })
        let before = store.revision

        store.delete(objectIDs: [target.objectID])
        #expect(store.all().map(\.entry) == [Self.other])
        #expect(store.revision == before + 1)

        store.delete(objectIDs: [target.objectID])
        #expect(store.all().map(\.entry) == [Self.other])
        #expect(store.revision == before + 1)
    }

    @Test("Deleting several records removes them in one change; records already gone are skipped")
    func deleteByObjectIDs() throws {
        let (store, persistence) = try makeStore()
        try persistence.insertRecord(schema: store.schema, entry: Self.entry, createdAt: Date())
        try persistence.insertRecord(schema: store.schema, entry: Self.entry, createdAt: Date())
        store.toggle(Self.other)
        let copies = store.all().filter { $0.entry == Self.entry }.map(\.objectID)
        #expect(copies.count == 2)
        let before = store.revision

        store.delete(objectIDs: copies)
        #expect(store.all().map(\.entry) == [Self.other])
        #expect(store.revision == before + 1)

        store.delete(objectIDs: copies)
        store.delete(objectIDs: [])
        #expect(store.all().map(\.entry) == [Self.other])
        #expect(store.revision == before + 1)

        let other = try #require(store.all().first?.objectID)
        store.delete(objectIDs: copies + [other])
        #expect(store.all().isEmpty)
        #expect(store.revision == before + 2)
    }

    @Test("Clearing removes everything and then bumps the revision",
          .timeLimit(.minutes(1)), arguments: [BookmarkSchema(), legacySchema])
    func clearAll(schema: BookmarkSchema) async throws {
        let (store, _) = try makeStore(schema)
        store.toggle(Self.entry)
        store.toggle(Self.other)
        let before = store.revision

        store.clearAll()
        try await waitForRevision(after: before, in: store)

        #expect(store.all().isEmpty)
        #expect(!store.isBookmarked(Self.entry))
    }

    @Test("A remote change bumps the revision once, after a short quiet period",
          .timeLimit(.minutes(1)))
    func remoteChange() async throws {
        let (store, persistence) = try makeStore()

        persistence.remoteChangeSubject.send()
        persistence.remoteChangeSubject.send()
        #expect(store.revision == 0)

        try await waitForRevision(after: 0, in: store)
        #expect(store.revision == 1)
    }

    @Test("Resetting caches bumps the revision")
    func resetCaches() throws {
        let (store, _) = try makeStore()
        store.resetCaches()
        #expect(store.revision == 1)
    }

    @Test("Bookmarks of the same entry are equal whatever record they came from")
    func valueIdentity() throws {
        let (store, persistence) = try makeStore()
        try persistence.insertRecord(schema: store.schema, entry: Self.entry, createdAt: Date())
        try persistence.insertRecord(schema: store.schema, entry: Self.entry, createdAt: Date())

        let all = store.all()
        #expect(all.count == 2)
        #expect(all[0].objectID != all[1].objectID)
        #expect(all[0] == all[1])
        #expect(Set(all).count == 1)
    }
}
