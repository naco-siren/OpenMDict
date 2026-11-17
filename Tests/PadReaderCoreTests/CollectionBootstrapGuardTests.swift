import Testing
import Foundation
@testable import PadReaderCore

@Suite
struct CollectionBootstrapGuardTests {

    // MARK: - Table tests

    @Test("A new guard does not permit inserting into an empty store")
    func initialValue() {
        let bootstrap = CollectionBootstrapGuard()
        #expect(!bootstrap.allowsInsertIntoEmptyStore)
        #expect(bootstrap == CollectionBootstrapGuard())
    }

    @Test("Empty store: every combination of the three inputs")
    func storeWasEmptyTable() {
        // (syncEnabled, hasLoadedSources, onDisk) -> (looksLikeReset, onDisk evaluations)
        let rows: [(sync: Bool, loaded: Bool, onDisk: Bool, reset: Bool, evaluations: Int)] = [
            (false, false, false, false, 0),
            (false, false, true, false, 0),
            (false, true, false, false, 0),
            (false, true, true, false, 0),
            (true, false, false, false, 1),
            (true, false, true, true, 1),
            (true, true, false, false, 0),
            (true, true, true, false, 0),
        ]
        for row in rows {
            // Start from both flag values: the outcome must not depend on it.
            for startAllowed in [false, true] {
                var bootstrap = CollectionBootstrapGuard()
                if startAllowed {
                    bootstrap.storeWasEmpty(syncEnabled: false, hasLoadedSources: false, sourcesOnDisk: false)
                    #expect(bootstrap.allowsInsertIntoEmptyStore)
                }
                var evaluations = 0
                func probe() -> Bool {
                    evaluations += 1
                    return row.onDisk
                }
                let reset = bootstrap.storeWasEmpty(
                    syncEnabled: row.sync,
                    hasLoadedSources: row.loaded,
                    sourcesOnDisk: probe()
                )
                #expect(reset == row.reset, "\(row)")
                #expect(bootstrap.allowsInsertIntoEmptyStore == !row.reset, "\(row)")
                #expect(evaluations == row.evaluations, "\(row)")
            }
        }
    }

    @Test("Finding stored collections withdraws a granted permission")
    func storeHadCollectionsClears() {
        var bootstrap = CollectionBootstrapGuard()
        bootstrap.storeHadCollections()
        #expect(!bootstrap.allowsInsertIntoEmptyStore)

        bootstrap.storeWasEmpty(syncEnabled: false, hasLoadedSources: true, sourcesOnDisk: true)
        #expect(bootstrap.allowsInsertIntoEmptyStore)
        bootstrap.storeHadCollections()
        #expect(!bootstrap.allowsInsertIntoEmptyStore)
    }

    @Test("Only a successful save spends the permission")
    func saveFinished() {
        var bootstrap = CollectionBootstrapGuard()
        bootstrap.storeWasEmpty(syncEnabled: true, hasLoadedSources: true, sourcesOnDisk: true)
        #expect(bootstrap.allowsInsertIntoEmptyStore)

        bootstrap.saveFinished(succeeded: false)
        #expect(bootstrap.allowsInsertIntoEmptyStore)
        bootstrap.saveFinished(succeeded: false)
        #expect(bootstrap.allowsInsertIntoEmptyStore)

        bootstrap.saveFinished(succeeded: true)
        #expect(!bootstrap.allowsInsertIntoEmptyStore)
        bootstrap.saveFinished(succeeded: true)
        #expect(!bootstrap.allowsInsertIntoEmptyStore)
    }

    @Test("A save never grants the permission")
    func saveFinishedNeverGrants() {
        var bootstrap = CollectionBootstrapGuard()
        bootstrap.saveFinished(succeeded: false)
        #expect(!bootstrap.allowsInsertIntoEmptyStore)
        bootstrap.saveFinished(succeeded: true)
        #expect(!bootstrap.allowsInsertIntoEmptyStore)
    }

    @Test("Reset withdraws the permission")
    func reset() {
        var bootstrap = CollectionBootstrapGuard()
        bootstrap.reset()
        #expect(!bootstrap.allowsInsertIntoEmptyStore)

        bootstrap.storeWasEmpty(syncEnabled: false, hasLoadedSources: false, sourcesOnDisk: false)
        #expect(bootstrap.allowsInsertIntoEmptyStore)
        bootstrap.reset()
        #expect(!bootstrap.allowsInsertIntoEmptyStore)
        #expect(bootstrap == CollectionBootstrapGuard())
    }

    @Test("Interrupted mirroring reset: the empty store is not written until collections return")
    func interruptedResetScenario() {
        var bootstrap = CollectionBootstrapGuard()
        let reset = bootstrap.storeWasEmpty(syncEnabled: true, hasLoadedSources: false, sourcesOnDisk: true)
        #expect(reset)
        // Every later save is refused by the store and leaves the guard shut.
        for _ in 0..<3 {
            #expect(!bootstrap.allowsInsertIntoEmptyStore)
            bootstrap.saveFinished(succeeded: false)
        }
        #expect(!bootstrap.allowsInsertIntoEmptyStore)
    }

    @Test("First launch: the first successful save bootstraps, a later empty store does not")
    func firstLaunchScenario() {
        var bootstrap = CollectionBootstrapGuard()
        let reset = bootstrap.storeWasEmpty(syncEnabled: true, hasLoadedSources: false, sourcesOnDisk: false)
        #expect(!reset)
        #expect(bootstrap.allowsInsertIntoEmptyStore)
        bootstrap.saveFinished(succeeded: true)
        #expect(!bootstrap.allowsInsertIntoEmptyStore)
    }

    // MARK: - Differential test

    /// Transcription of the original service code over plain values. Line
    /// numbers refer to the app's central service file.
    private struct Reference {
        // 131: private var groupsNeedBootstrap = false
        var groupsNeedBootstrap = false

        /// 732-785 (setupGroups). Returns `looksLikeMirroringReset`, or nil
        /// on the rows-found branch where it is never computed.
        mutating func setupGroups(
            loadedGroupsIsEmpty: Bool,
            isCloudSyncEnabled: Bool,
            allSourcesIsEmpty: Bool,
            hasAnySourceOnDisk: () -> Bool,
            save: (_ allowBootstrapInsert: Bool) -> Bool
        ) -> Bool? {
            if !loadedGroupsIsEmpty {                                   // 735
                groupsNeedBootstrap = false                             // 736
                return nil
            } else {                                                    // 754
                let looksLikeMirroringReset = isCloudSyncEnabled        // 760
                    && allSourcesIsEmpty && hasAnySourceOnDisk()        // 761
                groupsNeedBootstrap = !looksLikeMirroringReset          // 762
                if !allSourcesIsEmpty {                                 // 779
                    persistGroups(save: save)                           // 780
                }
                return looksLikeMirroringReset
            }
        }

        /// 1408-1425 (persistGroups).
        mutating func persistGroups(save: (_ allowBootstrapInsert: Bool) -> Bool) {
            if save(groupsNeedBootstrap) {                              // 1421-1422
                groupsNeedBootstrap = false                             // 1423
            }
        }

        /// 221-241 (resetAllState).
        mutating func resetAllState() {
            groupsNeedBootstrap = false                                 // 234
        }
    }

    /// The store-side half (collection store `save`): an insert into an
    /// empty table is refused without the permission; otherwise the save
    /// succeeds unless it fails for an unrelated reason.
    private struct StoreModel {
        var isEmpty: Bool
        var allowFlagsSeen: [Bool] = []

        mutating func save(collectionsIsEmpty: Bool, allowBootstrapInsert: Bool, failure: Bool) -> Bool {
            allowFlagsSeen.append(allowBootstrapInsert)
            if isEmpty && !collectionsIsEmpty && !allowBootstrapInsert { return false }
            if failure { return false }
            isEmpty = collectionsIsEmpty
            return true
        }
    }

    /// Linear congruential generator (Knuth's MMIX constants).
    private struct Generator {
        var state: UInt64

        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state >> 33
        }

        mutating func bool() -> Bool { next() % 2 == 0 }
        mutating func below(_ bound: UInt64) -> UInt64 { next() % bound }
    }

    @Test("Matches the original service logic over generated operation sequences")
    func differential() {
        var generator = Generator(state: 0x5EED_C0DE_2026)
        var grants = 0
        var resets = 0

        for sequence in 0..<400 {
            var reference = Reference()
            var bootstrap = CollectionBootstrapGuard()
            var referenceStore = StoreModel(isEmpty: generator.bool())
            var guardStore = StoreModel(isEmpty: referenceStore.isEmpty)
            var referenceProbes = 0
            var guardProbes = 0

            #expect(bootstrap.allowsInsertIntoEmptyStore == reference.groupsNeedBootstrap)

            let steps = 1 + Int(generator.below(12))
            for step in 0..<steps {
                let label = "sequence \(sequence) step \(step)"
                switch generator.below(4) {
                case 0, 1:
                    // Startup: setupGroups.
                    let sync = generator.bool()
                    let noSources = generator.bool()
                    let onDisk = generator.bool()
                    let failure = generator.below(5) == 0
                    let rowsFound = !referenceStore.isEmpty

                    let expected = reference.setupGroups(
                        loadedGroupsIsEmpty: !rowsFound,
                        isCloudSyncEnabled: sync,
                        allSourcesIsEmpty: noSources,
                        hasAnySourceOnDisk: {
                            referenceProbes += 1
                            return onDisk
                        },
                        save: { allow in
                            referenceStore.save(collectionsIsEmpty: false, allowBootstrapInsert: allow, failure: failure)
                        }
                    )

                    // The same block written with the new type.
                    var actual: Bool?
                    if rowsFound {
                        bootstrap.storeHadCollections()
                    } else {
                        func probe() -> Bool {
                            guardProbes += 1
                            return onDisk
                        }
                        actual = bootstrap.storeWasEmpty(
                            syncEnabled: sync,
                            hasLoadedSources: !noSources,
                            sourcesOnDisk: probe()
                        )
                        if !noSources {
                            let saved = guardStore.save(
                                collectionsIsEmpty: false,
                                allowBootstrapInsert: bootstrap.allowsInsertIntoEmptyStore,
                                failure: failure
                            )
                            bootstrap.saveFinished(succeeded: saved)
                        }
                    }
                    #expect(actual == expected, "\(label)")
                    if actual == true { resets += 1 }
                    if bootstrap.allowsInsertIntoEmptyStore { grants += 1 }

                case 2:
                    // Any later mutation: persistGroups.
                    let collectionsIsEmpty = generator.below(6) == 0
                    let failure = generator.below(5) == 0
                    // Now and then the table is emptied underneath (reset).
                    if generator.below(4) == 0 {
                        referenceStore.isEmpty = true
                        guardStore.isEmpty = true
                    }

                    reference.persistGroups(save: { allow in
                        referenceStore.save(collectionsIsEmpty: collectionsIsEmpty, allowBootstrapInsert: allow, failure: failure)
                    })

                    let saved = guardStore.save(
                        collectionsIsEmpty: collectionsIsEmpty,
                        allowBootstrapInsert: bootstrap.allowsInsertIntoEmptyStore,
                        failure: failure
                    )
                    bootstrap.saveFinished(succeeded: saved)

                default:
                    reference.resetAllState()
                    bootstrap.reset()
                }

                #expect(bootstrap.allowsInsertIntoEmptyStore == reference.groupsNeedBootstrap, "\(label)")
                #expect(guardStore.isEmpty == referenceStore.isEmpty, "\(label)")
                #expect(guardStore.allowFlagsSeen == referenceStore.allowFlagsSeen, "\(label)")
                #expect(guardProbes == referenceProbes, "\(label)")
            }
        }

        // The generator must have reached both outcomes for the comparison
        // to mean anything.
        #expect(grants > 0)
        #expect(resets > 0)
    }
}
