import Testing
import Foundation
@preconcurrency import CoreData
@testable import PadReaderData

extension TestPersistence {

    /// A stack whose only entity is the counter entity `schema` describes.
    convenience init(schema: CounterSchema) throws {
        try self.init(entities: [Self.entity(schema.entityName, [
            (schema.keyAttribute, .stringAttributeType),
            (schema.countAttribute, .integer64AttributeType),
            (schema.updatedAtAttribute, .dateAttributeType),
        ])])
    }

    func insertCounter(schema: CounterSchema, key: String, count: Int64) throws {
        try insert(schema.entityName, [schema.keyAttribute: key, schema.countAttribute: NSNumber(value: count)])
    }

    /// key → count as stored on disk.
    func storedCounters(schema: CounterSchema) throws -> [String: Int64] {
        let context = container.newBackgroundContext()
        return try context.performAndWait {
            var result: [String: Int64] = [:]
            for record in try context.fetch(NSFetchRequest<NSManagedObject>(entityName: schema.entityName)) {
                guard let key = record.value(forKey: schema.keyAttribute) as? String else { continue }
                result[key] = (record.value(forKey: schema.countAttribute) as? NSNumber)?.int64Value ?? 0
            }
            return result
        }
    }
}

@MainActor
@Suite
struct CounterStoreTests {

    /// A model that predates the framework, with its own names.
    nonisolated static let legacySchema = CounterSchema(
        entityName: "TallyRecord",
        keyAttribute: "contextKey",
        countAttribute: "count",
        updatedAtAttribute: "updatedAt"
    )

    func makeStore(_ schema: CounterSchema = CounterSchema()) throws -> (CounterStore, TestPersistence) {
        let persistence = try TestPersistence(schema: schema)
        return (CounterStore(schema: schema, persistence: persistence), persistence)
    }

    @Test("A counter starts at zero and goes up by one per increment")
    func increments() throws {
        let (store, _) = try makeStore()

        #expect(store.count(for: "a:1") == 0)
        store.increment("a:1")
        store.increment("a:1")
        store.increment("a:2")

        #expect(store.count(for: "a:1") == 2)
        #expect(store.count(for: "a:2") == 1)
        #expect(store.revision == 3)
    }

    @Test("Counters are listed by key prefix, with the prefix removed")
    func prefixes() throws {
        let (store, _) = try makeStore()
        store.increment("a:1")
        store.increment("a:2")
        store.increment("a:2")
        store.increment("ba:1")

        #expect(store.counts(withPrefix: "a:") == ["1": 1, "2": 2])
        #expect(store.counts(withPrefix: "ba:") == ["1": 1])
        #expect(store.counts(withPrefix: "zz:").isEmpty)
    }

    @Test("Stored counters are read on first use", arguments: [CounterSchema(), legacySchema])
    func loadsStoredCounters(schema: CounterSchema) throws {
        let (store, persistence) = try makeStore(schema)
        try persistence.insertCounter(schema: schema, key: "a:1", count: 40)

        #expect(store.count(for: "a:1") == 40)
        store.increment("a:1")
        #expect(store.count(for: "a:1") == 41)
    }

    @Test("Flushing writes pending counters; nothing is written before",
          .timeLimit(.minutes(1)), arguments: [CounterSchema(), legacySchema])
    func flush(schema: CounterSchema) async throws {
        let (store, persistence) = try makeStore(schema)
        store.increment("a:1")
        store.increment("a:1")
        store.increment("a:2")
        #expect(try persistence.storedCounters(schema: schema).isEmpty)

        store.flush()
        try await waitUntil("counters are stored") {
            try persistence.storedCounters(schema: schema).count == 2
        }

        #expect(try persistence.storedCounters(schema: schema) == ["a:1": 2, "a:2": 1])
        #expect(try persistence.storedValues(schema.entityName, schema.updatedAtAttribute, as: Date.self).count == 2)
    }

    @Test("A flush updates the existing record instead of adding one", .timeLimit(.minutes(1)))
    func flushUpdatesInPlace() async throws {
        let (store, persistence) = try makeStore()
        try persistence.insertCounter(schema: store.schema, key: "a:1", count: 5)

        store.increment("a:1")
        store.flush()
        try await waitUntil("the counter is updated") {
            try persistence.storedCounters(schema: store.schema)["a:1"] == 6
        }

        #expect(try persistence.storedRecords(store.schema.entityName).count == 1)
    }

    @Test("A flush never lowers a stored counter that another device raised", .timeLimit(.minutes(1)))
    func flushKeepsLargerStoredValue() async throws {
        let (store, persistence) = try makeStore()
        store.increment("a:1")                      // cache: 1, nothing stored yet
        try persistence.insertCounter(schema: store.schema, key: "a:1", count: 100)
        store.increment("a:2")

        store.flush()
        try await waitUntil("the other counter is stored") {
            try persistence.storedCounters(schema: store.schema)["a:2"] == 1
        }

        #expect(try persistence.storedCounters(schema: store.schema)["a:1"] == 100)
    }

    @Test("Reaching the backlog threshold flushes without being asked", .timeLimit(.minutes(1)))
    func thresholdFlush() async throws {
        let (store, persistence) = try makeStore()

        for index in 0..<10 {
            store.increment("a:\(index)")
        }
        try await waitUntil("the burst is stored") {
            try persistence.storedCounters(schema: store.schema).count == 10
        }
    }

    @Test("A remote change raises counters to the stored value and keeps unsaved local ones",
          .timeLimit(.minutes(1)))
    func remoteChangeMerges() async throws {
        let (store, persistence) = try makeStore()
        store.increment("a:1")                      // local, unsaved: 1
        store.increment("a:local")                  // local only
        let before = store.revision

        try persistence.insertCounter(schema: store.schema, key: "a:1", count: 7)
        try persistence.insertCounter(schema: store.schema, key: "a:remote", count: 3)
        persistence.remoteChangeSubject.send()
        try await waitUntil("the remote change is merged") { store.revision != before }

        #expect(store.count(for: "a:1") == 7)
        #expect(store.count(for: "a:remote") == 3)
        #expect(store.count(for: "a:local") == 1)
    }

    @Test("A remote change never lowers a counter that is ahead locally", .timeLimit(.minutes(1)))
    func remoteChangeKeepsLargerLocalValue() async throws {
        let (store, persistence) = try makeStore()
        try persistence.insertCounter(schema: store.schema, key: "a:1", count: 2)
        for _ in 0..<3 { store.increment("a:1") }   // cache: 5, stored: 2
        let before = store.revision

        persistence.remoteChangeSubject.send()
        try await waitUntil("the remote change is merged") { store.revision != before }

        #expect(store.count(for: "a:1") == 5)
    }

    @Test("Resetting caches forgets unsaved counts and reads the store again")
    func resetCaches() throws {
        let (store, persistence) = try makeStore()
        try persistence.insertCounter(schema: store.schema, key: "a:1", count: 4)
        store.increment("a:1")
        store.increment("a:unsaved")

        store.resetCaches()

        #expect(store.count(for: "a:1") == 4)
        #expect(store.count(for: "a:unsaved") == 0)
    }
}
