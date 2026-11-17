import Testing
import Combine
import Foundation
@preconcurrency import CoreData
import PadReaderCore
@testable import PadReaderData

// MARK: - Helpers

/// A Core Data stack whose background contexts can be held back.
///
/// `gateNextBackgroundContext()` makes the next context handed to a store
/// start with a blocked block on its queue, so whatever the store then runs
/// on that context waits until the test releases the gate. That turns the
/// "X happens while a flush / batch delete is in flight" races into a fixed
/// order.
@MainActor
final class GatedPersistence: PersistenceProviding {

    let container: NSPersistentContainer
    let remoteChangeSubject = PassthroughSubject<Void, Never>()
    private(set) var backgroundContextsMade = 0
    private var pendingGates: [DispatchSemaphore] = []
    private var allGates: [DispatchSemaphore] = []

    init(entities: [NSEntityDescription]) throws {
        let model = NSManagedObjectModel()
        model.entities = entities
        container = NSPersistentContainer(name: "PadReaderProbe", managedObjectModel: model)
        let description = NSPersistentStoreDescription(url: URL(fileURLWithPath: "/dev/null"))
        description.shouldAddStoreAsynchronously = false
        container.persistentStoreDescriptions = [description]
        var loadError: (any Error)?
        container.loadPersistentStores { _, error in loadError = error }
        if let loadError { throw loadError }
        container.viewContext.automaticallyMergesChangesFromParent = true
    }

    convenience init(history schema: LookupHistorySchema, countType: NSAttributeType = .integer32AttributeType) throws {
        try self.init(entities: [TestPersistence.entity(schema.entityName, [
            (schema.sourceIDAttribute, .stringAttributeType),
            (schema.keyAttribute, .stringAttributeType),
            (schema.firstLookedUpAtAttribute, .dateAttributeType),
            (schema.lastLookedUpAtAttribute, .dateAttributeType),
            (schema.countAttribute, countType),
            (schema.scopeSourceIDAttribute, .stringAttributeType),
            (schema.scopeCollectionIDAttribute, .stringAttributeType),
        ])])
    }

    convenience init(counter schema: CounterSchema) throws {
        try self.init(entities: [TestPersistence.entity(schema.entityName, [
            (schema.keyAttribute, .stringAttributeType),
            (schema.countAttribute, .integer64AttributeType),
            (schema.updatedAtAttribute, .dateAttributeType),
        ])])
    }

    convenience init(bookmark schema: BookmarkSchema) throws {
        var attributes: [(String, NSAttributeType)] = [
            (schema.sourceIDAttribute, .stringAttributeType),
            (schema.keyAttribute, .stringAttributeType),
            (schema.createdAtAttribute, .dateAttributeType),
        ]
        if let title = schema.titleAttribute { attributes.append((title, .stringAttributeType)) }
        try self.init(entities: [TestPersistence.entity(schema.entityName, attributes)])
    }

    var viewContext: NSManagedObjectContext { container.viewContext }
    var remoteChanges: AnyPublisher<Void, Never> { remoteChangeSubject.eraseToAnyPublisher() }

    func newBackgroundContext() -> NSManagedObjectContext {
        backgroundContextsMade += 1
        let context = container.newBackgroundContext()
        if !pendingGates.isEmpty {
            let gate = pendingGates.removeFirst()
            context.perform { gate.wait() }
        }
        return context
    }

    /// The next background context a store asks for is held until the
    /// returned semaphore is signalled.
    func gateNextBackgroundContext() -> DispatchSemaphore {
        let gate = DispatchSemaphore(value: 0)
        pendingGates.append(gate)
        allGates.append(gate)
        return gate
    }

    /// Releases every gate, so no queue is left blocked after a test.
    func releaseAll() {
        for gate in allGates { gate.signal() }
        allGates.removeAll()
    }

    @discardableResult
    func insert(_ entityName: String, _ values: [String: Any?]) throws -> NSManagedObjectID {
        let record = NSEntityDescription.insertNewObject(forEntityName: entityName, into: viewContext)
        for (key, value) in values { record.setValue(value, forKey: key) }
        try viewContext.save()
        return record.objectID
    }

    /// Every stored row, read fresh from the store, as plain values.
    func rows(_ entityName: String) throws -> [[String: Any]] {
        let context = container.newBackgroundContext()
        return try context.performAndWait {
            try context.fetch(NSFetchRequest<NSManagedObject>(entityName: entityName)).map { record in
                var values: [String: Any] = [:]
                for name in record.entity.attributesByName.keys {
                    if let value = record.value(forKey: name) { values[name] = value }
                }
                return values
            }
        }
    }
}

/// Polls `condition` for up to `seconds`; returns whether it became true.
/// Unlike `waitUntil` it records no issue, so a test can wait for something
/// that only happens when the code misbehaves.
@MainActor
func poll(seconds: Double = 2, _ condition: () throws -> Bool) async rethrows -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if try condition() { return true }
        try? await Task.sleep(nanoseconds: 10_000_000)
    }
    return try condition()
}

@MainActor
func settle(_ seconds: Double = 0.3) async {
    try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
}

// MARK: - Lookup history: ordering

@MainActor
@Suite
struct LookupHistoryOrderingProbeTests {

    static let schema = LookupHistorySchema()
    static let alpha = EntryReference(sourceID: "source-a", key: "alpha")
    static let beta = EntryReference(sourceID: "source-a", key: "beta")
    static func at(_ seconds: TimeInterval) -> Date { Date(timeIntervalSince1970: 1_700_000_000 + seconds) }

    func keys(_ persistence: GatedPersistence) throws -> [String] {
        try persistence.rows(Self.schema.entityName).compactMap { $0[Self.schema.keyAttribute] as? String }.sorted()
    }

    func counts(_ persistence: GatedPersistence, key: String) throws -> [Int] {
        try persistence.rows(Self.schema.entityName)
            .filter { $0[Self.schema.keyAttribute] as? String == key }
            .compactMap { ($0[Self.schema.countAttribute] as? NSNumber)?.intValue }
    }

    func seed(_ persistence: GatedPersistence, _ entry: EntryReference, scopeSourceID: String? = nil,
              count: Int, at date: Date) throws -> NSManagedObjectID {
        try persistence.insert(Self.schema.entityName, [
            Self.schema.sourceIDAttribute: entry.sourceID,
            Self.schema.keyAttribute: entry.key,
            Self.schema.firstLookedUpAtAttribute: date,
            Self.schema.lastLookedUpAtAttribute: date,
            Self.schema.countAttribute: NSNumber(value: count),
            Self.schema.scopeSourceIDAttribute: scopeSourceID,
        ])
    }

    @Test("clearAll while a flush is in flight: the cleared lookup must not come back from disk",
          .timeLimit(.minutes(1)))
    func clearAllDuringInFlightFlush() async throws {
        let persistence = try GatedPersistence(history: Self.schema)
        defer { persistence.releaseAll() }
        let store = LookupHistoryStore(schema: Self.schema, persistence: persistence)
        _ = try seed(persistence, Self.beta, count: 1, at: Self.at(0))   // marks when the batch delete has run

        store.record(Self.alpha, scope: nil, at: Self.at(10))
        let gate = persistence.gateNextBackgroundContext()
        store.flush()                       // captured alpha; waits behind the gate
        store.clearAll()                    // its batch delete waits for the flush
        gate.signal()                       // the flush lands, then the delete
        await store.waitForPendingWrites()

        #expect(try keys(persistence).isEmpty, "the flush that was in flight re-inserted a cleared lookup")

        // And it comes back to the user once the cache is re-read.
        store.resetCaches()
        #expect(store.records(in: nil).isEmpty)
    }

    @Test("clear(scope:) while a flush is in flight: the cleared lookup must not come back",
          .timeLimit(.minutes(1)))
    func clearScopeDuringInFlightFlush() async throws {
        let persistence = try GatedPersistence(history: Self.schema)
        defer { persistence.releaseAll() }
        let store = LookupHistoryStore(schema: Self.schema, persistence: persistence)
        _ = try seed(persistence, Self.beta, scopeSourceID: "s", count: 1, at: Self.at(0))

        store.record(Self.alpha, scope: .source("s"), at: Self.at(10))
        let gate = persistence.gateNextBackgroundContext()
        store.flush()
        store.clear(scope: .source("s"))    // its batch delete waits for the flush
        gate.signal()
        await store.waitForPendingWrites()

        #expect(try keys(persistence).isEmpty, "the flush that was in flight re-inserted a cleared lookup")
    }

    @Test("delete(objectID:) while a flush of the same record is in flight: the record must stay deleted",
          .timeLimit(.minutes(1)))
    func deleteDuringInFlightFlush() async throws {
        let persistence = try GatedPersistence(history: Self.schema)
        defer { persistence.releaseAll() }
        let store = LookupHistoryStore(schema: Self.schema, persistence: persistence)
        let id = try seed(persistence, Self.alpha, count: 1, at: Self.at(0))

        store.record(Self.alpha, scope: nil, at: Self.at(10))   // count 2, dirty
        let gate = persistence.gateNextBackgroundContext()
        store.flush()
        store.delete(objectID: id)                               // synchronous on the view context
        #expect(try keys(persistence).isEmpty)
        #expect(store.records(in: nil).isEmpty)
        gate.signal()
        await store.waitForPendingWrites()

        #expect(try keys(persistence).isEmpty, "the in-flight flush re-created the deleted record")
    }

    @Test("Lookups recorded right after clearAll must survive its batch delete",
          .timeLimit(.minutes(1)))
    func recordsAfterClearAllSurvive() async throws {
        let persistence = try GatedPersistence(history: Self.schema)
        defer { persistence.releaseAll() }
        let store = LookupHistoryStore(schema: Self.schema, persistence: persistence)
        _ = store.records(in: nil)

        let gate = persistence.gateNextBackgroundContext()
        store.clearAll()                                 // batch delete waits behind the gate
        for index in 0..<10 {                            // threshold → a flush, queued after the delete
            store.record(EntryReference(sourceID: "s", key: "k\(index)"), scope: nil, at: Self.at(Double(index)))
        }
        gate.signal()
        await store.waitForPendingWrites()

        #expect(try keys(persistence).count == 10, "the late batch delete wiped lookups made after clearAll")
        #expect(store.records(in: nil).count == 10)
    }

    @Test("A flush that is held up does not let a later flush overtake it or lower the stored count",
          .timeLimit(.minutes(1)))
    func outOfOrderFlushes() async throws {
        let persistence = try GatedPersistence(history: Self.schema)
        defer { persistence.releaseAll() }
        let store = LookupHistoryStore(schema: Self.schema, persistence: persistence)

        store.record(Self.alpha, scope: nil, at: Self.at(0))     // count 1
        let gate = persistence.gateNextBackgroundContext()
        store.flush()                                            // flush #1 (count 1) held back
        store.record(Self.alpha, scope: nil, at: Self.at(10))    // count 2
        store.flush()                                            // flush #2 waits its turn
        gate.signal()
        await store.waitForPendingWrites()

        let final = try counts(persistence, key: "alpha")
        #expect(final == [2], "a stale flush overwrote the newer count: stored \(final)")
        #expect(store.totalCount(for: Self.alpha) == 2)
    }

    @Test("A remote change while a flush is in flight must not lose the lookup being flushed",
          .timeLimit(.minutes(1)))
    func remoteChangeDuringInFlightFlushLosesALookup() async throws {
        let persistence = try GatedPersistence(history: Self.schema)
        defer { persistence.releaseAll() }
        let store = LookupHistoryStore(schema: Self.schema, persistence: persistence)
        _ = try seed(persistence, Self.alpha, count: 5, at: Self.at(0))
        #expect(store.totalCount(for: Self.alpha) == 5)

        store.record(Self.alpha, scope: nil, at: Self.at(10))   // 6, dirty
        let gate = persistence.gateNextBackgroundContext()
        store.flush()                                           // takes the dirty key, held back
        let before = store.revision
        persistence.remoteChangeSubject.send()
        try await waitUntil("the remote change is merged") { store.revision != before }

        // The cache has been re-read from disk, which does not have the 6th lookup yet.
        let afterReload = store.totalCount(for: Self.alpha)

        gate.signal()
        try await waitUntil("the held flush lands") { try counts(persistence, key: "alpha") == [6] }

        store.record(Self.alpha, scope: nil, at: Self.at(20))   // the 7th lookup
        store.flush()
        _ = try await poll(seconds: 1) { try counts(persistence, key: "alpha") == [7] }

        #expect(afterReload == 6, "reads went backwards while a flush was in flight")
        #expect(try counts(persistence, key: "alpha") == [7], "seven lookups, but the stored count says otherwise")
    }

    @Test("A new lookup whose flush is in flight must stay visible across a remote change",
          .timeLimit(.minutes(1)))
    func remoteChangeDuringInFlightFlushHidesNewRecord() async throws {
        let persistence = try GatedPersistence(history: Self.schema)
        defer { persistence.releaseAll() }
        let store = LookupHistoryStore(schema: Self.schema, persistence: persistence)

        store.record(Self.beta, scope: nil, at: Self.at(0))
        let gate = persistence.gateNextBackgroundContext()
        store.flush()
        let before = store.revision
        persistence.remoteChangeSubject.send()
        try await waitUntil("the remote change is merged") { store.revision != before }
        #expect(store.records(in: nil).map(\.entry) == [Self.beta], "the lookup vanished from history")

        gate.signal()
        try await waitUntil("the held flush lands") { try keys(persistence) == ["beta"] }
        await settle()
        // Still invisible after the save, until some later remote change.
        #expect(store.records(in: nil).map(\.entry) == [Self.beta], "saved, but still missing from reads")
    }

    @Test("Two store instances on one persistent store add up their lookups",
          .timeLimit(.minutes(1)))
    func twoInstancesOverwriteCounts() async throws {
        let persistence = try GatedPersistence(history: Self.schema)
        let first = LookupHistoryStore(schema: Self.schema, persistence: persistence)
        let second = LookupHistoryStore(schema: Self.schema, persistence: persistence)
        _ = first.records(in: nil)
        _ = second.records(in: nil)

        first.record(Self.alpha, scope: nil, at: Self.at(0))
        first.record(Self.alpha, scope: nil, at: Self.at(1))
        second.record(Self.alpha, scope: nil, at: Self.at(2))

        first.flush()
        try await waitUntil("first flush lands") { try counts(persistence, key: "alpha") == [2] }
        second.flush()
        _ = try await poll(seconds: 1) { try counts(persistence, key: "alpha") != [2] }

        // Three lookups, two writers: each flush adds its own to what is stored.
        let final = try counts(persistence, key: "alpha")
        #expect(final == [3], "stored \(final)")
    }
}

// MARK: - Lookup history: duplicates and identity

@MainActor
@Suite
struct LookupHistoryIdentityProbeTests {

    static let schema = LookupHistorySchema()
    static let alpha = EntryReference(sourceID: "source-a", key: "alpha")
    static func at(_ seconds: TimeInterval) -> Date { Date(timeIntervalSince1970: 1_700_000_000 + seconds) }

    func seed(_ persistence: GatedPersistence, _ entry: EntryReference,
              scopeSourceID: String? = nil, scopeCollectionID: String? = nil,
              count: Int, at date: Date) throws -> NSManagedObjectID {
        try persistence.insert(Self.schema.entityName, [
            Self.schema.sourceIDAttribute: entry.sourceID,
            Self.schema.keyAttribute: entry.key,
            Self.schema.firstLookedUpAtAttribute: date,
            Self.schema.lastLookedUpAtAttribute: date,
            Self.schema.countAttribute: NSNumber(value: count),
            Self.schema.scopeSourceIDAttribute: scopeSourceID,
            Self.schema.scopeCollectionIDAttribute: scopeCollectionID,
        ])
    }

    @Test("Deleting a history record that sync duplicated must remove the entry from history")
    func deleteRemovesSyncDuplicates() throws {
        let persistence = try GatedPersistence(history: Self.schema)
        let store = LookupHistoryStore(schema: Self.schema, persistence: persistence)
        _ = try seed(persistence, Self.alpha, scopeSourceID: "s", count: 2, at: Self.at(0))
        _ = try seed(persistence, Self.alpha, scopeSourceID: "s", count: 3, at: Self.at(1))

        let shown = store.records(in: nil)
        #expect(shown.count == 1)                 // two rows collapse into one cache entry
        let id = try #require(shown.first?.objectID)
        store.delete(objectID: id)
        #expect(store.records(in: nil).isEmpty)

        // The other duplicate is still on disk and returns on the next read.
        store.resetCaches()
        #expect(store.records(in: nil).isEmpty, "the deleted entry came back from its sync duplicate")
        #expect(try persistence.rows(Self.schema.entityName).isEmpty)
    }

    @Test("Special keys and ids round-trip through a flush and match their stored record",
          .timeLimit(.minutes(1)),
          arguments: ["it's", "100%", "a\"b", "line\nbreak", "tab\there", "emoji 📚🇯🇵", "dir/page.html#anchor",
                      "%@", "%K", "' OR 1==1", "\\", String(repeating: "长", count: 5000)])
    func specialKeysRoundTrip(key: String) async throws {
        let persistence = try GatedPersistence(history: Self.schema)
        let store = LookupHistoryStore(schema: Self.schema, persistence: persistence)
        let entry = EntryReference(sourceID: "src '%' \"id\"", key: key)

        store.record(entry, scope: .collection("c%'\"\n"), at: Self.at(0))
        store.flush()
        try await waitUntil("stored") { try persistence.rows(Self.schema.entityName).count == 1 }
        try await waitUntil("id backfilled") { store.records(in: nil).first?.objectID != nil }

        // A second lookup must update the same record, not add one.
        store.record(entry, scope: .collection("c%'\"\n"), at: Self.at(1))
        store.flush()
        try await waitUntil("updated") {
            try persistence.rows(Self.schema.entityName)
                .compactMap { ($0[Self.schema.countAttribute] as? NSNumber)?.intValue } == [2]
        }
        store.resetCaches()
        #expect(store.records(in: .collection("c%'\"\n")).map(\.entry) == [entry])
        #expect(store.totalCount(for: entry) == 2)
    }

    @Test("Keys that differ only in letter case are different entries")
    func caseSensitiveKeys() throws {
        let persistence = try GatedPersistence(history: Self.schema)
        let store = LookupHistoryStore(schema: Self.schema, persistence: persistence)
        store.record(EntryReference(sourceID: "s", key: "Polish"), scope: nil)
        store.record(EntryReference(sourceID: "s", key: "polish"), scope: nil)
        #expect(store.records(in: nil).count == 2)
    }

    @Test("Keys that are canonically equivalent but stored in different normalization forms")
    func normalizationForms() throws {
        let persistence = try GatedPersistence(history: Self.schema)
        let store = LookupHistoryStore(schema: Self.schema, persistence: persistence)
        let nfc = "caf\u{E9}"
        let nfd = "cafe\u{301}"
        #expect(nfc == nfd)   // Swift: canonical equivalence
        _ = try seed(persistence, EntryReference(sourceID: "s", key: nfc), count: 2, at: Self.at(0))
        _ = try seed(persistence, EntryReference(sourceID: "s", key: nfd), count: 3, at: Self.at(1))

        // Two rows on disk (Core Data compares bytes), one entry in memory
        // (Swift compares canonically): one row's count is silently dropped.
        #expect(try persistence.rows(Self.schema.entityName).count == 2)
        #expect(store.records(in: nil).count == 1)
        let total = store.totalCount(for: EntryReference(sourceID: "s", key: nfc))
        withKnownIssue("cache compares keys canonically, Core Data by bytes") {
            #expect(total == 5, "a stored row is invisible: the cache collapsed it into its canonical twin")
        }
    }

    @Test("Keys containing NUL are kept apart and round-trip", .timeLimit(.minutes(1)))
    func nulInKeys() async throws {
        let persistence = try GatedPersistence(history: Self.schema)
        let store = LookupHistoryStore(schema: Self.schema, persistence: persistence)
        let a = EntryReference(sourceID: "s", key: "a\u{0}b")
        let c = EntryReference(sourceID: "s", key: "a\u{0}c")
        store.record(a, scope: nil, at: Self.at(0))
        store.record(c, scope: nil, at: Self.at(1))
        store.flush()
        _ = try await poll { try persistence.rows(Self.schema.entityName).count == 2 }
        await settle()
        let storedKeys = try persistence.rows(Self.schema.entityName).compactMap { $0[Self.schema.keyAttribute] as? String }
        store.resetCaches()
        let reread = Set(store.records(in: nil).map(\.entry))
        withKnownIssue("Core Data's SQLite store truncates strings at NUL") {
            #expect(Set(storedKeys) == Set([a.key, c.key]), "stored \(storedKeys.map(\.debugDescription))")
            #expect(reread == Set([a, c]))
        }
    }

    @Test("Clearing a scope with an empty id clears nothing, in memory or on disk",
          .timeLimit(.minutes(1)))
    func clearEmptySourceScope() async throws {
        let persistence = try GatedPersistence(history: Self.schema)
        let store = LookupHistoryStore(schema: Self.schema, persistence: persistence)
        _ = try seed(persistence, Self.alpha, count: 1, at: Self.at(0))                         // NULL scope
        _ = try seed(persistence, EntryReference(sourceID: "s", key: "coll"),
                     scopeCollectionID: "c", count: 1, at: Self.at(1))                          // collection scope
        #expect(store.records(in: nil).count == 2)

        store.clear(scope: .source(""))
        let inMemory = store.records(in: nil).count
        await settle()
        store.resetCaches()
        let afterReload = store.records(in: nil).count

        // An empty id is how "no scope" is stored; it is not a scope to clear.
        #expect(inMemory == 2)
        #expect(afterReload == 2)
    }

    @Test("A count that passes Int32.max in a 32-bit count attribute stays at the maximum", .timeLimit(.minutes(1)))
    func int32Overflow() async throws {
        let persistence = try GatedPersistence(history: Self.schema, countType: .integer32AttributeType)
        let store = LookupHistoryStore(schema: Self.schema, persistence: persistence)
        _ = try seed(persistence, Self.alpha, count: Int(Int32.max), at: Self.at(0))
        store.record(Self.alpha, scope: nil, at: Self.at(1))
        #expect(store.totalCount(for: Self.alpha) == Int(Int32.max) + 1)
        store.flush()
        await settle(0.5)
        store.resetCaches()
        let reread = store.totalCount(for: Self.alpha)
        // A fresh read must never be lower than before.
        #expect(reread == Int(Int32.max), "reread \(reread)")
    }
}

// MARK: - Counters

@MainActor
@Suite
struct CounterOrderingProbeTests {

    static let schema = CounterSchema()

    func stored(_ persistence: GatedPersistence) throws -> [String: Int64] {
        var result: [String: Int64] = [:]
        for row in try persistence.rows(Self.schema.entityName) {
            guard let key = row[Self.schema.keyAttribute] as? String else { continue }
            result[key] = max(result[key] ?? 0, (row[Self.schema.countAttribute] as? NSNumber)?.int64Value ?? 0)
        }
        return result
    }

    @Test("Counter flushes completing out of order keep the larger value", .timeLimit(.minutes(1)))
    func outOfOrderFlushes() async throws {
        let persistence = try GatedPersistence(counter: Self.schema)
        defer { persistence.releaseAll() }
        let store = CounterStore(schema: Self.schema, persistence: persistence)
        store.increment("k")
        let gate = persistence.gateNextBackgroundContext()
        store.flush()
        store.increment("k")
        store.flush()
        try await waitUntil("second flush lands") { try stored(persistence)["k"] == 2 }
        gate.signal()
        await settle()
        #expect(try stored(persistence)["k"] == 2)
    }

    @Test("A remote change while a counter flush is in flight never lowers the cache", .timeLimit(.minutes(1)))
    func remoteChangeDuringFlush() async throws {
        let persistence = try GatedPersistence(counter: Self.schema)
        defer { persistence.releaseAll() }
        let store = CounterStore(schema: Self.schema, persistence: persistence)
        store.increment("k")
        store.increment("k")
        let gate = persistence.gateNextBackgroundContext()
        store.flush()
        let before = store.revision
        persistence.remoteChangeSubject.send()
        try await waitUntil("merged") { store.revision != before }
        #expect(store.count(for: "k") == 2)
        gate.signal()
        try await waitUntil("lands") { try stored(persistence)["k"] == 2 }
    }

    @Test("resetCaches while a counter flush is in flight loses an increment", .timeLimit(.minutes(1)))
    func resetDuringFlush() async throws {
        let persistence = try GatedPersistence(counter: Self.schema)
        defer { persistence.releaseAll() }
        let store = CounterStore(schema: Self.schema, persistence: persistence)
        _ = try persistence.insert(Self.schema.entityName, [Self.schema.keyAttribute: "k", Self.schema.countAttribute: NSNumber(value: 5)])
        store.increment("k")                       // 6
        let gate = persistence.gateNextBackgroundContext()
        store.flush()                              // 6, held back
        store.resetCaches()                        // nothing unsaved is left in memory
        #expect(store.count(for: "k") == 5)        // reads disk; the 6th is in flight
        store.increment("k")                       // 6 again — should be 7
        store.flush()
        try await waitUntil("second flush lands") { try stored(persistence)["k"] == 6 }
        gate.signal()
        await settle()
        let final = try stored(persistence)["k"] ?? -1
        withKnownIssue("resetCaches forgets that a flush is in flight") {
            #expect(final == 7, "seven increments, stored \(final)")
        }
    }

    @Test("Two counter stores on one persistent store each counting once", .timeLimit(.minutes(1)))
    func twoInstances() async throws {
        let persistence = try GatedPersistence(counter: Self.schema)
        let first = CounterStore(schema: Self.schema, persistence: persistence)
        let second = CounterStore(schema: Self.schema, persistence: persistence)
        #expect(first.count(for: "k") == 0)
        #expect(second.count(for: "k") == 0)
        first.increment("k")
        second.increment("k")
        first.flush()
        try await waitUntil("first lands") { try stored(persistence)["k"] == 1 }
        second.flush()
        await settle()
        // Max-merge: two increments, stored 1. The header claims no path can lose one.
        let final = try stored(persistence)["k"]
        withKnownIssue("max-merge cannot add concurrent increments") {
            #expect(final == 2, "stored \(String(describing: final))")
        }
    }

    @Test("Counter keys with special characters round-trip", .timeLimit(.minutes(1)),
          arguments: ["it's", "100%", "a\"b", "line\nbreak", "📚:🇯🇵", "%@", ""])
    func specialKeys(key: String) async throws {
        let persistence = try GatedPersistence(counter: Self.schema)
        let store = CounterStore(schema: Self.schema, persistence: persistence)
        store.increment(key)
        store.flush()
        try await waitUntil("stored") { try stored(persistence)[key] == 1 }
        store.increment(key)
        store.flush()
        try await waitUntil("updated") { try stored(persistence)[key] == 2 }
        #expect(try persistence.rows(Self.schema.entityName).count == 1)
    }

    @Test("Counter keys containing NUL are kept apart on disk", .timeLimit(.minutes(1)))
    func nulKeys() async throws {
        let persistence = try GatedPersistence(counter: Self.schema)
        let store = CounterStore(schema: Self.schema, persistence: persistence)
        store.increment("a\u{0}b")
        store.increment("a\u{0}c")
        store.increment("a\u{0}c")
        store.flush()
        _ = try await poll { try persistence.rows(Self.schema.entityName).count == 2 }
        await settle()
        let keys = try persistence.rows(Self.schema.entityName).compactMap { $0[Self.schema.keyAttribute] as? String }
        store.resetCaches()
        let first = store.count(for: "a\u{0}b"), second = store.count(for: "a\u{0}c")
        withKnownIssue("Core Data's SQLite store truncates strings at NUL") {
            #expect(Set(keys) == ["a\u{0}b", "a\u{0}c"], "stored keys \(keys.map(\.debugDescription))")
            #expect(first == 1)
            #expect(second == 2)
        }
    }

    @Test("Prefix listing with a prefix containing multi-scalar characters")
    func prefixWithGraphemes() throws {
        let persistence = try GatedPersistence(counter: Self.schema)
        let store = CounterStore(schema: Self.schema, persistence: persistence)
        store.increment("🇯🇵:x")
        store.increment("e\u{301}:y")
        #expect(store.counts(withPrefix: "🇯🇵:") == ["x": 1])
        #expect(store.counts(withPrefix: "e\u{301}:") == ["y": 1])
    }
}

// MARK: - Failed saves

/// An entity with a mandatory attribute the store never sets, so every save
/// that inserts a record fails validation.
func entityWithMandatoryExtra(_ base: NSEntityDescription) -> NSEntityDescription {
    let mandatory = NSAttributeDescription()
    mandatory.name = "mandatoryExtra"
    mandatory.attributeType = .stringAttributeType
    mandatory.isOptional = false
    base.properties.append(mandatory)
    return base
}

@MainActor
@Suite
struct FailedSaveProbeTests {

    @Test("A counter save that keeps failing must not be retried in a tight loop", .timeLimit(.minutes(1)))
    func counterRetryLoop() async throws {
        let schema = CounterSchema()
        let persistence = try GatedPersistence(entities: [entityWithMandatoryExtra(TestPersistence.entity(schema.entityName, [
            (schema.keyAttribute, .stringAttributeType),
            (schema.countAttribute, .integer64AttributeType),
            (schema.updatedAtAttribute, .dateAttributeType),
        ]))])
        let store = CounterStore(schema: schema, persistence: persistence)
        for index in 0..<10 { store.increment("k\(index)") }   // reaches the threshold: immediate flush
        // A sane retry policy makes a handful of attempts in ten seconds;
        // the immediate re-flush at the threshold makes hundreds.
        let start = Date()
        let spun = await poll(seconds: 10) { persistence.backgroundContextsMade >= 50 }
        let attempts = persistence.backgroundContextsMade
        let elapsed = Date().timeIntervalSince(start)
        store.resetCaches()          // drop the backlog so the loop ends
        await settle(0.2)
        #expect(!spun, "\(attempts) save attempts in \(String(format: "%.2f", elapsed)) s")
        // The keys are kept for a retry (no data lost).
    }

    @Test("A history save that keeps failing must not be retried in a tight loop", .timeLimit(.minutes(1)))
    func historyRetryLoop() async throws {
        let schema = LookupHistorySchema()
        let persistence = try GatedPersistence(entities: [entityWithMandatoryExtra(TestPersistence.entity(schema.entityName, [
            (schema.sourceIDAttribute, .stringAttributeType),
            (schema.keyAttribute, .stringAttributeType),
            (schema.firstLookedUpAtAttribute, .dateAttributeType),
            (schema.lastLookedUpAtAttribute, .dateAttributeType),
            (schema.countAttribute, .integer32AttributeType),
            (schema.scopeSourceIDAttribute, .stringAttributeType),
            (schema.scopeCollectionIDAttribute, .stringAttributeType),
        ]))])
        let store = LookupHistoryStore(schema: schema, persistence: persistence)
        for index in 0..<10 { store.record(EntryReference(sourceID: "s", key: "k\(index)"), scope: nil) }
        // A sane retry policy makes a handful of attempts in ten seconds;
        // the immediate re-flush at the threshold makes hundreds.
        let start = Date()
        let spun = await poll(seconds: 10) { persistence.backgroundContextsMade >= 50 }
        let attempts = persistence.backgroundContextsMade
        let elapsed = Date().timeIntervalSince(start)
        store.resetCaches()
        await settle(0.2)
        #expect(!spun, "\(attempts) save attempts in \(String(format: "%.2f", elapsed)) s")
    }
}
