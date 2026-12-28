import Testing
import Combine
import Foundation
@preconcurrency import CoreData
import PadReaderCore
@testable import PadReaderData

// MARK: - Helpers

enum CollectionProbe {

    static let schema = CollectionSchema()

    static func at(_ seconds: TimeInterval) -> Date {
        Date(timeIntervalSince1970: 1_700_000_000 + seconds)
    }

    /// The collection and member entities, plus an app attribute `color` on
    /// the collection entity; attributes in `mandatory` are non-optional
    /// without a default.
    static func entities(mandatory: Set<String> = []) -> [NSEntityDescription] {
        let collection = TestPersistence.entity(schema.collectionEntityName, [
            (schema.idAttribute, .stringAttributeType),
            (schema.nameAttribute, .stringAttributeType),
            (schema.isDefaultAttribute, .booleanAttributeType),
            (schema.sortOrderAttribute, .integer32AttributeType),
            (schema.createdAtAttribute, .dateAttributeType),
            (schema.modifiedAtAttribute, .dateAttributeType),
            ("color", .stringAttributeType),
        ])
        let member = TestPersistence.entity(schema.memberEntityName, [
            (schema.memberCollectionIDAttribute, .stringAttributeType),
            (schema.memberSourceIDAttribute, .stringAttributeType),
            (schema.memberSortOrderAttribute, .integer32AttributeType),
        ])
        for name in mandatory {
            collection.attributesByName[name]?.isOptional = false
        }
        return [collection, member]
    }

    @MainActor
    static func make(mandatory: Set<String> = []) throws -> (CollectionStore, TestPersistence) {
        let persistence = try TestPersistence(entities: entities(mandatory: mandatory))
        return (CollectionStore(persistence: persistence), persistence)
    }

    @MainActor
    static func seedCollection(_ persistence: TestPersistence, id: String, name: String, order: Int) throws {
        try persistence.insert(schema.collectionEntityName, [
            schema.idAttribute: id, schema.nameAttribute: name,
            schema.isDefaultAttribute: NSNumber(value: false), schema.sortOrderAttribute: NSNumber(value: order),
        ])
    }

    @MainActor
    static func seedMember(_ persistence: TestPersistence, collection: String, source: String, order: Int) throws {
        try persistence.insert(schema.memberEntityName, [
            schema.memberCollectionIDAttribute: collection, schema.memberSourceIDAttribute: source,
            schema.memberSortOrderAttribute: NSNumber(value: order),
        ])
    }

    @MainActor
    static func storedCollectionCount(_ persistence: TestPersistence) throws -> Int {
        try persistence.storedRecords(schema.collectionEntityName).count
    }
}

// MARK: - Duplicates

@MainActor
@Suite
struct CollectionDuplicateProbeTests {

    @Test("A source listed twice in one collection can be reduced to once by a later save")
    func incomingDuplicateMembers() throws {
        let (store, persistence) = try CollectionProbe.make()
        store.save([SourceCollection(id: "c", name: "C", sourceIDs: ["a", "a", "b"])], allowBootstrapInsert: true)
        let afterFirst = try persistence.storedMembers(schema: CollectionProbe.schema)

        store.save([SourceCollection(id: "c", name: "C", sourceIDs: ["a", "b"])])

        #expect(store.load().first?.sourceIDs == ["a", "b"],
                "first save stored \(afterFirst); the duplicate can never be removed by saving")
        #expect(try persistence.storedMembers(schema: CollectionProbe.schema).count == 2)
    }

    @Test("Reordering a collection whose member sync duplicated keeps the user's order")
    func syncDuplicateMemberStaleOrder() throws {
        let (store, persistence) = try CollectionProbe.make()
        try CollectionProbe.seedCollection(persistence, id: "c", name: "C", order: 0)
        try CollectionProbe.seedMember(persistence, collection: "c", source: "a", order: 0)
        try CollectionProbe.seedMember(persistence, collection: "c", source: "b", order: 1)
        try CollectionProbe.seedMember(persistence, collection: "c", source: "c", order: 2)
        try CollectionProbe.seedMember(persistence, collection: "c", source: "a", order: 0)   // sync twin

        #expect(store.save([SourceCollection(id: "c", name: "C", sourceIDs: ["b", "c", "a"])]))

        let stored = try persistence.storedMembers(schema: CollectionProbe.schema)
        let loaded = store.load().first?.sourceIDs ?? []
        // The twin is "left for de-duplication" but keeps its stale position
        // 0, tied with b: the loaded order may put "a" first again.
        withKnownIssue("only the first duplicate is renumbered; the twin keeps its old position") {
            #expect(stored == ["c/0/b", "c/1/c", "c/2/a", "c/2/a"], "stored \(stored), loaded \(loaded)")
        }
    }

    @Test("The same collection listed twice in one save is stored once")
    func incomingDuplicateCollections() throws {
        let (store, persistence) = try CollectionProbe.make()
        let c = SourceCollection(id: "c", name: "C", sourceIDs: ["a"])

        #expect(store.save([c, c], allowBootstrapInsert: true))

        let count = try CollectionProbe.storedCollectionCount(persistence)
        let members = try persistence.storedMembers(schema: CollectionProbe.schema)
        withKnownIssue("save does not reject or merge repeated ids: two records and two members are inserted") {
            #expect(count == 1, "stored \(count) collection records, members \(members)")
        }
    }

    @Test("A collection that sync duplicated is renamed on one copy only")
    func syncDuplicateCollectionRename() throws {
        let (store, persistence) = try CollectionProbe.make()
        try CollectionProbe.seedCollection(persistence, id: "c", name: "Old", order: 0)
        try CollectionProbe.seedCollection(persistence, id: "c", name: "Old", order: 0)

        #expect(store.save([SourceCollection(id: "c", name: "New")]))

        // Documented: duplicates are left for the app's de-duplication.
        #expect(Set(store.load().map(\.name)) == ["New", "Old"])
    }
}

// MARK: - Failing saves and unrelated changes

@MainActor
@Suite
struct CollectionFailingSaveProbeTests {

    @Test("A save that fails leaves no unsaved state behind for load() to report")
    func failedSaveLeavesContextDirty() throws {
        // The app's model has a mandatory attribute the store never sets.
        let (store, persistence) = try CollectionProbe.make(mandatory: ["color"])

        let saved = store.save([SourceCollection(id: "c", name: "C", sourceIDs: ["a"])], allowBootstrapInsert: true)

        #expect(saved == false)
        #expect(try CollectionProbe.storedCollectionCount(persistence) == 0)
        #expect(persistence.viewContext.hasChanges == false, "the failed inserts are left pending in the view context")
        #expect(store.load().isEmpty, "load() reports the collection that failed to save: \(store.load().map(\.id))")
    }

    @Test("Saving collections also saves unrelated pending edits on the view context")
    func unrelatedPendingEditsAreSaved() throws {
        let (store, persistence) = try CollectionProbe.make()
        let c = SourceCollection(id: "c", name: "C", sourceIDs: ["a"])
        store.save([c], allowBootstrapInsert: true)

        // Something else in the app edits a record without saving.
        let record = try #require(try persistence.viewContext.fetch(
            NSFetchRequest<NSManagedObject>(entityName: CollectionProbe.schema.collectionEntityName)).first)
        record.setValue("blue", forKey: "color")

        #expect(store.save([c]))   // nothing about collections changed

        let colors = try persistence.storedValues(CollectionProbe.schema.collectionEntityName, "color", as: String.self)
        #expect(colors == ["blue"])
    }

    @Test("Saving what is already stored reports no updated records to did-save observers")
    func idempotentSaveDoesNotWrite() throws {
        let (store, persistence) = try CollectionProbe.make()
        let collections = [
            SourceCollection(id: "all", name: "All", isDefault: true, sourceIDs: ["a", "b", "c"],
                             createdAt: CollectionProbe.at(0), modifiedAt: CollectionProbe.at(0)),
            SourceCollection(id: "fav", name: "Fav", sourceIDs: ["c"]),
        ]
        store.save(collections, allowBootstrapInsert: true)

        final class Box: @unchecked Sendable { var saves = 0; var updated = 0 }
        let box = Box()
        let token = NotificationCenter.default.addObserver(
            forName: .NSManagedObjectContextDidSave, object: persistence.viewContext, queue: nil
        ) { note in
            box.saves += 1
            box.updated += (note.userInfo?[NSUpdatedObjectsKey] as? Set<NSManagedObject>)?.count ?? 0
        }
        defer { NotificationCenter.default.removeObserver(token) }

        #expect(store.save(collections))

        // Nothing reaches persistent history (see CollectionHistoryProbeTests),
        // but every did-save observer is told that every record was updated.
        withKnownIssue("save re-sets equal values, so each record is reported as updated") {
            #expect(box.updated == 0, "an unchanged save reported \(box.updated) updated records in \(box.saves) saves")
        }
        #expect(persistence.viewContext.hasChanges == false)
    }
}

// MARK: - Ordering

@MainActor
@Suite
struct CollectionOrderingProbeTests {

    @Test("Sort orders stay contiguous after deletions")
    func sortOrderAfterDeletion() throws {
        let (store, persistence) = try CollectionProbe.make()
        store.save([
            SourceCollection(id: "x", name: "X", sourceIDs: ["1", "2", "3"]),
            SourceCollection(id: "y", name: "Y"),
            SourceCollection(id: "z", name: "Z"),
        ], allowBootstrapInsert: true)

        store.save([
            SourceCollection(id: "x", name: "X", sourceIDs: ["1", "3"]),
            SourceCollection(id: "z", name: "Z"),
        ])

        let orders = try persistence.storedValues(CollectionProbe.schema.collectionEntityName,
                                                  CollectionProbe.schema.sortOrderAttribute, as: NSNumber.self)
            .map(\.intValue).sorted()
        #expect(orders == [0, 1])
        #expect(try persistence.storedMembers(schema: CollectionProbe.schema) == ["x/0/1", "x/1/3"])
        #expect(store.load().map(\.id) == ["x", "z"])
    }

    @Test("Reversing a large collection keeps every member record and the new order", .timeLimit(.minutes(1)))
    func largeReorder() throws {
        let (store, persistence) = try CollectionProbe.make()
        let ids = (0..<2000).map { "src-\($0)" }
        store.save([SourceCollection(id: "big", name: "Big", sourceIDs: ids)], allowBootstrapInsert: true)
        let objectIDsBefore = Set(try persistence.storedRecords(CollectionProbe.schema.memberEntityName).map(\.objectID))

        #expect(store.save([SourceCollection(id: "big", name: "Big", sourceIDs: ids.reversed())]))

        #expect(store.load().first?.sourceIDs == ids.reversed())
        let objectIDsAfter = Set(try persistence.storedRecords(CollectionProbe.schema.memberEntityName).map(\.objectID))
        #expect(objectIDsAfter == objectIDsBefore)
    }

    @Test("Special-character ids round-trip as collection and member ids",
          arguments: ["it's", "100%", "%@", "a\"b", "line\nbreak", "emoji 📚", "", String(repeating: "长", count: 3000)])
    func specialIDs(value: String) throws {
        let (store, _) = try CollectionProbe.make()
        let c = SourceCollection(id: value, name: value, sourceIDs: [value, value + "2"])
        #expect(store.save([c], allowBootstrapInsert: true))
        #expect(store.load() == [c])
        #expect(store.save([c]))
        #expect(store.load() == [c])
    }

    @Test("A collection whose id equals one of its member ids is unaffected")
    func collectionIDSharedWithMemberID() throws {
        let (store, _) = try CollectionProbe.make()
        let c = SourceCollection(id: "a", name: "A", sourceIDs: ["a", "b"])
        let d = SourceCollection(id: "b", name: "B", sourceIDs: ["a"])
        store.save([c, d], allowBootstrapInsert: true)
        store.save([d, c])
        #expect(store.load() == [d, c])
    }
}

// MARK: - Preserving and guard

@MainActor
@Suite
struct CollectionPreserveGuardProbeTests {

    @Test("A preserved id that is also incoming is stored once, where the incoming list puts it")
    func preservedAndIncoming() throws {
        let (store, _) = try CollectionProbe.make()
        store.save([SourceCollection(id: "c", name: "C", sourceIDs: ["a", "n", "b"])], allowBootstrapInsert: true)
        store.save([SourceCollection(id: "c", name: "C", sourceIDs: ["n", "b", "a"])], preserving: ["n"])
        #expect(store.load().first?.sourceIDs == ["n", "b", "a"])
    }

    @Test("A preserved id is not copied into a collection that never had it")
    func preservedOfAnotherCollection() throws {
        let (store, _) = try CollectionProbe.make()
        store.save([
            SourceCollection(id: "c", name: "C", sourceIDs: ["a", "n"]),
            SourceCollection(id: "d", name: "D", sourceIDs: ["a"]),
        ], allowBootstrapInsert: true)
        store.save([
            SourceCollection(id: "c", name: "C", sourceIDs: ["a"]),
            SourceCollection(id: "d", name: "D", sourceIDs: ["a"]),
        ], preserving: ["n"])
        #expect(store.load().map(\.sourceIDs) == [["a", "n"], ["a"]])
    }

    @Test("Deleting a collection deletes its preserved members too")
    func deletingCollectionDropsPreserved() throws {
        let (store, persistence) = try CollectionProbe.make()
        store.save([
            SourceCollection(id: "c", name: "C", sourceIDs: ["a", "n"]),
            SourceCollection(id: "d", name: "D"),
        ], allowBootstrapInsert: true)
        store.save([SourceCollection(id: "d", name: "D")], preserving: ["n"])
        #expect(try persistence.storedMembers(schema: CollectionProbe.schema).isEmpty)
    }

    @Test("The empty-table guard in each combination")
    func guardCombinations() throws {
        let c = SourceCollection(id: "c", name: "C", sourceIDs: ["a"])

        let (s1, p1) = try CollectionProbe.make()
        #expect(s1.save([]) == true)
        #expect(s1.save([], allowBootstrapInsert: true) == true)
        #expect(s1.save([c]) == false)
        #expect(try p1.storedMembers(schema: CollectionProbe.schema).isEmpty)
        #expect(p1.viewContext.hasChanges == false)

        // Members left behind while the collection table is empty (a purge in
        // progress) are not touched by a refused save.
        let (s2, p2) = try CollectionProbe.make()
        try CollectionProbe.seedMember(p2, collection: "c", source: "a", order: 0)
        #expect(s2.save([c]) == false)
        #expect(try p2.storedMembers(schema: CollectionProbe.schema) == ["c/0/a"])

        // A table that is only partly re-imported is not empty: the missing
        // collection is inserted as a new record.
        let (s3, p3) = try CollectionProbe.make()
        try CollectionProbe.seedCollection(p3, id: "c", name: "C", order: 0)
        #expect(s3.save([c, SourceCollection(id: "d", name: "D")]) == true)
        #expect(try CollectionProbe.storedCollectionCount(p3) == 2)
    }

    @Test("Members whose collection record is gone are cleaned up by a save")
    func orphanMembers() throws {
        let (store, persistence) = try CollectionProbe.make()
        store.save([SourceCollection(id: "c", name: "C", sourceIDs: ["a"])], allowBootstrapInsert: true)
        try CollectionProbe.seedMember(persistence, collection: "gone", source: "x", order: 0)

        #expect(store.save([]))

        let members = try persistence.storedMembers(schema: CollectionProbe.schema)
        withKnownIssue("save only deletes members of stored collections; orphans stay forever") {
            #expect(members.isEmpty, "left \(members)")
        }
    }

    @Test("Orphan members are adopted when a collection with their id is created")
    func orphanAdoption() throws {
        let (store, persistence) = try CollectionProbe.make()
        store.save([SourceCollection(id: "c", name: "C")], allowBootstrapInsert: true)
        try CollectionProbe.seedMember(persistence, collection: "d", source: "x", order: 0)

        store.save([SourceCollection(id: "c", name: "C"), SourceCollection(id: "d", name: "D", sourceIDs: ["y"])],
                   preserving: ["x"])

        // The orphan counts as a stored member of the new collection.
        #expect(store.load().last?.sourceIDs == ["x", "y"])
    }

    @Test("Two stores on one persistent store: the later full-state save wins")
    func twoStores() throws {
        let (first, persistence) = try CollectionProbe.make()
        let second = CollectionStore(persistence: persistence)
        first.save([SourceCollection(id: "c", name: "C", sourceIDs: ["a"])], allowBootstrapInsert: true)

        first.save([SourceCollection(id: "c", name: "C", sourceIDs: ["a", "b"])])
        second.save([SourceCollection(id: "c", name: "C", sourceIDs: ["a"])])

        #expect(first.load().first?.sourceIDs == ["a"])
    }

    @Test("A nil modifiedAt in a later save clears the stored one; a nil createdAt is never back-filled")
    func optionalDates() throws {
        let (store, _) = try CollectionProbe.make()
        store.save([SourceCollection(id: "c", name: "C", modifiedAt: CollectionProbe.at(5))], allowBootstrapInsert: true)
        store.save([SourceCollection(id: "c", name: "C", createdAt: CollectionProbe.at(1), modifiedAt: nil)])
        let loaded = try #require(store.load().first)
        #expect(loaded.modifiedAt == nil)
        #expect(loaded.createdAt == nil)
    }
}

// MARK: - Persistent history (what CloudKit mirroring exports)

/// A stack with persistent history tracking on, as a CloudKit-mirrored
/// store has.
@MainActor
final class HistoryPersistence: PersistenceProviding {
    let container: NSPersistentContainer
    init(entities: [NSEntityDescription]) throws {
        let model = NSManagedObjectModel()
        model.entities = entities
        container = NSPersistentContainer(name: "PadReaderHistoryProbe", managedObjectModel: model)
        let description = NSPersistentStoreDescription(url: URL(fileURLWithPath: "/dev/null"))
        description.shouldAddStoreAsynchronously = false
        description.setOption(true as NSNumber, forKey: NSPersistentHistoryTrackingKey)
        container.persistentStoreDescriptions = [description]
        var loadError: (any Error)?
        container.loadPersistentStores { _, error in loadError = error }
        if let loadError { throw loadError }
    }
    var viewContext: NSManagedObjectContext { container.viewContext }
    func newBackgroundContext() -> NSManagedObjectContext { container.newBackgroundContext() }
    var remoteChanges: AnyPublisher<Void, Never> { Empty().eraseToAnyPublisher() }

    /// Number of history changes recorded so far.
    func historyChangeCount() throws -> Int {
        let context = container.newBackgroundContext()
        return try context.performAndWait {
            let request = NSPersistentHistoryChangeRequest.fetchHistory(after: Date.distantPast)
            request.resultType = .transactionsAndChanges
            let result = try context.execute(request) as? NSPersistentHistoryResult
            let transactions = result?.result as? [NSPersistentHistoryTransaction] ?? []
            return transactions.reduce(0) { $0 + ($1.changes?.count ?? 0) }
        }
    }
}

@MainActor
@Suite
struct CollectionHistoryProbeTests {

    @Test("Saving what is already stored records no history changes (nothing for CloudKit to export)")
    func idempotentSaveRecordsNoHistory() throws {
        let persistence = try HistoryPersistence(entities: CollectionProbe.entities())
        let store = CollectionStore(persistence: persistence)
        let collections = [
            SourceCollection(id: "all", name: "All", isDefault: true, sourceIDs: ["a", "b", "c"],
                             createdAt: CollectionProbe.at(0), modifiedAt: CollectionProbe.at(0)),
            SourceCollection(id: "fav", name: "Fav", sourceIDs: ["c"]),
        ]
        store.save(collections, allowBootstrapInsert: true)
        let before = try persistence.historyChangeCount()

        #expect(store.save(collections))

        let after = try persistence.historyChangeCount()
        #expect(after == before, "an unchanged save recorded \(after - before) history changes")
    }

    @Test("Moving one member records changes only for the members whose position changed")
    func moveRecordsMinimalHistory() throws {
        let persistence = try HistoryPersistence(entities: CollectionProbe.entities())
        let store = CollectionStore(persistence: persistence)
        let ids = (0..<20).map { "s\($0)" }
        store.save([SourceCollection(id: "c", name: "C", sourceIDs: ids)], allowBootstrapInsert: true)
        let before = try persistence.historyChangeCount()

        // Swap the last two members.
        var moved = ids
        moved.swapAt(18, 19)
        #expect(store.save([SourceCollection(id: "c", name: "C", sourceIDs: moved)]))

        let after = try persistence.historyChangeCount()
        #expect(after - before == 2, "a two-member swap recorded \(after - before) history changes")
    }
}
