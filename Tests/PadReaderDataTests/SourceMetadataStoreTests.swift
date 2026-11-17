import Testing
import Foundation
@preconcurrency import CoreData
import PadReaderCore
@testable import PadReaderData

extension TestPersistence {

    /// A stack whose only entity is the source entity `schema` describes,
    /// plus one attribute of the app's own (`pageCount`).
    convenience init(schema: SourceMetadataSchema) throws {
        try self.init(entities: [Self.entity(schema.entityName, [
            (schema.idAttribute, .stringAttributeType),
            (schema.displayNameAttribute, .stringAttributeType),
            (schema.originalFileNameAttribute, .stringAttributeType),
            (schema.importedAtAttribute, .dateAttributeType),
            (schema.updatedAtAttribute, .dateAttributeType),
            (schema.sizeAttribute, .integer64AttributeType),
            (schema.syncStatusAttribute, .integer16AttributeType),
            ("pageCount", .integer32AttributeType),
        ])])
    }
}

@MainActor
@Suite
struct SourceMetadataStoreTests {

    /// A model that predates the framework, with its own names.
    nonisolated static let legacySchema = SourceMetadataSchema(
        entityName: "VolumeRecord",
        idAttribute: "volumeId",
        displayNameAttribute: "title",
        originalFileNameAttribute: "fileName",
        importedAtAttribute: "addedAt",
        updatedAtAttribute: "changedAt",
        sizeAttribute: "totalSizeKB",
        syncStatusAttribute: "cloudState"
    )

    nonisolated static func at(_ seconds: TimeInterval) -> Date {
        Date(timeIntervalSince1970: 1_700_000_000 + seconds)
    }

    nonisolated static let first = SourceMetadata(
        id: "aaa", displayName: "First", originalFileName: "first.bin",
        importedAt: at(0), updatedAt: at(0), sizeInKilobytes: 1200
    )
    nonisolated static let second = SourceMetadata(
        id: "bbb", displayName: "Second", originalFileName: "second.bin",
        importedAt: at(100), updatedAt: at(100), sizeInKilobytes: 5
    )

    func makeStore(
        _ schema: SourceMetadataSchema = SourceMetadataSchema()
    ) throws -> (SourceMetadataStore, TestPersistence) {
        let persistence = try TestPersistence(schema: schema)
        return (SourceMetadataStore(schema: schema, persistence: persistence), persistence)
    }

    @Test("An empty store is empty")
    func empty() throws {
        let (store, _) = try makeStore()
        #expect(store.isEmpty)
        #expect(store.all().isEmpty)
        #expect(store.metadata(for: "aaa") == nil)
        #expect(store.record(id: "aaa") == nil)
    }

    @Test("Inserted sources come back with their fields, oldest import first",
          arguments: [SourceMetadataSchema(), legacySchema])
    func insertAndRead(schema: SourceMetadataSchema) throws {
        let (store, _) = try makeStore(schema)

        #expect(store.insert(Self.second) == true)
        #expect(store.insert(Self.first) == true)

        #expect(!store.isEmpty)
        #expect(store.all() == [Self.first, Self.second])
        #expect(store.metadata(for: "bbb") == Self.second)
        #expect(store.metadata(originalFileName: "first.bin") == Self.first)
        #expect(store.metadata(originalFileName: "absent.bin") == nil)
        #expect(store.revision == 2)
    }

    @Test("Inserting an id that exists changes nothing")
    func duplicateInsert() throws {
        let (store, _) = try makeStore()
        store.insert(Self.first)
        var again = Self.first
        again.displayName = "Other"

        #expect(store.insert(again) == false)

        #expect(store.all() == [Self.first])
        #expect(store.revision == 1)
    }

    @Test("A new record keeps the model's default sync status, whatever the value passed in")
    func insertLeavesSyncStatus() throws {
        let (store, _) = try makeStore()
        var synced = Self.first
        synced.syncStatus = 1

        store.insert(synced)

        #expect(store.metadata(for: "aaa")?.syncStatus == 0)
    }

    @Test("The app's own attributes are set on insert, changed through update, and read from the record")
    func appAttributes() throws {
        let (store, _) = try makeStore()

        store.insert(Self.first) { $0.setValue(NSNumber(value: 42), forKey: "pageCount") }
        #expect((store.record(id: "aaa")?.value(forKey: "pageCount") as? NSNumber)?.intValue == 42)

        let before = store.revision
        #expect(store.update(id: "aaa", notifying: false) { $0.setValue(NSNumber(value: 43), forKey: "pageCount") })
        #expect(store.revision == before)
        #expect((store.records().first?.value(forKey: "pageCount") as? NSNumber)?.intValue == 43)

        // Every update stamps the record.
        let stamped = try #require(store.metadata(for: "aaa")?.updatedAt)
        #expect(stamped > Self.first.updatedAt)

        #expect(store.update(id: "aaa") { _ in })
        #expect(store.revision == before + 1)
        #expect(store.update(id: "absent") { _ in } == false)
    }

    @Test("Renaming changes the name and the update time, nothing else", arguments: [SourceMetadataSchema(), legacySchema])
    func rename(schema: SourceMetadataSchema) throws {
        let (store, _) = try makeStore(schema)
        store.insert(Self.first)

        store.rename(id: "aaa", to: "Renamed")

        let renamed = try #require(store.metadata(for: "aaa"))
        #expect(renamed.displayName == "Renamed")
        #expect(renamed.updatedAt > Self.first.updatedAt)
        #expect(renamed.importedAt == Self.first.importedAt)
        #expect(renamed.originalFileName == Self.first.originalFileName)
        #expect(renamed.sizeInKilobytes == Self.first.sizeInKilobytes)
        #expect(store.revision == 2)
    }

    @Test("Removing a source deletes its record; removing it again is harmless")
    func remove() throws {
        let (store, persistence) = try makeStore()
        store.insert(Self.first)
        store.insert(Self.second)

        store.remove(id: "aaa")
        store.remove(id: "aaa")

        #expect(store.all() == [Self.second])
        #expect(try persistence.storedRecords(store.schema.entityName).count == 1)
        #expect(store.revision == 3)
    }

    @Test("Downloads are tracked in memory and announce themselves")
    func downloads() throws {
        let (store, persistence) = try makeStore()
        store.insert(Self.first)

        store.markDownloading("aaa")
        #expect(store.downloadingIDs == ["aaa"])
        #expect(store.revision == 2)
        // Nothing about it is stored.
        #expect(store.metadata(for: "aaa") == Self.first)
        #expect(try persistence.storedRecords(store.schema.entityName).count == 1)

        store.clearDownloading("aaa")
        #expect(store.downloadingIDs.isEmpty)
        #expect(store.revision == 3)

        store.markDownloading("bbb")
        store.resetCaches()
        #expect(store.downloadingIDs.isEmpty)
    }

    @Test("A remote change bumps the revision once, after a short quiet period", .timeLimit(.minutes(1)))
    func remoteChange() async throws {
        let (store, persistence) = try makeStore()

        persistence.remoteChangeSubject.send()
        persistence.remoteChangeSubject.send()
        #expect(store.revision == 0)

        try await waitUntil("the remote change is announced") { store.revision != 0 }
        #expect(store.revision == 1)
    }

    @Test("Looking a file name up returns the very record that has it, even when ids are duplicated")
    func recordByFileName() throws {
        let (store, persistence) = try makeStore()
        let schema = store.schema
        // Two records with one id, as sync can leave them, under different file names.
        for (file, name) in [("one.bin", "One"), ("two.bin", "Two")] {
            try persistence.insert(schema.entityName, [
                schema.idAttribute: "dup", schema.displayNameAttribute: name,
                schema.originalFileNameAttribute: file, schema.importedAtAttribute: Self.at(0),
            ])
        }

        #expect(store.metadata(originalFileName: "two.bin")?.displayName == "Two")
        #expect(store.record(originalFileName: "one.bin")?.value(forKey: schema.displayNameAttribute) as? String == "One")
        #expect(store.record(originalFileName: "absent.bin") == nil)
    }

    @Test("Sources added behind the store's back are read")
    func externalRecords() throws {
        let (store, persistence) = try makeStore()
        let schema = store.schema
        try persistence.insert(schema.entityName, [
            schema.idAttribute: "ccc", schema.displayNameAttribute: "Synced",
            schema.originalFileNameAttribute: "synced.bin", schema.importedAtAttribute: Self.at(5),
            schema.updatedAtAttribute: Self.at(6), schema.sizeAttribute: NSNumber(value: 9),
            schema.syncStatusAttribute: NSNumber(value: 1),
        ])

        #expect(store.all() == [SourceMetadata(
            id: "ccc", displayName: "Synced", originalFileName: "synced.bin",
            importedAt: Self.at(5), updatedAt: Self.at(6), sizeInKilobytes: 9, syncStatus: 1
        )])
    }
}
