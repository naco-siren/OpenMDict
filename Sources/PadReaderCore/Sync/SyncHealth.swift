//
//  SyncHealth.swift
//  PadReaderCore
//
//  What a library shows about the sync of its sources' files: the state of
//  one source, and the health of many of them in one sign.
//
//  Why two types: a source can be too large to sync for good, which is a
//  state of its own next to that source, and a failure in the sign that
//  stands for several. An account that cannot be reached for a while says
//  nothing about any one source, so it exists in the sign only.
//
//  Everything here is a pure function of values. The caller reads the
//  records and asks the account.
//

import Foundation

/// How the files of one source stand with the sync service.
public enum SourceSyncState: Sendable, Equatable {
    /// The service has them.
    case synced
    /// They are waiting to be sent or fetched, or on their way.
    case pending
    /// The service does not take files of their size. They stay on this
    /// device.
    case tooLarge
    /// Sending or fetching them failed.
    case failed

    /// What to show for one source.
    ///
    /// A source whose files are on their way is pending whatever its record
    /// says, and so is one that is synced but not in this device's library
    /// yet: its files are still to come.
    ///
    /// - Parameters:
    ///   - recorded: The state in the source's record, or nil when the
    ///     record holds one this version does not know.
    ///   - isTransferring: Whether its files are on their way now.
    ///   - isInLibrary: Whether this device's library holds the source.
    ///     Asked only about a source recorded as synced.
    public static func shown(
        recorded: SourceSyncState?,
        isTransferring: Bool,
        isInLibrary: @autoclosure () -> Bool
    ) -> SourceSyncState {
        guard !isTransferring, let recorded else { return .pending }
        if recorded == .synced, !isInLibrary() { return .pending }
        return recorded
    }
}

/// How the sync of several sources goes, from the best to the worst.
public enum SyncHealth: Comparable, Sendable {
    /// Everything is synced.
    case healthy
    /// Some files are waiting or on their way.
    case syncing
    /// The service cannot be reached for now.
    case interrupted
    /// The account cannot be used, or at least one source failed or is too
    /// large.
    case failed

    /// What one source adds to the health of several.
    ///
    /// Its record decides first: a failure counts although the files are on
    /// their way again, unlike in `SourceSyncState.shown`. A source without
    /// a known state counts only while its files are on their way.
    public init(recorded: SourceSyncState?, isTransferring: Bool) {
        switch recorded {
        case .failed?, .tooLarge?: self = .failed
        case .pending?: self = .syncing
        case .synced?, nil: self = isTransferring ? .syncing : .healthy
        }
    }

    // MARK: Signs for several sources

    /// The sign of one collection: the worst of its sources. The account
    /// does not count, because the sign says how the collection's own
    /// sources stand.
    ///
    /// - Parameter sources: A part for each source of the collection that
    ///   has a record.
    public static func ofCollection(_ sources: some Sequence<SyncHealth>) -> SyncHealth {
        worst(of: sources)
    }

    /// The sign for every source of the library: the worst of them over
    /// the state of the account. Nil while that state is not known. The
    /// sources are not looked at when the account cannot be used.
    ///
    /// - Parameters:
    ///   - sources: A part for each source that has a record, whether this
    ///     device holds the source or not.
    ///   - account: What the account alone says, or nil when it is not
    ///     known.
    public static func ofAllSources<Parts: Sequence<SyncHealth>>(
        _ sources: @autoclosure () -> Parts,
        account: SyncHealth?
    ) -> SyncHealth? {
        guard let account else { return nil }
        if account == .failed { return account }
        return worst(of: sources(), startingAt: account)
    }

    /// The sign for the collections the user made: the worst of their
    /// signs over the state of the account, or over healthy while that
    /// state is not known.
    ///
    /// - Parameters:
    ///   - collections: The sign of each collection the user made.
    ///   - account: What the account alone says, or nil when it is not
    ///     known.
    public static func ofUserCollections(
        _ collections: some Sequence<SyncHealth>,
        account: SyncHealth?
    ) -> SyncHealth {
        worst(of: collections, startingAt: account ?? .healthy)
    }

    /// The worst of `parts`, or `baseline` when none is worse. Stops at the
    /// first failure.
    static func worst(
        of parts: some Sequence<SyncHealth>,
        startingAt baseline: SyncHealth = .healthy
    ) -> SyncHealth {
        var worst = baseline
        if worst == .failed { return worst }
        for part in parts where part > worst {
            worst = part
            if worst == .failed { break }
        }
        return worst
    }
}
