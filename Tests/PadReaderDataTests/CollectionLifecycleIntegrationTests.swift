import Testing
import Foundation
@preconcurrency import CoreData
import PadReaderCore
@testable import PadReaderData

// MARK: - Harness

/// The collection part of an app's library service, reduced to what decides
/// what is written: a `CollectionStore`, a `CollectionBootstrapGuard`, the
/// collections held in memory and the `CollectionRules` that edit them.
///
/// Each method follows the app's method of the same purpose step by step
/// (setup at launch, persist after every edit, reload after a remote
/// change, create / rename / delete / reorder), so the tests below exercise
/// the three types together the way the app does.
@MainActor
final class CollectionLifecycleHarness {

    nonisolated static let schema = CollectionSchema()
    nonisolated static let defaultID = "all"
    /// The name the app supplies for the default collection (localised there).
    nonisolated static let defaultName = "Everything here"

    let store: CollectionStore
    let persistence: TestPersistence

    var bootstrap = CollectionBootstrapGuard()
    /// The collections as the app shows them: only loaded sources are listed.
    var collections: [SourceCollection] = []

    /// Ids of the sources loaded on this device, in library order.
    var loaded: [String]
    /// Ids of every source this device has a metadata record for.
    var known: Set<String>
    var syncEnabled: Bool
    var sourcesOnDisk: Bool
    /// How many times setup asked whether sources are on disk.
    var diskChecks = 0

    /// Creation / modification time given to collections made or edited next.
    var stamp: Date? = CollectionProbe.at(0)
    private var nextUserID = 1

    init(
        loaded: [String] = [],
        known: Set<String>? = nil,
        syncEnabled: Bool = false,
        sourcesOnDisk: Bool = false,
        mandatory: Set<String> = []
    ) throws {
        persistence = try TestPersistence(entities: CollectionProbe.entities(mandatory: mandatory))
        store = CollectionStore(schema: Self.schema, persistence: persistence)
        self.loaded = loaded
        self.known = known ?? Set(loaded)
        self.syncEnabled = syncEnabled
        self.sourcesOnDisk = sourcesOnDisk
    }

    private func checkDisk() -> Bool {
        diskChecks += 1
        return sourcesOnDisk
    }

    /// What the app shows for a stored collection: the default one under the
    /// app's name, and only the members whose source is loaded.
    private func shown(_ stored: SourceCollection) -> SourceCollection {
        var result = stored
        if stored.isDefault {
            result.name = Self.defaultName
        }
        result.sourceIDs = CollectionRules.visibleMembers(of: stored.sourceIDs, loaded: Set(loaded))
        return result
    }

    // MARK: Launch, persist, reload

    /// Launch-time setup.
    /// - Returns: `nil` when stored collections were restored; otherwise
    ///   whether the empty table was taken for a mirroring reset.
    @discardableResult
    func setUp() -> Bool? {
        let stored = store.load()
        if !stored.isEmpty {
            bootstrap.storeHadCollections()
            collections = stored.map { shown($0) }
            return nil
        }

        let looksLikeMirroringReset = bootstrap.storeWasEmpty(
            syncEnabled: syncEnabled,
            hasLoadedSources: !loaded.isEmpty,
            sourcesOnDisk: checkDisk()
        )
        collections = [
            SourceCollection(
                id: Self.defaultID, name: Self.defaultName, isDefault: true,
                sourceIDs: loaded, createdAt: stamp, modifiedAt: stamp
            ),
        ]
        if !loaded.isEmpty {
            persist()
        }
        return looksLikeMirroringReset
    }

    /// Writes the in-memory collections, as after every edit.
    @discardableResult
    func persist() -> Bool {
        let preserved = CollectionRules.preservedMembers(known: known, loaded: Set(loaded))
        let saved = store.save(
            collections, preserving: preserved,
            allowBootstrapInsert: bootstrap.allowsInsertIntoEmptyStore
        )
        bootstrap.saveFinished(succeeded: saved)
        return saved
    }

    /// Re-reads the collections after a remote change. An empty table leaves
    /// the in-memory collections as they are.
    func reload() {
        let stored = store.load()
        guard !stored.isEmpty else { return }
        collections = stored.map { shown($0) }
    }

    // MARK: Edits

    func uniqueName(from base: String) -> String {
        CollectionRules.uniqueName(
            from: base, existing: Set(collections.filter { !$0.isDefault }.map(\.name))
        )
    }

    @discardableResult
    func create(name: String) -> SourceCollection {
        let collection = SourceCollection(
            id: "u\(nextUserID)", name: uniqueName(from: name), isDefault: false,
            sourceIDs: [], createdAt: stamp, modifiedAt: stamp
        )
        nextUserID += 1
        collections.append(collection)
        persist()
        return collection
    }

    func rename(id: String, to newName: String) throws {
        guard let index = CollectionRules.userCollectionIndex(
            of: id, in: collections.map { (id: $0.id, isDefault: $0.isDefault) }
        ) else { return }
        let trimmed = try CollectionRules.validatedName(
            newName, forCollection: id,
            among: collections.map { (id: $0.id, name: $0.name, isDefault: $0.isDefault) }
        )
        collections[index].name = trimmed
        collections[index].modifiedAt = stamp
        persist()
    }

    func delete(id: String) {
        let current = collections
        collections = CollectionRules.indicesAfterDeleting(
            id, from: current.map { (id: $0.id, isDefault: $0.isDefault) }
        ).map { current[$0] }
        persist()
    }

    func reorder(userOrder: [String]) {
        let current = collections
        collections = CollectionRules.reorderedIndices(
            of: current.map { (id: $0.id, isDefault: $0.isDefault) }, userOrder: userOrder
        ).map { current[$0] }
        persist()
    }

    func addMember(_ sourceID: String, to id: String) {
        guard let index = CollectionRules.userCollectionIndex(
            of: id, in: collections.map { (id: $0.id, isDefault: $0.isDefault) }
        ) else { return }
        guard let members = CollectionRules.appending(sourceID, to: collections[index].sourceIDs) else { return }
        collections[index].sourceIDs = members
        collections[index].modifiedAt = stamp
        persist()
    }

    func removeMember(_ sourceID: String, from id: String) {
        guard let index = CollectionRules.userCollectionIndex(
            of: id, in: collections.map { (id: $0.id, isDefault: $0.isDefault) }
        ) else { return }
        collections[index].sourceIDs = CollectionRules.removing(sourceID, from: collections[index].sourceIDs)
        collections[index].modifiedAt = stamp
        persist()
    }

    // MARK: What sync does behind the app's back

    /// Inserts a collection record with its members directly, as an import
    /// from CloudKit would.
    func importCollection(
        id: String, name: String, isDefault: Bool, order: Int, members: [String]
    ) throws {
        let schema = Self.schema
        try persistence.insert(schema.collectionEntityName, [
            schema.idAttribute: id,
            schema.nameAttribute: name,
            schema.isDefaultAttribute: NSNumber(value: isDefault),
            schema.sortOrderAttribute: NSNumber(value: order),
            schema.createdAtAttribute: CollectionProbe.at(-100),
            schema.modifiedAtAttribute: CollectionProbe.at(-100),
        ])
        for (index, sourceID) in members.enumerated() {
            try persistence.insert(schema.memberEntityName, [
                schema.memberCollectionIDAttribute: id,
                schema.memberSourceIDAttribute: sourceID,
                schema.memberSortOrderAttribute: NSNumber(value: index),
            ])
        }
    }

    /// Removes every collection and member record, as a mirroring reset
    /// does before it imports the zone again.
    func purgeStoredRows() throws {
        let context = persistence.viewContext
        for entityName in [Self.schema.collectionEntityName, Self.schema.memberEntityName] {
            for record in try context.fetch(NSFetchRequest<NSManagedObject>(entityName: entityName)) {
                context.delete(record)
            }
        }
        try context.save()
    }

    // MARK: Reading back

    /// "id:name" of every stored collection, in stored order.
    func storedSummary() -> [String] {
        store.load().map { "\($0.id):\($0.name)" }
    }

    /// Stored members of one collection, in stored order.
    func storedMembers(of id: String) -> [String] {
        store.load().first(where: { $0.id == id })?.sourceIDs ?? []
    }

    func shownMembers(of id: String) -> [String] {
        collections.first(where: { $0.id == id })?.sourceIDs ?? []
    }
}

// MARK: - Bootstrap

@MainActor
@Suite
struct CollectionLifecycleBootstrapIntegrationTests {

    @Test("First launch with sources inserts the default collection once, then the permission is spent")
    func firstLaunchBootstrapsOnce() throws {
        let harness = try CollectionLifecycleHarness(loaded: ["a", "b"])

        let reset = harness.setUp()

        #expect(reset == false)
        #expect(harness.diskChecks == 0, "sync is off: the disk is not consulted")
        #expect(harness.bootstrap.allowsInsertIntoEmptyStore == false, "spent by the save inside setup")
        #expect(harness.storedSummary() == ["all:\(CollectionLifecycleHarness.defaultName)"])
        #expect(harness.storedMembers(of: "all") == ["a", "b"])
        #expect(try CollectionProbe.storedCollectionCount(harness.persistence) == 1)

        // The table is emptied later (a mirroring reset): nothing is inserted again.
        try harness.purgeStoredRows()
        let savedAfterPurge = harness.persist()

        #expect(savedAfterPurge == false)
        #expect(harness.bootstrap.allowsInsertIntoEmptyStore == false)
        #expect(try CollectionProbe.storedCollectionCount(harness.persistence) == 0)
        #expect(try harness.persistence.storedMembers(schema: CollectionLifecycleHarness.schema).isEmpty)
    }

    @Test("First launch without sources saves nothing and keeps the permission for the first edit")
    func firstLaunchWithoutSourcesDefersTheInsert() throws {
        let harness = try CollectionLifecycleHarness()

        let reset = harness.setUp()

        #expect(reset == false)
        #expect(harness.collections.map(\.id) == ["all"])
        #expect(harness.bootstrap.allowsInsertIntoEmptyStore == true)
        #expect(try CollectionProbe.storedCollectionCount(harness.persistence) == 0)

        // The first edit bootstraps the default collection along with the new one.
        let created = harness.create(name: "Work")

        #expect(created.id == "u1")
        #expect(harness.bootstrap.allowsInsertIntoEmptyStore == false)
        #expect(harness.storedSummary() == ["all:\(CollectionLifecycleHarness.defaultName)", "u1:Work"])
    }

    @Test("With sync on, an empty table is a first launch when sources are loaded or none are on disk")
    func syncedFirstLaunchIsStillABootstrap() throws {
        // Sources loaded: the disk is not asked.
        let withSources = try CollectionLifecycleHarness(loaded: ["a"], syncEnabled: true, sourcesOnDisk: true)
        let resetWithSources = withSources.setUp()
        #expect(resetWithSources == false)
        #expect(withSources.diskChecks == 0)
        #expect(withSources.storedMembers(of: "all") == ["a"])

        // Nothing loaded and nothing on disk: the disk is asked once.
        let fresh = try CollectionLifecycleHarness(syncEnabled: true, sourcesOnDisk: false)
        let resetFresh = fresh.setUp()
        #expect(resetFresh == false)
        #expect(fresh.diskChecks == 1)
        #expect(fresh.bootstrap.allowsInsertIntoEmptyStore == true)
        #expect(try CollectionProbe.storedCollectionCount(fresh.persistence) == 0)
    }

    @Test("A launch that finds stored collections restores them and never bootstraps afterwards")
    func launchWithStoredCollections() throws {
        let harness = try CollectionLifecycleHarness(loaded: ["a"])
        try harness.importCollection(id: "all", name: "Stored name", isDefault: true, order: 0, members: ["a"])
        try harness.importCollection(id: "fav", name: "Favourites", isDefault: false, order: 1, members: ["a"])

        let reset = harness.setUp()

        #expect(reset == nil)
        #expect(harness.diskChecks == 0)
        #expect(harness.bootstrap.allowsInsertIntoEmptyStore == false)
        #expect(harness.collections.map(\.id) == ["all", "fav"])
        // The default collection is shown under the app's name, not the stored one.
        #expect(harness.collections.map(\.name) == [CollectionLifecycleHarness.defaultName, "Favourites"])
        // Setup itself writes nothing.
        #expect(harness.storedSummary() == ["all:Stored name", "fav:Favourites"])

        try harness.purgeStoredRows()
        let saved = harness.persist()
        #expect(saved == false)
        #expect(try CollectionProbe.storedCollectionCount(harness.persistence) == 0)
    }

    @Test("The first save after a restore writes the app's name over the stored default name")
    func defaultNameIsRewrittenOnSave() throws {
        let harness = try CollectionLifecycleHarness(loaded: ["a"])
        try harness.importCollection(id: "all", name: "Stored name", isDefault: true, order: 0, members: ["a"])
        harness.setUp()

        harness.create(name: "Work")

        #expect(harness.storedSummary() == ["all:\(CollectionLifecycleHarness.defaultName)", "u1:Work"])
    }
}

// MARK: - Mirroring reset

@MainActor
@Suite
struct CollectionLifecycleMirroringResetIntegrationTests {

    @Test("An empty table with sources on disk refuses every insert and the guard never unlocks")
    func resetAtLaunchRefusesInserts() throws {
        let harness = try CollectionLifecycleHarness(syncEnabled: true, sourcesOnDisk: true)

        let reset = harness.setUp()

        #expect(reset == true)
        #expect(harness.diskChecks == 1)
        #expect(harness.bootstrap.allowsInsertIntoEmptyStore == false)
        // The app still shows a default collection, in memory only.
        #expect(harness.collections.map(\.id) == ["all"])
        #expect(try CollectionProbe.storedCollectionCount(harness.persistence) == 0)

        // Every save attempt is refused, however often it is repeated.
        let first = harness.persist()
        let second = harness.persist()
        harness.create(name: "Work")
        let third = harness.persist()

        #expect(first == false)
        #expect(second == false)
        #expect(third == false)
        #expect(harness.bootstrap.allowsInsertIntoEmptyStore == false)
        #expect(try CollectionProbe.storedCollectionCount(harness.persistence) == 0)
        #expect(try harness.persistence.storedMembers(schema: CollectionLifecycleHarness.schema).isEmpty)
        #expect(harness.persistence.viewContext.hasChanges == false)
    }

    @Test("Saving no collections into an empty table succeeds and stores nothing")
    func savingNothingDuringAResetIsNotRefused() throws {
        let harness = try CollectionLifecycleHarness(syncEnabled: true, sourcesOnDisk: true)
        harness.setUp()
        harness.collections = []

        let saved = harness.persist()

        #expect(saved == true)
        #expect(harness.bootstrap.allowsInsertIntoEmptyStore == false)
        #expect(try CollectionProbe.storedCollectionCount(harness.persistence) == 0)
    }

    @Test("After refused saves, the re-imported collections are adopted and saved without being re-created")
    func refusedSaveThenImportThenSuccessfulSave() throws {
        let schema = CollectionLifecycleHarness.schema
        let harness = try CollectionLifecycleHarness(syncEnabled: true, sourcesOnDisk: true)
        harness.setUp()
        harness.create(name: "Made during the reset")
        #expect(try CollectionProbe.storedCollectionCount(harness.persistence) == 0)

        // A reload while the table is still empty keeps what is in memory.
        harness.reload()
        #expect(harness.collections.map(\.id) == ["all", "u1"])

        // The import brings the original records back, and the sources load.
        try harness.importCollection(id: "all", name: "Everything", isDefault: true, order: 0, members: ["a", "b"])
        try harness.importCollection(id: "fav", name: "Favourites", isDefault: false, order: 1, members: ["b"])
        let importedIDs = try harness.persistence.storedCollectionObjectIDs(schema: schema)
        harness.loaded = ["a", "b"]
        harness.known = ["a", "b"]
        harness.reload()

        // The stored collections replace the in-memory ones; the collection
        // made during the reset was never stored and is gone.
        #expect(harness.collections.map(\.id) == ["all", "fav"])
        #expect(harness.shownMembers(of: "all") == ["a", "b"])
        #expect(harness.shownMembers(of: "fav") == ["b"])

        let saved = harness.persist()

        #expect(saved == true)
        #expect(harness.bootstrap.allowsInsertIntoEmptyStore == false)
        #expect(try harness.persistence.storedCollectionObjectIDs(schema: schema) == importedIDs)
        #expect(try harness.persistence.storedMembers(schema: schema) == ["all/0/a", "all/1/b", "fav/0/b"])
    }

    @Test("A reset in the middle of a session: saves are refused until the import, then succeed")
    func resetMidSession() throws {
        let schema = CollectionLifecycleHarness.schema
        let harness = try CollectionLifecycleHarness(loaded: ["a", "b"], syncEnabled: true, sourcesOnDisk: true)
        harness.setUp()
        harness.create(name: "Work")
        harness.addMember("b", to: "u1")
        #expect(try harness.persistence.storedMembers(schema: schema) == ["all/0/a", "all/1/b", "u1/0/b"])

        try harness.purgeStoredRows()

        // An edit during the reset stays in memory only.
        harness.addMember("a", to: "u1")
        #expect(harness.shownMembers(of: "u1") == ["b", "a"])
        #expect(try CollectionProbe.storedCollectionCount(harness.persistence) == 0)
        #expect(harness.bootstrap.allowsInsertIntoEmptyStore == false)

        // The import restores what was stored before the reset.
        try harness.importCollection(id: "all", name: "Everything", isDefault: true, order: 0, members: ["a", "b"])
        try harness.importCollection(id: "u1", name: "Work", isDefault: false, order: 1, members: ["b"])
        let importedIDs = try harness.persistence.storedCollectionObjectIDs(schema: schema)
        harness.reload()

        // The reload takes the stored members: the edit made during the reset is lost.
        #expect(harness.shownMembers(of: "u1") == ["b"])

        let saved = harness.persist()
        #expect(saved == true)
        #expect(try harness.persistence.storedCollectionObjectIDs(schema: schema) == importedIDs)
        #expect(try harness.persistence.storedMembers(schema: schema) == ["all/0/a", "all/1/b", "u1/0/b"])
    }
}

// MARK: - Failed saves

@MainActor
@Suite
struct CollectionLifecycleFailedSaveIntegrationTests {

    @Test("A bootstrap save that fails keeps the permission, and the next save bootstraps")
    func failedBootstrapSaveThenSuccess() throws {
        let schema = CollectionLifecycleHarness.schema
        // The model requires a modification time; the first save has none.
        let harness = try CollectionLifecycleHarness(
            loaded: ["a", "b"], mandatory: [schema.modifiedAtAttribute]
        )
        harness.stamp = nil

        let reset = harness.setUp()

        #expect(reset == false)
        #expect(harness.bootstrap.allowsInsertIntoEmptyStore == true, "the failed save did not spend the permission")
        #expect(try CollectionProbe.storedCollectionCount(harness.persistence) == 0)
        #expect(try harness.persistence.storedMembers(schema: schema).isEmpty)
        #expect(harness.persistence.viewContext.hasChanges == false, "the failed inserts were rolled back")
        #expect(harness.store.load().isEmpty)
        // The in-memory collections are untouched by the failure.
        #expect(harness.collections.map(\.id) == ["all"])

        // Failing again changes nothing.
        let secondAttempt = harness.persist()
        #expect(secondAttempt == false)
        #expect(harness.bootstrap.allowsInsertIntoEmptyStore == true)

        // Now the collection is valid: the same guard lets the insert through, once.
        harness.collections[0].modifiedAt = CollectionProbe.at(5)
        let thirdAttempt = harness.persist()

        #expect(thirdAttempt == true)
        #expect(harness.bootstrap.allowsInsertIntoEmptyStore == false)
        #expect(try CollectionProbe.storedCollectionCount(harness.persistence) == 1)
        #expect(try harness.persistence.storedMembers(schema: schema) == ["all/0/a", "all/1/b"])
        #expect(harness.store.load().first?.modifiedAt == CollectionProbe.at(5))
    }

    @Test("A later save that fails leaves the stored collections as they were, and a corrected save succeeds")
    func failedEditThenSuccess() throws {
        let schema = CollectionLifecycleHarness.schema
        let harness = try CollectionLifecycleHarness(
            loaded: ["a", "b"], mandatory: [schema.modifiedAtAttribute]
        )
        harness.setUp()
        harness.create(name: "Work")
        harness.addMember("a", to: "u1")
        #expect(try harness.persistence.storedMembers(schema: schema) == ["all/0/a", "all/1/b", "u1/0/a"])

        // An edit that makes the collection invalid: its save fails as a whole.
        harness.stamp = nil
        harness.addMember("b", to: "u1")

        #expect(harness.shownMembers(of: "u1") == ["a", "b"])
        #expect(try harness.persistence.storedMembers(schema: schema) == ["all/0/a", "all/1/b", "u1/0/a"])
        #expect(harness.storedMembers(of: "u1") == ["a"], "the view context was rolled back")
        #expect(harness.store.load().map(\.modifiedAt) == [CollectionProbe.at(0), CollectionProbe.at(0)])
        #expect(harness.bootstrap.allowsInsertIntoEmptyStore == false)

        // The next valid save writes everything that was pending in memory.
        harness.stamp = CollectionProbe.at(9)
        harness.collections[1].modifiedAt = CollectionProbe.at(9)
        let saved = harness.persist()

        #expect(saved == true)
        #expect(try harness.persistence.storedMembers(schema: schema) == ["all/0/a", "all/1/b", "u1/0/a", "u1/1/b"])
        #expect(harness.store.load().map(\.modifiedAt) == [CollectionProbe.at(0), CollectionProbe.at(9)])
    }
}

// MARK: - Members of sources that are not loaded here

@MainActor
@Suite
struct CollectionLifecycleMembershipIntegrationTests {

    /// A device that has loaded `a` and `c`; `b` is known (its metadata has
    /// synced) but not loaded; `z` is neither.
    func makeHarness() throws -> CollectionLifecycleHarness {
        let harness = try CollectionLifecycleHarness(loaded: ["a", "c"], known: ["a", "b", "c"])
        try harness.importCollection(id: "all", name: "Everything", isDefault: true, order: 0,
                                     members: ["a", "b", "c", "z"])
        try harness.importCollection(id: "fav", name: "Favourites", isDefault: false, order: 1,
                                     members: ["b", "c"])
        harness.setUp()
        return harness
    }

    @Test("Members whose source is not loaded are hidden, and nothing is written by showing them")
    func unloadedMembersAreHidden() throws {
        let schema = CollectionLifecycleHarness.schema
        let harness = try makeHarness()

        #expect(harness.shownMembers(of: "all") == ["a", "c"])
        #expect(harness.shownMembers(of: "fav") == ["c"])

        harness.reload()

        #expect(harness.shownMembers(of: "all") == ["a", "c"])
        #expect(harness.shownMembers(of: "fav") == ["c"])
        #expect(try harness.persistence.storedMembers(schema: schema)
                == ["all/0/a", "all/1/b", "all/2/c", "all/3/z", "fav/0/b", "fav/1/c"])
    }

    @Test("A save keeps the memberships of a known but unloaded source, in place; an unknown one is dropped")
    func saveKeepsKnownUnloadedMembers() throws {
        let schema = CollectionLifecycleHarness.schema
        let harness = try makeHarness()

        let saved = harness.persist()

        #expect(saved == true)
        // `b` keeps its place between `a` and `c`; `z` is in no metadata
        // record of this device and is removed.
        #expect(try harness.persistence.storedMembers(schema: schema)
                == ["all/0/a", "all/1/b", "all/2/c", "fav/0/b", "fav/1/c"])
        #expect(harness.storedMembers(of: "all") == ["a", "b", "c"])
        #expect(harness.storedMembers(of: "fav") == ["b", "c"])
    }

    @Test("Hidden members survive an edit, a reload and the next save, and show once their source loads")
    func hiddenMembersSurviveEditsAndReloads() throws {
        let schema = CollectionLifecycleHarness.schema
        let harness = try makeHarness()

        // Removing the only visible member leaves the hidden one stored.
        harness.removeMember("c", from: "fav")
        #expect(harness.shownMembers(of: "fav").isEmpty)
        #expect(harness.storedMembers(of: "fav") == ["b"])

        harness.reload()
        #expect(harness.shownMembers(of: "fav").isEmpty)
        #expect(harness.shownMembers(of: "all") == ["a", "c"])

        // Adding a member puts it after the hidden one, which stays first.
        harness.addMember("a", to: "fav")
        #expect(harness.shownMembers(of: "fav") == ["a"])
        #expect(harness.storedMembers(of: "fav") == ["b", "a"])
        #expect(try harness.persistence.storedMembers(schema: schema)
                == ["all/0/a", "all/1/b", "all/2/c", "fav/0/b", "fav/1/a"])

        // The source's files arrive: its memberships become visible.
        harness.loaded = ["a", "c", "b"]
        harness.reload()
        #expect(harness.shownMembers(of: "all") == ["a", "b", "c"])
        #expect(harness.shownMembers(of: "fav") == ["b", "a"])

        let saved = harness.persist()
        #expect(saved == true)
        #expect(try harness.persistence.storedMembers(schema: schema)
                == ["all/0/a", "all/1/b", "all/2/c", "fav/0/b", "fav/1/a"])
    }

    @Test("Once a source is no longer known, the next save removes its hidden memberships")
    func forgottenSourceLosesItsMemberships() throws {
        let schema = CollectionLifecycleHarness.schema
        let harness = try makeHarness()
        harness.persist()

        harness.known = ["a", "c"]
        let saved = harness.persist()

        #expect(saved == true)
        #expect(try harness.persistence.storedMembers(schema: schema) == ["all/0/a", "all/1/c", "fav/0/c"])
    }

    @Test("Deleting a collection removes its hidden members with it")
    func deletingACollectionRemovesHiddenMembers() throws {
        let schema = CollectionLifecycleHarness.schema
        let harness = try makeHarness()

        harness.delete(id: "fav")

        #expect(harness.collections.map(\.id) == ["all"])
        #expect(try harness.persistence.storedMembers(schema: schema) == ["all/0/a", "all/1/b", "all/2/c"])

        // The default collection cannot be deleted.
        harness.delete(id: "all")
        #expect(harness.collections.map(\.id) == ["all"])
        #expect(harness.storedSummary() == ["all:\(CollectionLifecycleHarness.defaultName)"])
    }
}

// MARK: - Editing the list of collections

@MainActor
@Suite
struct CollectionLifecycleEditingIntegrationTests {

    func makeHarness() throws -> CollectionLifecycleHarness {
        let harness = try CollectionLifecycleHarness(loaded: ["a", "b"])
        harness.setUp()
        return harness
    }

    // MARK: Rename

    @Test("Renaming to another user collection's name throws and changes nothing, in memory or stored")
    func renameConflict() throws {
        let harness = try makeHarness()
        harness.create(name: "Work")
        harness.create(name: "Play")
        harness.stamp = CollectionProbe.at(50)

        var conflict: CollectionRules.NameConflict?
        do {
            try harness.rename(id: "u2", to: "  Work \n")
        } catch let error as CollectionRules.NameConflict {
            conflict = error
        }

        #expect(conflict == CollectionRules.NameConflict(name: "Work"))
        #expect(harness.collections.map(\.name) == [CollectionLifecycleHarness.defaultName, "Work", "Play"])
        #expect(harness.storedSummary() == ["all:\(CollectionLifecycleHarness.defaultName)", "u1:Work", "u2:Play"])
        #expect(harness.store.load().map(\.modifiedAt)
                == [CollectionProbe.at(0), CollectionProbe.at(0), CollectionProbe.at(0)])
    }

    @Test("A rename stores the trimmed name; the comparison is case-sensitive")
    func renameStoresTrimmedName() throws {
        let harness = try makeHarness()
        harness.create(name: "Work")
        harness.create(name: "Play")
        harness.stamp = CollectionProbe.at(50)

        try harness.rename(id: "u2", to: "  work ")

        #expect(harness.storedSummary() == ["all:\(CollectionLifecycleHarness.defaultName)", "u1:Work", "u2:work"])
        #expect(harness.store.load().map(\.modifiedAt)
                == [CollectionProbe.at(0), CollectionProbe.at(0), CollectionProbe.at(50)])

        // Renaming to its own name is allowed and is saved.
        try harness.rename(id: "u2", to: "work")
        #expect(harness.storedSummary().last == "u2:work")
    }

    @Test("The default collection's name is not reserved, and the default collection is not renamed")
    func renameAndTheDefaultCollection() throws {
        let harness = try makeHarness()
        harness.create(name: "Work")

        try harness.rename(id: "u1", to: CollectionLifecycleHarness.defaultName)
        #expect(harness.storedSummary() == [
            "all:\(CollectionLifecycleHarness.defaultName)", "u1:\(CollectionLifecycleHarness.defaultName)",
        ])

        // Renaming the default collection, or one that does not exist, does nothing.
        try harness.rename(id: "all", to: "Mine")
        try harness.rename(id: "missing", to: "Mine")
        #expect(harness.storedSummary() == [
            "all:\(CollectionLifecycleHarness.defaultName)", "u1:\(CollectionLifecycleHarness.defaultName)",
        ])
    }

    @Test("A rename to nothing but whitespace stores an empty name")
    func renameToWhitespace() throws {
        let harness = try makeHarness()
        harness.create(name: "Work")

        try harness.rename(id: "u1", to: "   ")

        #expect(harness.storedSummary() == ["all:\(CollectionLifecycleHarness.defaultName)", "u1:"])
    }

    // MARK: Reorder

    @Test("Reordering stores the default collection first, then the user's order, keeping the same records")
    func reorderDefaultsFirst() throws {
        let schema = CollectionLifecycleHarness.schema
        let harness = try makeHarness()
        harness.create(name: "One")
        harness.create(name: "Two")
        harness.create(name: "Three")
        harness.addMember("a", to: "u1")
        let before = try harness.persistence.storedCollectionObjectIDs(schema: schema)

        harness.reorder(userOrder: ["u3", "u1", "u2"])

        #expect(harness.collections.map(\.id) == ["all", "u3", "u1", "u2"])
        #expect(harness.store.load().map(\.id) == ["all", "u3", "u1", "u2"])
        #expect(try harness.persistence.storedCollectionObjectIDs(schema: schema) == before)
        #expect(try harness.persistence.storedMembers(schema: schema) == ["all/0/a", "all/1/b", "u1/0/a"])

        // The order survives a reload.
        harness.reload()
        #expect(harness.collections.map(\.id) == ["all", "u3", "u1", "u2"])
    }

    @Test("An unknown id in the new order is skipped")
    func reorderSkipsUnknownIDs() throws {
        let harness = try makeHarness()
        harness.create(name: "One")
        harness.create(name: "Two")

        harness.reorder(userOrder: ["u2", "missing", "u1"])

        #expect(harness.store.load().map(\.id) == ["all", "u2", "u1"])
    }

    @Test("A user collection the new order does not mention is deleted from the store with its members")
    func reorderOmittingACollectionDeletesIt() throws {
        let schema = CollectionLifecycleHarness.schema
        let harness = try makeHarness()
        harness.create(name: "One")
        harness.create(name: "Two")
        harness.addMember("a", to: "u1")

        harness.reorder(userOrder: ["u2"])

        #expect(harness.collections.map(\.id) == ["all", "u2"])
        #expect(harness.store.load().map(\.id) == ["all", "u2"])
        #expect(try harness.persistence.storedMembers(schema: schema) == ["all/0/a", "all/1/b"])
    }

    // MARK: Unique names

    @Test("Creating collections with the same name numbers them, and a freed number is reused")
    func uniqueNamesAcrossCreates() throws {
        let harness = try makeHarness()

        let first = harness.create(name: "New")
        let second = harness.create(name: "New")
        let third = harness.create(name: "New")

        #expect([first.name, second.name, third.name] == ["New", "New 2", "New 3"])
        #expect([first.id, second.id, third.id] == ["u1", "u2", "u3"])
        #expect(harness.storedSummary()
                == ["all:\(CollectionLifecycleHarness.defaultName)", "u1:New", "u2:New 2", "u3:New 3"])

        harness.delete(id: "u2")
        let fourth = harness.create(name: "New")

        #expect(fourth.name == "New 2")
        #expect(harness.storedSummary()
                == ["all:\(CollectionLifecycleHarness.defaultName)", "u1:New", "u3:New 3", "u4:New 2"])

        // Names are unique after a reload from the store as well.
        harness.reload()
        let fifth = harness.create(name: "New")
        #expect(fifth.name == "New 4")
    }

    @Test("Names are compared exactly: another case or surrounding space is a different name")
    func uniqueNamesAreExact() throws {
        let harness = try makeHarness()
        harness.create(name: "New")

        let lowercased = harness.create(name: "new")
        let padded = harness.create(name: "New ")
        let numbered = harness.create(name: "New 2")
        let again = harness.create(name: "New")

        #expect(lowercased.name == "new")
        #expect(padded.name == "New ")
        #expect(numbered.name == "New 2")
        #expect(again.name == "New 3")
    }

    @Test("A new collection may take the default collection's name")
    func defaultNameIsFreeForNewCollections() throws {
        let harness = try makeHarness()

        let first = harness.create(name: CollectionLifecycleHarness.defaultName)
        let second = harness.create(name: CollectionLifecycleHarness.defaultName)

        #expect(first.name == CollectionLifecycleHarness.defaultName)
        #expect(second.name == "\(CollectionLifecycleHarness.defaultName) 2")
        #expect(harness.store.load().map(\.isDefault) == [true, false, false])
    }
}
