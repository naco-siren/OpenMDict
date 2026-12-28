//
//  LookupCountService.swift
//  OpenMDict-iOS
//
//  Per-context trophy lookup counts: how many lookups were made in a
//  dictionary ("d:{dictId}") or in a group ("g:{groupId}").
//
//  Storage is `PadReaderData.CounterStore` on this app's existing
//  `LookupCountRecord` entity — an in-memory cache with deferred, max-merged
//  persistence. Trophy counters only go up and survive history deletion.
//  This file names the keys and keeps the dictId/groupId spelling the rest
//  of the app uses.
//

import Foundation
import PadReaderData

// MARK: - Shared counter store

extension CounterSchema {
    /// The `LookupCountRecord` entity of `OpenMDict_iOS.xcdatamodeld`. These
    /// names are also the CloudKit record type and field names, so they
    /// must never change.
    nonisolated static let openMDict = CounterSchema(
        entityName: "LookupCountRecord",
        keyAttribute: "contextKey",
        countAttribute: "count",
        updatedAtAttribute: "updatedAt"
    )
}

extension CounterStore {
    /// Every trophy counter of the app. `LookupCountService` and
    /// `BookmarkCountService` each own a family of key prefixes in it.
    static let trophies = CounterStore(schema: .openMDict, persistence: CoreDataStack.shared)
}

// MARK: - Service

final class LookupCountService {

    static let shared = LookupCountService()

    private var store: CounterStore { .trophies }

    private init() {}

    // MARK: - Reset

    /// Discard all in-memory state.  Called during iCloud nuclear reset
    /// after the CoreData store has been deleted and recreated.
    func resetCaches() {
        store.resetCaches()
    }

    // MARK: - Public API

    /// Increment the trophy counter for a context.
    /// Trophy counters are monotonically increasing and survive history deletion.
    func incrementLookupCount(contextDictId: String?, contextGroupId: String?) {
        guard let key = Self.contextKey(dictId: contextDictId, groupId: contextGroupId) else { return }
        store.increment(key)
    }

    /// Get the trophy counter for a context.
    func lookupCount(contextDictId: String?, contextGroupId: String?) -> Int {
        guard let key = Self.contextKey(dictId: contextDictId, groupId: contextGroupId) else { return 0 }
        return Int(store.count(for: key))
    }

    /// All per-dictionary lookup trophy counts. Key = dictId (prefix stripped).
    func allDictLookupCounts() -> [String: Int64] {
        store.counts(withPrefix: Self.dictPrefix)
    }

    /// Return the top N groups by trophy count, sorted descending by count.
    /// Each entry is `(groupId: String, count: Int64)`.
    /// The "all" (default) group is always included (even if count is 0),
    /// competing fairly with user groups for ranking position.
    func topGroups(limit: Int) -> [(groupId: String, count: Int64)] {
        var allGroups: [(groupId: String, count: Int64)] = store.counts(withPrefix: Self.groupPrefix)
            .map { (groupId: $0.key, count: $0.value) }

        // Ensure the "all" group is always present
        if !allGroups.contains(where: { $0.groupId == "all" }) {
            allGroups.append(("all", 0))
        }

        // Sort by count descending; stable sort preserves insertion order for ties
        allGroups.sort { $0.count > $1.count }

        return Array(allGroups.prefix(limit))
    }

    // MARK: - Key Building

    private static let dictPrefix = "d:"
    private static let groupPrefix = "g:"

    /// Build the context key from dict/group IDs.
    /// Exactly one parameter should be non-nil.
    private static func contextKey(dictId: String?, groupId: String?) -> String? {
        if let dictId { return dictPrefix + dictId }
        if let groupId { return groupPrefix + groupId }
        return nil
    }
}
