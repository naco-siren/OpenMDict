import Testing
import Combine
import Foundation
@preconcurrency import CoreData
import PadReaderCore
@testable import PadReaderData

extension TestPersistence {

    /// A stack whose only entity is the history entity `schema` describes.
    convenience init(schema: LookupHistorySchema) throws {
        try self.init(entities: [Self.entity(schema.entityName, [
            (schema.sourceIDAttribute, .stringAttributeType),
            (schema.keyAttribute, .stringAttributeType),
            (schema.firstLookedUpAtAttribute, .dateAttributeType),
            (schema.lastLookedUpAtAttribute, .dateAttributeType),
            (schema.countAttribute, .integer32AttributeType),
            (schema.scopeSourceIDAttribute, .stringAttributeType),
            (schema.scopeCollectionIDAttribute, .stringAttributeType),
        ])])
    }

    /// Inserts a history record behind the store's back, as sync would.
    @discardableResult
    func insertLookup(
        schema: LookupHistorySchema, entry: EntryReference,
        scopeSourceID: String? = nil, scopeCollectionID: String? = nil,
        last: Date, count: Int
    ) throws -> NSManagedObjectID {
        try insert(schema.entityName, [
            schema.sourceIDAttribute: entry.sourceID,
            schema.keyAttribute: entry.key,
            schema.firstLookedUpAtAttribute: last,
            schema.lastLookedUpAtAttribute: last,
            schema.countAttribute: NSNumber(value: count),
            schema.scopeSourceIDAttribute: scopeSourceID,
            schema.scopeCollectionIDAttribute: scopeCollectionID,
        ])
    }
}

@MainActor
@Suite
struct LookupHistoryStoreTests {

    /// A model that predates the framework, with its own names.
    nonisolated static let legacySchema = LookupHistorySchema(
        entityName: "VisitRecord",
        sourceIDAttribute: "ownerId",
        keyAttribute: "term",
        firstLookedUpAtAttribute: "firstSeenAt",
        lastLookedUpAtAttribute: "lastSeenAt",
        countAttribute: "visits",
        scopeSourceIDAttribute: "contextOwnerId",
        scopeCollectionIDAttribute: "contextSetId"
    )

    nonisolated static let alpha = EntryReference(sourceID: "source-a", key: "alpha")
    nonisolated static let beta = EntryReference(sourceID: "source-a", key: "beta")
    nonisolated static let alphaElsewhere = EntryReference(sourceID: "source-b", key: "alpha")

    nonisolated static func at(_ seconds: TimeInterval) -> Date {
        Date(timeIntervalSince1970: 1_700_000_000 + seconds)
    }

    func makeStore(
        _ schema: LookupHistorySchema = LookupHistorySchema()
    ) throws -> (LookupHistoryStore, TestPersistence) {
        let persistence = try TestPersistence(schema: schema)
        return (LookupHistoryStore(schema: schema, persistence: persistence), persistence)
    }

    // MARK: - Recording and reading

    @Test("Repeating a lookup in the same scope updates one record")
    func repeatedLookup() throws {
        let (store, _) = try makeStore()

        store.record(Self.alpha, scope: .source("source-a"), at: Self.at(0))
        store.record(Self.alpha, scope: .source("source-a"), at: Self.at(60))

        let records = store.records(in: .source("source-a"))
        #expect(records.count == 1)
        #expect(records[0].entry == Self.alpha)
        #expect(records[0].scope == .source("source-a"))
        #expect(records[0].count == 2)
        #expect(records[0].firstLookedUpAt == Self.at(0))
        #expect(records[0].lastLookedUpAt == Self.at(60))
        #expect(store.revision == 2)
    }

    @Test("The same entry looked up in different scopes has a record per scope")
    func recordPerScope() throws {
        let (store, _) = try makeStore()

        store.record(Self.alpha, scope: .source("source-a"), at: Self.at(0))
        store.record(Self.alpha, scope: .collection("all"), at: Self.at(10))
        store.record(Self.alpha, scope: nil, at: Self.at(20))

        #expect(store.records(in: .source("source-a")).count == 1)
        #expect(store.records(in: .collection("all")).count == 1)
        #expect(store.records(in: nil).count == 3)
        #expect(store.records(in: nil).map(\.scope) == [nil, .collection("all"), .source("source-a")])
        #expect(store.totalCount(for: Self.alpha) == 3)
    }

    @Test("Records of a scope come back most recent first, and only that scope's")
    func scopedListing() throws {
        let (store, _) = try makeStore()

        store.record(Self.alpha, scope: .collection("all"), at: Self.at(0))
        store.record(Self.beta, scope: .collection("all"), at: Self.at(30))
        store.record(Self.alphaElsewhere, scope: .collection("other"), at: Self.at(60))

        #expect(store.records(in: .collection("all")).map(\.entry) == [Self.beta, Self.alpha])
        #expect(store.records(in: .collection("none")).isEmpty)
    }

    @Test("The all-scopes view keeps each entry once, at its most recent lookup")
    func latestPerEntry() throws {
        let (store, _) = try makeStore()

        store.record(Self.alpha, scope: .source("source-a"), at: Self.at(0))
        store.record(Self.beta, scope: nil, at: Self.at(10))
        store.record(Self.alpha, scope: .collection("all"), at: Self.at(20))

        let latest = store.latestRecordPerEntry()
        #expect(latest.map(\.entry) == [Self.alpha, Self.beta])
        #expect(latest[0].lastLookedUpAt == Self.at(20))
        #expect(latest[0].scope == .collection("all"))
    }

    @Test("Summaries add up an entry's scopes and report its latest lookup")
    func summaries() throws {
        let (store, _) = try makeStore()
        store.record(Self.alpha, scope: .source("source-a"), at: Self.at(0))
        store.record(Self.alpha, scope: .collection("all"), at: Self.at(50))
        store.record(Self.alpha, scope: .collection("all"), at: Self.at(40))
        store.record(Self.beta, scope: nil, at: Self.at(5))

        let summaries = store.summaries(for: [Self.alpha, Self.alphaElsewhere])

        #expect(summaries[Self.alpha] == LookupSummary(lastLookedUpAt: Self.at(40), count: 3))
        #expect(summaries[Self.alphaElsewhere] == nil)
        #expect(summaries[Self.beta] == nil)
        #expect(store.summaries(for: []).isEmpty)
    }

    @Test("The count publisher emits the current total and then each change, without repeats")
    func countPublisher() throws {
        let (store, _) = try makeStore()
        var received: [Int] = []
        let cancellable = store.totalCountPublisher(for: Self.alpha).sink { received.append($0) }
        defer { cancellable.cancel() }

        store.record(Self.alpha, scope: nil)
        store.record(Self.beta, scope: nil)          // another entry: no new value
        store.record(Self.alpha, scope: .collection("all"))

        #expect(received == [0, 1, 2])
    }

    // MARK: - Stored records

    @Test("Stored records are read on first use, under any attribute names",
          arguments: [LookupHistorySchema(), legacySchema])
    func loadsStoredRecords(schema: LookupHistorySchema) throws {
        let (store, persistence) = try makeStore(schema)
        try persistence.insertLookup(
            schema: schema, entry: Self.alpha, scopeCollectionID: "all", last: Self.at(0), count: 4
        )
        try persistence.insertLookup(
            schema: schema, entry: Self.beta, scopeSourceID: "", scopeCollectionID: "", last: Self.at(9), count: 1
        )

        let all = store.records(in: nil)
        #expect(all.map(\.entry) == [Self.beta, Self.alpha])
        #expect(all.map(\.scope) == [nil, .collection("all")])
        #expect(all.map(\.count) == [1, 4])
        #expect(all.allSatisfy { $0.objectID != nil })

        // A new lookup continues the stored record rather than starting over.
        store.record(Self.alpha, scope: .collection("all"), at: Self.at(100))
        #expect(store.totalCount(for: Self.alpha) == 5)
    }

    @Test("Flushing writes new records with every attribute; nothing is written before",
          .timeLimit(.minutes(1)), arguments: [LookupHistorySchema(), legacySchema])
    func flushInserts(schema: LookupHistorySchema) async throws {
        let (store, persistence) = try makeStore(schema)
        store.record(Self.alpha, scope: .source("source-a"), at: Self.at(0))
        store.record(Self.alpha, scope: .source("source-a"), at: Self.at(30))
        store.record(Self.beta, scope: .collection("all"), at: Self.at(60))
        #expect(try persistence.storedRecords(schema.entityName).isEmpty)

        store.flush()
        try await waitUntil("both records are stored") {
            try persistence.storedRecords(schema.entityName).count == 2
        }

        let stored = try persistence.container.viewContext.fetch(
            NSFetchRequest<NSManagedObject>(entityName: schema.entityName)
        )
        let alpha = try #require(stored.first { $0.value(forKey: schema.keyAttribute) as? String == "alpha" })
        #expect(alpha.value(forKey: schema.sourceIDAttribute) as? String == "source-a")
        #expect(alpha.value(forKey: schema.scopeSourceIDAttribute) as? String == "source-a")
        #expect(alpha.value(forKey: schema.scopeCollectionIDAttribute) == nil)
        #expect(alpha.value(forKey: schema.firstLookedUpAtAttribute) as? Date == Self.at(0))
        #expect(alpha.value(forKey: schema.lastLookedUpAtAttribute) as? Date == Self.at(30))
        #expect((alpha.value(forKey: schema.countAttribute) as? NSNumber)?.intValue == 2)

        let beta = try #require(stored.first { $0.value(forKey: schema.keyAttribute) as? String == "beta" })
        #expect(beta.value(forKey: schema.scopeSourceIDAttribute) == nil)
        #expect(beta.value(forKey: schema.scopeCollectionIDAttribute) as? String == "all")
    }

    @Test("A flush updates the stored record of the same entry and scope, even when its empty scope column is an empty string",
          .timeLimit(.minutes(1)))
    func flushUpdatesInPlace() async throws {
        let (store, persistence) = try makeStore()
        let schema = store.schema
        try persistence.insertLookup(
            schema: schema, entry: Self.alpha, scopeSourceID: "", scopeCollectionID: "all",
            last: Self.at(0), count: 4
        )

        store.record(Self.alpha, scope: .collection("all"), at: Self.at(500))
        store.flush()
        try await waitUntil("the record is updated") {
            try persistence.storedValues(schema.entityName, schema.countAttribute, as: NSNumber.self)
                .map(\.intValue) == [5]
        }

        #expect(try persistence.storedValues(schema.entityName, schema.lastLookedUpAtAttribute, as: Date.self)
                == [Self.at(500)])
    }

    @Test("After a flush, new records can be deleted individually", .timeLimit(.minutes(1)))
    func objectIDsAreBackfilled() async throws {
        let (store, persistence) = try makeStore()
        store.record(Self.alpha, scope: nil, at: Self.at(0))
        store.record(Self.beta, scope: nil, at: Self.at(1))
        #expect(store.records(in: nil).allSatisfy { $0.objectID == nil })

        store.flush()
        try await waitUntil("the records have ids") {
            store.records(in: nil).allSatisfy { $0.objectID != nil }
        }

        let alphaID = try #require(store.records(in: nil).first { $0.entry == Self.alpha }?.objectID)
        store.delete(objectID: alphaID)

        #expect(store.records(in: nil).map(\.entry) == [Self.beta])
        #expect(try persistence.storedValues(store.schema.entityName, store.schema.keyAttribute, as: String.self)
                == ["beta"])
    }

    // MARK: - Deleting

    @Test("Deleting a record that is already gone is harmless")
    func deleteTwice() throws {
        let (store, persistence) = try makeStore()
        let id = try persistence.insertLookup(schema: store.schema, entry: Self.alpha, last: Self.at(0), count: 1)
        #expect(store.records(in: nil).count == 1)

        store.delete(objectID: id)
        store.delete(objectID: id)

        #expect(store.records(in: nil).isEmpty)
    }

    @Test("Clearing a scope removes its records, stored and unsaved, and leaves the rest",
          .timeLimit(.minutes(1)), arguments: [LookupHistorySchema(), legacySchema])
    func clearScope(schema: LookupHistorySchema) async throws {
        let (store, persistence) = try makeStore(schema)
        try persistence.insertLookup(
            schema: schema, entry: Self.alpha, scopeCollectionID: "all", last: Self.at(0), count: 2
        )
        try persistence.insertLookup(
            schema: schema, entry: Self.beta, scopeSourceID: "source-a", last: Self.at(1), count: 1
        )
        store.record(Self.beta, scope: .collection("all"), at: Self.at(2))   // unsaved

        store.clear(scope: .collection("all"))

        #expect(store.records(in: .collection("all")).isEmpty)
        #expect(store.records(in: nil).map(\.entry) == [Self.beta])
        try await waitUntil("the stored record is gone") {
            try persistence.storedRecords(schema.entityName).count == 1
        }

        // The unsaved record was dropped, not merely hidden: a flush writes nothing.
        store.flush()
        try await Task.sleep(nanoseconds: 100_000_000)
        #expect(try persistence.storedRecords(schema.entityName).count == 1)
    }

    @Test("Clearing everything empties the cache and the store", .timeLimit(.minutes(1)))
    func clearAll() async throws {
        let (store, persistence) = try makeStore()
        try persistence.insertLookup(schema: store.schema, entry: Self.alpha, last: Self.at(0), count: 2)
        store.record(Self.beta, scope: nil)

        store.clearAll()

        #expect(store.records(in: nil).isEmpty)
        #expect(store.totalCount(for: Self.alpha) == 0)
        try await waitUntil("the store is empty") {
            try persistence.storedRecords(store.schema.entityName).isEmpty
        }
    }

    // MARK: - Remote changes

    @Test("A remote change brings in stored records and keeps unsaved local lookups on top",
          .timeLimit(.minutes(1)))
    func remoteChange() async throws {
        let (store, persistence) = try makeStore()
        try persistence.insertLookup(
            schema: store.schema, entry: Self.alpha, scopeCollectionID: "all", last: Self.at(0), count: 1
        )
        // Local, unsaved: the same record, further along.
        store.record(Self.alpha, scope: .collection("all"), at: Self.at(100))
        store.record(Self.alpha, scope: .collection("all"), at: Self.at(200))
        let before = store.revision

        try persistence.insertLookup(
            schema: store.schema, entry: Self.beta, scopeSourceID: "source-a", last: Self.at(50), count: 9
        )
        persistence.remoteChangeSubject.send()
        try await waitUntil("the remote change is merged") { store.revision != before }

        #expect(store.totalCount(for: Self.beta) == 9)
        let alpha = try #require(store.records(in: .collection("all")).first)
        #expect(alpha.count == 3)
        #expect(alpha.lastLookedUpAt == Self.at(200))
    }

    @Test("Resetting caches forgets unsaved lookups and reads the store again")
    func resetCaches() throws {
        let (store, persistence) = try makeStore()
        try persistence.insertLookup(schema: store.schema, entry: Self.alpha, last: Self.at(0), count: 3)
        store.record(Self.beta, scope: nil)

        store.resetCaches()

        #expect(store.records(in: nil).map(\.entry) == [Self.alpha])
    }
}
