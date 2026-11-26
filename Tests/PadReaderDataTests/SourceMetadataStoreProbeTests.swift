import Testing
import Combine
import Foundation
@preconcurrency import CoreData
import PadReaderCore
@testable import PadReaderData

// MARK: - Helpers

enum SourceProbe {

    static let schema = SourceMetadataSchema()

    static func at(_ seconds: TimeInterval) -> Date {
        Date(timeIntervalSince1970: 1_700_000_000 + seconds)
    }

    static func source(_ id: String, file: String? = nil, imported: TimeInterval = 0) -> SourceMetadata {
        SourceMetadata(
            id: id, displayName: "Name of \(id)", originalFileName: file ?? "\(id).bin",
            importedAt: at(imported), updatedAt: at(imported), sizeInKilobytes: 7
        )
    }

    /// The source entity of `schema` plus the app's own `pageCount`;
    /// attributes named in `mandatory` are non-optional without a default.
    static func entity(_ schema: SourceMetadataSchema = schema, mandatory: Set<String> = []) -> NSEntityDescription {
        let entity = TestPersistence.entity(schema.entityName, [
            (schema.idAttribute, .stringAttributeType),
            (schema.displayNameAttribute, .stringAttributeType),
            (schema.originalFileNameAttribute, .stringAttributeType),
            (schema.importedAtAttribute, .dateAttributeType),
            (schema.updatedAtAttribute, .dateAttributeType),
            (schema.sizeAttribute, .integer64AttributeType),
            (schema.syncStatusAttribute, .integer16AttributeType),
            ("pageCount", .integer32AttributeType),
        ])
        for name in mandatory {
            entity.attributesByName[name]?.isOptional = false
        }
        return entity
    }

    @MainActor
    static func storedIDs(_ persistence: TestPersistence) throws -> [String] {
        try persistence.storedValues(schema.entityName, schema.idAttribute, as: String.self).sorted()
    }
}

// MARK: - Failing saves

@MainActor
@Suite
struct SourceMetadataFailingSaveProbeTests {

    /// The app's model has a mandatory attribute that the caller forgot to
    /// set in `configure`: the view context's save fails.
    func makePoisonable() throws -> (SourceMetadataStore, TestPersistence) {
        let persistence = try TestPersistence(entities: [SourceProbe.entity(mandatory: ["pageCount"])])
        return (SourceMetadataStore(persistence: persistence), persistence)
    }

    @Test("An insert whose save fails reports failure and leaves nothing behind")
    func failedInsertIsReported() throws {
        let (store, persistence) = try makePoisonable()

        let inserted = store.insert(SourceProbe.source("aaa"))          // no pageCount: save fails

        #expect(try SourceProbe.storedIDs(persistence).isEmpty)       // nothing reached the store
        #expect(inserted == false, "insert returned true although nothing was saved")
        #expect(store.revision == 0, "revision was bumped for a write that did not happen")
        #expect(store.record(id: "aaa") == nil, "the unsaved record is served to readers as if stored")
        #expect(store.all().isEmpty)
        #expect(persistence.viewContext.hasChanges == false, "the invalid insert is left pending in the view context")
    }

    @Test("A failed insert must not make later, valid writes fail")
    func failedInsertPoisonsLaterWrites() throws {
        let (store, persistence) = try makePoisonable()
        store.insert(SourceProbe.source("aaa"))                        // fails, left pending

        let ok = store.insert(SourceProbe.source("bbb", imported: 1)) {
            $0.setValue(NSNumber(value: 10), forKey: "pageCount")
        }
        #expect(ok)
        store.rename(id: "bbb", to: "Renamed")

        #expect(try SourceProbe.storedIDs(persistence) == ["bbb"],
                "a valid insert was not persisted: the earlier invalid record makes every save fail")
    }

    @Test("A failed insert of a source must not break saving collections on the same context")
    func failedInsertBreaksOtherStores() throws {
        let collectionSchema = CollectionSchema()
        let persistence = try TestPersistence(entities: [
            SourceProbe.entity(mandatory: ["pageCount"]),
            TestPersistence.entity(collectionSchema.collectionEntityName, [
                (collectionSchema.idAttribute, .stringAttributeType),
                (collectionSchema.nameAttribute, .stringAttributeType),
                (collectionSchema.isDefaultAttribute, .booleanAttributeType),
                (collectionSchema.sortOrderAttribute, .integer32AttributeType),
                (collectionSchema.createdAtAttribute, .dateAttributeType),
                (collectionSchema.modifiedAtAttribute, .dateAttributeType),
            ]),
            TestPersistence.entity(collectionSchema.memberEntityName, [
                (collectionSchema.memberCollectionIDAttribute, .stringAttributeType),
                (collectionSchema.memberSourceIDAttribute, .stringAttributeType),
                (collectionSchema.memberSortOrderAttribute, .integer32AttributeType),
            ]),
        ])
        let sources = SourceMetadataStore(persistence: persistence)
        let collections = CollectionStore(persistence: persistence)
        #expect(collections.save([SourceCollection(id: "all", name: "All", isDefault: true, sourceIDs: ["x"])],
                                 allowBootstrapInsert: true))

        sources.insert(SourceProbe.source("aaa"))                     // fails, left pending

        let saved = collections.save([SourceCollection(id: "all", name: "Everything", isDefault: true, sourceIDs: ["x", "y"])])
        #expect(saved, "the collection store's save failed because of the source store's leftover")
        let storedNames = try persistence.storedValues(collectionSchema.collectionEntityName,
                                                       collectionSchema.nameAttribute, as: String.self)
        #expect(storedNames == ["Everything"])
    }

    @Test("Removing the half-made record clears the poisoned state")
    func removingTheInvalidRecordRecovers() throws {
        let (store, persistence) = try makePoisonable()
        store.insert(SourceProbe.source("aaa"))                        // fails, left pending

        store.remove(id: "aaa")                                         // deletes a pending insert
        store.insert(SourceProbe.source("bbb")) { $0.setValue(NSNumber(value: 1), forKey: "pageCount") }

        #expect(try SourceProbe.storedIDs(persistence) == ["bbb"])
        #expect(persistence.viewContext.hasChanges == false)
    }
}

// MARK: - Duplicates left by sync

@MainActor
@Suite
struct SourceMetadataDuplicateProbeTests {

    func seed(_ persistence: TestPersistence, id: String, name: String, file: String, imported: TimeInterval) throws {
        let s = SourceProbe.schema
        try persistence.insert(s.entityName, [
            s.idAttribute: id, s.displayNameAttribute: name, s.originalFileNameAttribute: file,
            s.importedAtAttribute: SourceProbe.at(imported), s.updatedAtAttribute: SourceProbe.at(imported),
            s.sizeAttribute: NSNumber(value: 1), s.syncStatusAttribute: NSNumber(value: 0),
        ])
    }

    func make() throws -> (SourceMetadataStore, TestPersistence) {
        let persistence = try TestPersistence(entities: [SourceProbe.entity()])
        return (SourceMetadataStore(persistence: persistence), persistence)
    }

    @Test("Removing a source that sync duplicated removes the source")
    func removeWithDuplicates() throws {
        let (store, persistence) = try make()
        try seed(persistence, id: "aaa", name: "One", file: "a.bin", imported: 0)
        try seed(persistence, id: "aaa", name: "One", file: "a.bin", imported: 1)
        #expect(store.all().count == 2)

        store.remove(id: "aaa")

        #expect(store.metadata(for: "aaa") == nil, "the source is still there after remove: its sync twin survived")
        #expect(store.all().isEmpty)
        #expect(store.isEmpty)
    }

    @Test("Renaming a source that sync duplicated renames what every read path shows")
    func renameWithDuplicates() throws {
        let (store, persistence) = try make()
        try seed(persistence, id: "aaa", name: "One", file: "a.bin", imported: 0)
        try seed(persistence, id: "aaa", name: "One", file: "a.bin", imported: 1)

        store.rename(id: "aaa", to: "Renamed")

        // metadata(for:) and record(id:) agree with each other (same unsorted fetch)...
        #expect(store.metadata(for: "aaa")?.displayName == "Renamed")
        // ...but the list still shows the old name on the other copy.
        withKnownIssue("updates touch one of the duplicates; the list shows both") {
            #expect(store.all().map(\.displayName) == ["Renamed", "Renamed"])
        }
    }

    @Test("Inserting an id that sync duplicated is refused")
    func insertWithDuplicates() throws {
        let (store, persistence) = try make()
        try seed(persistence, id: "aaa", name: "One", file: "a.bin", imported: 0)
        try seed(persistence, id: "aaa", name: "One", file: "a.bin", imported: 1)
        #expect(store.insert(SourceProbe.source("aaa")) == false)
        #expect(try SourceProbe.storedIDs(persistence).count == 2)
    }

    @Test("Finding by file name returns the oldest import, as documented")
    func fileNameReturnsOldestImport() throws {
        let (store, _) = try make()
        // The newer import happens to be stored first.
        store.insert(SourceProbe.source("newer", file: "same.bin", imported: 100))
        store.insert(SourceProbe.source("older", file: "same.bin", imported: 0))

        #expect(store.metadata(originalFileName: "same.bin")?.id == "older",
                "\"the first source imported from a file of this name\" — got the first row stored instead")
    }
}

// MARK: - Odd values

@MainActor
@Suite
struct SourceMetadataValueProbeTests {

    func make() throws -> (SourceMetadataStore, TestPersistence) {
        let persistence = try TestPersistence(entities: [SourceProbe.entity()])
        return (SourceMetadataStore(persistence: persistence), persistence)
    }

    @Test("Ids, names and file names with special characters round-trip through every path",
          arguments: ["it's", "100%", "%@", "%K", "a\"b", "line\nbreak", "tab\there", "emoji 📚🇯🇵",
                      "' OR 1==1", "\\", "", "dir/file.bin", String(repeating: "长", count: 5000)])
    func specialStrings(value: String) throws {
        let (store, persistence) = try make()
        let source = SourceMetadata(id: value, displayName: value, originalFileName: value,
                                    importedAt: SourceProbe.at(0), updatedAt: SourceProbe.at(0))
        #expect(store.insert(source))
        #expect(store.insert(source) == false)
        #expect(store.metadata(for: value) == source)
        #expect(store.metadata(originalFileName: value) == source)

        store.rename(id: value, to: value + "!")
        #expect(store.metadata(for: value)?.displayName == value + "!")

        store.remove(id: value)
        #expect(store.isEmpty)
        #expect(try SourceProbe.storedIDs(persistence).isEmpty)
    }

    @Test("Ids that differ only in case or Unicode normalization are separate sources, looked up byte for byte")
    func caseAndNormalization() throws {
        let (store, _) = try make()
        let nfc = "caf\u{E9}"
        let nfd = "cafe\u{301}"
        #expect(nfc == nfd)  // equal to Swift

        #expect(store.insert(SourceProbe.source("Abc")))
        #expect(store.insert(SourceProbe.source("abc", imported: 1)))
        #expect(store.insert(SourceProbe.source(nfc, imported: 2)))
        #expect(store.insert(SourceProbe.source(nfd, imported: 3)))

        #expect(store.all().count == 4)
        #expect(store.metadata(for: "Abc")?.importedAt == SourceProbe.at(0))
        #expect(store.metadata(for: nfd)?.importedAt == SourceProbe.at(3))
        // Swift-side, the two café ids collapse: a Set or Dictionary keyed by
        // `SourceMetadata.id` loses one of the four stored sources.
        #expect(Set(store.all().map(\.id)).count == 3)
    }

    @Test("A record another process wrote with NULL attributes reads the same way every time")
    func nullAttributesAreStable() async throws {
        let (store, persistence) = try make()
        try persistence.insert(SourceProbe.schema.entityName, [SourceProbe.schema.idAttribute: "bare"])

        let first = try #require(store.metadata(for: "bare"))
        #expect(first.displayName == "")
        #expect(first.sizeInKilobytes == 0)
        try await Task.sleep(nanoseconds: 5_000_000)
        let second = try #require(store.metadata(for: "bare"))

        withKnownIssue("missing dates read as Date(): every read differs and claims 'imported just now'") {
            #expect(first == second)
        }
    }

    @Test("A record with a NULL id is listed but cannot be found or removed by its listed id")
    func nullIDRecord() throws {
        let (store, persistence) = try make()
        try persistence.insert(SourceProbe.schema.entityName, [SourceProbe.schema.displayNameAttribute: "ghost"])

        #expect(store.all().map(\.id) == [""])
        store.remove(id: "")
        withKnownIssue("NULL id reads as \"\" but the predicate does not match NULL; the model says the id is non-optional") {
            #expect(store.all().isEmpty)
        }
    }
}

// MARK: - Update and insert closures

@MainActor
@Suite
struct SourceMetadataClosureProbeTests {

    func make() throws -> (SourceMetadataStore, TestPersistence) {
        let persistence = try TestPersistence(entities: [SourceProbe.entity()])
        return (SourceMetadataStore(persistence: persistence), persistence)
    }

    @Test("An update whose closure deletes the record deletes it and does not crash")
    func updateDeletes() throws {
        let (store, persistence) = try make()
        store.insert(SourceProbe.source("aaa"))
        let context = persistence.viewContext

        #expect(store.update(id: "aaa") { context.delete($0) })

        #expect(store.isEmpty)
        #expect(try SourceProbe.storedIDs(persistence).isEmpty)
        #expect(context.hasChanges == false)
    }

    @Test("An update whose closure changes the id moves the record to the new id")
    func updateChangesID() throws {
        let (store, persistence) = try make()
        store.insert(SourceProbe.source("aaa"))

        #expect(store.update(id: "aaa") { $0.setValue("zzz", forKey: SourceProbe.schema.idAttribute) })

        #expect(store.metadata(for: "aaa") == nil)
        #expect(store.metadata(for: "zzz")?.originalFileName == "aaa.bin")
        #expect(try SourceProbe.storedIDs(persistence) == ["zzz"])
    }

    @Test("configure runs after the common fields are set and may override them")
    func configureOverrides() throws {
        let (store, _) = try make()
        store.insert(SourceProbe.source("aaa")) {
            $0.setValue("From configure", forKey: SourceProbe.schema.displayNameAttribute)
        }
        #expect(store.metadata(for: "aaa")?.displayName == "From configure")
    }

    @Test("configure that sets the id to one already stored creates a duplicate")
    func configureClobbersID() throws {
        let (store, persistence) = try make()
        store.insert(SourceProbe.source("aaa"))

        let inserted = store.insert(SourceProbe.source("bbb")) {
            $0.setValue("aaa", forKey: SourceProbe.schema.idAttribute)
        }
        let stored = try SourceProbe.storedIDs(persistence)
        withKnownIssue("the duplicate-id guard only checks the id passed in, not what configure leaves") {
            #expect(inserted == false || stored == ["aaa", "bbb"], "inserted \(inserted), stored \(stored)")
        }
    }

    @Test("A store write also saves the app's unrelated unsaved edits on the view context")
    func writeSavesUnrelatedEdits() throws {
        let (store, persistence) = try make()
        store.insert(SourceProbe.source("aaa"))
        store.insert(SourceProbe.source("bbb", imported: 1))

        // The app is editing bbb directly and has not saved.
        store.record(id: "bbb")?.setValue(NSNumber(value: 99), forKey: "pageCount")
        store.update(id: "aaa", notifying: false) { _ in }

        let stored = try persistence.storedValues(SourceProbe.schema.entityName, "pageCount", as: NSNumber.self)
        #expect(stored.map(\.intValue) == [99])
    }
}

// MARK: - Revision

@MainActor
@Suite
struct SourceMetadataRevisionProbeTests {

    func make() throws -> (SourceMetadataStore, TestPersistence) {
        let persistence = try TestPersistence(entities: [SourceProbe.entity()])
        return (SourceMetadataStore(persistence: persistence), persistence)
    }

    @Test("Revision and updatedAt change exactly when documented")
    func revisionExactness() throws {
        let (store, _) = try make()
        store.insert(SourceProbe.source("aaa"))
        #expect(store.revision == 1)

        store.remove(id: "absent")
        #expect(store.update(id: "absent") { _ in } == false)
        store.rename(id: "absent", to: "x")
        #expect(store.revision == 1)

        // Renaming to the same name is still a write: stamped and announced.
        store.rename(id: "aaa", to: SourceProbe.source("aaa").displayName)
        #expect(store.revision == 2)
        #expect(try #require(store.metadata(for: "aaa")).updatedAt > SourceProbe.at(0))

        store.update(id: "aaa", notifying: false) { _ in }
        #expect(store.revision == 2)

        store.clearDownloading("never-started")
        #expect(store.revision == 3)   // announced although nothing changed
    }

    @Test("Removing a source that is downloading forgets the download")
    func removeWhileDownloading() throws {
        let (store, _) = try make()
        store.insert(SourceProbe.source("aaa"))
        store.markDownloading("aaa")

        store.remove(id: "aaa")

        withKnownIssue("remove does not touch downloadingIDs") {
            #expect(store.downloadingIDs.isEmpty)
        }
    }

    @Test("Remote changes closer together than the quiet period are announced once", .timeLimit(.minutes(1)))
    func debounce() async throws {
        let (store, persistence) = try make()

        // Sent back to back, with no suspension in between: all four fall
        // within one quiet period however busy the machine is. (Spacing
        // them out with sleeps made the test depend on the sleeps being
        // short, which they are not when the whole suite runs in parallel.)
        for _ in 0..<4 {
            persistence.remoteChangeSubject.send()
        }
        let lastSent = Date()
        #expect(store.revision == 0)   // nothing is announced before the quiet period ends

        try await waitUntil("announced") { store.revision != 0 }
        // The announcement waits out the quiet period (500 ms). A busy
        // machine can only make it later, never earlier, so this check
        // cannot fail under load; it fails if the quiet period is dropped.
        #expect(Date().timeIntervalSince(lastSent) >= 0.4)
        await settle(0.8)
        #expect(store.revision == 1)

        persistence.remoteChangeSubject.send()
        try await waitUntil("announced again") { store.revision == 2 }
    }

    @Test("A store that is gone does not keep reacting to remote changes", .timeLimit(.minutes(1)))
    func noRetainCycle() async throws {
        let persistence = try TestPersistence(entities: [SourceProbe.entity()])
        weak var weakStore: SourceMetadataStore?
        do {
            let store = SourceMetadataStore(persistence: persistence)
            weakStore = store
        }
        #expect(weakStore == nil)
        persistence.remoteChangeSubject.send()
        await settle(0.7)
    }
}
