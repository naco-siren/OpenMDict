//
//  CollectionBootstrapGuard.swift
//  PadReaderCore
//
//  Decides whether the next save may insert collections into a store that
//  holds none.
//
//  Why: an empty collection table has two very different causes. On a first
//  launch nothing was ever stored, and the default collection the app has
//  just created in memory must be inserted. During a CloudKit mirroring
//  reset every mirrored row is purged before the zone is imported again;
//  the collections are about to come back with their original ids, and
//  inserting fresh ones in the meantime would create second records for the
//  same collections, which de-duplication could then resolve by deleting
//  the originals on every device.
//
//  The store cannot tell the two apart, so it refuses to insert into an
//  empty table unless the caller says it may. This guard holds that
//  permission: it is granted only when startup found the table empty and
//  nothing suggests a reset, and it is spent by the first save that
//  succeeds, so that a table found empty later is treated as a reset.
//

import Foundation

public struct CollectionBootstrapGuard: Equatable, Sendable {

    /// Whether the next save may insert collections into an empty store.
    /// Pass it to the store as its bootstrap-insert permission, then report
    /// the outcome with `saveFinished(succeeded:)`.
    public private(set) var allowsInsertIntoEmptyStore: Bool

    /// A guard that does not permit inserting into an empty store. The
    /// permission is only ever granted by `storeWasEmpty`.
    public init() {
        allowsInsertIntoEmptyStore = false
    }

    /// Startup found stored collections: there is nothing to bootstrap, and
    /// an empty table seen from now on is a reset.
    public mutating func storeHadCollections() {
        allowsInsertIntoEmptyStore = false
    }

    /// Startup found no stored collections.
    ///
    /// With sync enabled, an empty table while no source is loaded and
    /// sources are still on disk is the signature of a mirroring reset that
    /// was interrupted before the re-import (the app was terminated in
    /// between): the collections will return with the import and must not
    /// be created again under new ids. In every other case this is a first
    /// launch and the insert is permitted.
    ///
    /// - Parameters:
    ///   - syncEnabled: Collections are mirrored to CloudKit.
    ///   - hasLoadedSources: At least one source is loaded in memory.
    ///   - sourcesOnDisk: Whether any source is stored on disk. Evaluated at
    ///     most once, and only when sync is enabled and no source is
    ///     loaded, because answering it may mean listing a directory.
    /// - Returns: `true` when this looks like a mirroring reset, in which
    ///   case inserting into the empty store stays forbidden.
    @discardableResult
    public mutating func storeWasEmpty(
        syncEnabled: Bool,
        hasLoadedSources: Bool,
        sourcesOnDisk: @autoclosure () -> Bool
    ) -> Bool {
        let looksLikeMirroringReset = syncEnabled && !hasLoadedSources && sourcesOnDisk()
        allowsInsertIntoEmptyStore = !looksLikeMirroringReset
        return looksLikeMirroringReset
    }

    /// Reports the outcome of a save that was given
    /// `allowsInsertIntoEmptyStore`. A successful save spends the
    /// permission; a refused or failed one leaves it as it was, so the next
    /// attempt may still bootstrap.
    public mutating func saveFinished(succeeded: Bool) {
        if succeeded {
            allowsInsertIntoEmptyStore = false
        }
    }

    /// Forgets the permission, for when all in-memory state is discarded.
    public mutating func reset() {
        allowsInsertIntoEmptyStore = false
    }
}
