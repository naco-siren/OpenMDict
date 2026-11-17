import Testing
import Foundation
@preconcurrency import CoreData
import PadReaderCore
@testable import PadReaderData

extension TestPersistence {

    /// A stack with the collection and member entities `schema` describes.
    convenience init(schema: CollectionSchema) throws {
        try self.init(entities: [
            Self.entity(schema.collectionEntityName, [
                (schema.idAttribute, .stringAttributeType),
                (schema.nameAttribute, .stringAttributeType),
                (schema.isDefaultAttribute, .booleanAttributeType),
                (schema.sortOrderAttribute, .integer32AttributeType),
                (schema.createdAtAttribute, .dateAttributeType),
                (schema.modifiedAtAttribute, .dateAttributeType),
            ]),
            Self.entity(schema.memberEntityName, [
                (schema.memberCollectionIDAttribute, .stringAttributeType),
                (schema.memberSourceIDAttribute, .stringAttributeType),
                (schema.memberSortOrderAttribute, .integer32AttributeType),
            ]),
        ])
    }

    /// (collection id, source id, sort order) of every stored member, ordered.
    func storedMembers(schema: CollectionSchema) throws -> [String] {
        let context = container.newBackgroundContext()
        return try context.performAndWait {
            try context.fetch(NSFetchRequest<NSManagedObject>(entityName: schema.memberEntityName))
                .map { record in
                    let collection = record.value(forKey: schema.memberCollectionIDAttribute) as? String ?? "?"
                    let source = record.value(forKey: schema.memberSourceIDAttribute) as? String ?? "?"
                    let order = (record.value(forKey: schema.memberSortOrderAttribute) as? NSNumber)?.intValue ?? -1
                    return "\(collection)/\(order)/\(source)"
                }
                .sorted()
        }
    }

    /// Object ids of the stored collection records, keyed by collection id.
    func storedCollectionObjectIDs(schema: CollectionSchema) throws -> [String: NSManagedObjectID] {
        let context = container.newBackgroundContext()
        return try context.performAndWait {
            var result: [String: NSManagedObjectID] = [:]
            for record in try context.fetch(NSFetchRequest<NSManagedObject>(entityName: schema.collectionEntityName)) {
                result[record.value(forKey: schema.idAttribute) as? String ?? "?"] = record.objectID
            }
            return result
        }
    }
}

@MainActor
@Suite
struct CollectionStoreTests {

    /// A model that predates the framework, with its own names.
    nonisolated static let legacySchema = CollectionSchema(
        collectionEntityName: "ShelfRecord",
        idAttribute: "shelfId",
        nameAttribute: "title",
        isDefaultAttribute: "isBuiltIn",
        sortOrderAttribute: "position",
        createdAtAttribute: "madeAt",
        modifiedAtAttribute: "changedAt",
        memberEntityName: "ShelfItemRecord",
        memberCollectionIDAttribute: "shelfId",
        memberSourceIDAttribute: "itemId",
        memberSortOrderAttribute: "position"
    )

    nonisolated static func at(_ seconds: TimeInterval) -> Date {
        Date(timeIntervalSince1970: 1_700_000_000 + seconds)
    }

    nonisolated static let everything = SourceCollection(
        id: "all", name: "Everything", isDefault: true, sourceIDs: ["a", "b", "c"],
        createdAt: at(0), modifiedAt: at(0)
    )
    nonisolated static let favourites = SourceCollection(
        id: "fav", name: "Favourites", sourceIDs: ["c", "a"], createdAt: at(10), modifiedAt: at(10)
    )

    func makeStore(_ schema: CollectionSchema = CollectionSchema()) throws -> (CollectionStore, TestPersistence) {
        let persistence = try TestPersistence(schema: schema)
        return (CollectionStore(schema: schema, persistence: persistence), persistence)
    }

    // MARK: - First save

    @Test("An empty store loads as no collections")
    func emptyLoad() throws {
        let (store, _) = try makeStore()
        #expect(store.load().isEmpty)
    }

    @Test("Inserting into an empty table is refused unless it is the first-launch setup")
    func bootstrapGuard() throws {
        let (store, _) = try makeStore()

        #expect(store.save([Self.everything]) == false)
        #expect(store.load().isEmpty)

        #expect(store.save([Self.everything], allowBootstrapInsert: true) == true)
        #expect(store.load().map(\.id) == ["all"])
    }

    @Test("Saving nothing into an empty table succeeds and stores nothing")
    func saveNothing() throws {
        let (store, _) = try makeStore()
        #expect(store.save([]) == true)
        #expect(store.load().isEmpty)
    }

    @Test("Collections and their members come back as saved, in order",
          arguments: [CollectionSchema(), legacySchema])
    func roundTrip(schema: CollectionSchema) throws {
        let (store, _) = try makeStore(schema)

        store.save([Self.everything, Self.favourites], allowBootstrapInsert: true)

        #expect(store.load() == [Self.everything, Self.favourites])
    }

    // MARK: - Later saves

    @Test("A later save renames, reorders and re-members in place, keeping each record",
          arguments: [CollectionSchema(), legacySchema])
    func updateInPlace(schema: CollectionSchema) throws {
        let (store, persistence) = try makeStore(schema)
        store.save([Self.everything, Self.favourites], allowBootstrapInsert: true)
        let idsBefore = try persistence.storedCollectionObjectIDs(schema: schema)

        var favourites = Self.favourites
        favourites.name = "Starred"
        favourites.sourceIDs = ["a", "b", "c"]
        favourites.modifiedAt = Self.at(99)
        // A later save must not rewrite when the collection was created.
        favourites.createdAt = Self.at(12345)
        #expect(store.save([favourites, Self.everything]) == true)

        let loaded = store.load()
        #expect(loaded.map(\.id) == ["fav", "all"])
        #expect(loaded[0].name == "Starred")
        #expect(loaded[0].sourceIDs == ["a", "b", "c"])
        #expect(loaded[0].modifiedAt == Self.at(99))
        #expect(loaded[0].createdAt == Self.at(10))
        #expect(loaded[1] == Self.everything)

        // Same records as before: nothing was deleted and re-created.
        #expect(try persistence.storedCollectionObjectIDs(schema: schema) == idsBefore)
        #expect(try persistence.storedMembers(schema: schema) == [
            "all/0/a", "all/1/b", "all/2/c",
            "fav/0/a", "fav/1/b", "fav/2/c",
        ])
    }

    @Test("A collection that is no longer listed is deleted with its members")
    func deletion() throws {
        let (store, persistence) = try makeStore()
        store.save([Self.everything, Self.favourites], allowBootstrapInsert: true)

        #expect(store.save([Self.everything]) == true)

        #expect(store.load() == [Self.everything])
        #expect(try persistence.storedMembers(schema: store.schema) == ["all/0/a", "all/1/b", "all/2/c"])
    }

    @Test("Saving an empty list deletes every collection")
    func deleteAll() throws {
        let (store, persistence) = try makeStore()
        store.save([Self.everything, Self.favourites], allowBootstrapInsert: true)

        #expect(store.save([]) == true)

        #expect(store.load().isEmpty)
        #expect(try persistence.storedMembers(schema: store.schema).isEmpty)
    }

    @Test("Saving what is already stored succeeds and changes nothing")
    func idempotent() throws {
        let (store, persistence) = try makeStore()
        store.save([Self.everything, Self.favourites], allowBootstrapInsert: true)
        let membersBefore = try persistence.storedMembers(schema: store.schema)

        #expect(store.save([Self.everything, Self.favourites]) == true)

        #expect(store.load() == [Self.everything, Self.favourites])
        #expect(try persistence.storedMembers(schema: store.schema) == membersBefore)
    }

    // MARK: - Sources that are not loaded on this device

    @Test("A stored member whose source is known but not loaded here is kept in place")
    func preservesUnloadedMember() throws {
        let (store, _) = try makeStore()
        store.save([Self.everything], allowBootstrapInsert: true)       // a, b, c

        // This device only has a and c loaded; b is known but still downloading.
        var seenHere = Self.everything
        seenHere.sourceIDs = ["a", "c"]
        store.save([seenHere], preserving: ["b"])

        #expect(store.load().first?.sourceIDs == ["a", "b", "c"])
    }

    @Test("Without the preserve list the same save removes the member")
    func dropsMemberWithoutPreserve() throws {
        let (store, _) = try makeStore()
        store.save([Self.everything], allowBootstrapInsert: true)

        var seenHere = Self.everything
        seenHere.sourceIDs = ["a", "c"]
        store.save([seenHere])

        #expect(store.load().first?.sourceIDs == ["a", "c"])
    }

    // MARK: - Duplicates left by sync

    @Test("Duplicate collection and member records do not break loading or saving")
    func duplicates() throws {
        let (store, persistence) = try makeStore()
        let schema = store.schema
        for _ in 0..<2 {
            try persistence.insert(schema.collectionEntityName, [
                schema.idAttribute: "all", schema.nameAttribute: "Everything",
                schema.isDefaultAttribute: NSNumber(value: true), schema.sortOrderAttribute: NSNumber(value: 0),
            ])
            try persistence.insert(schema.memberEntityName, [
                schema.memberCollectionIDAttribute: "all", schema.memberSourceIDAttribute: "a",
                schema.memberSortOrderAttribute: NSNumber(value: 0),
            ])
        }

        #expect(store.load().map(\.id) == ["all", "all"])

        var everything = Self.everything
        everything.sourceIDs = ["a", "b"]
        #expect(store.save([everything]) == true)

        // The duplicates are left for the app's de-duplication to merge;
        // the new member was added once.
        #expect(try persistence.storedMembers(schema: schema) == ["all/0/a", "all/0/a", "all/1/b"])
    }
}
