//
//  LookupHistoryService.swift
//  OpenMDict-iOS
//
//  Lookup history: which words were looked up in which dictionary, when,
//  how often, and from which search context (a dictionary or a group).
//
//  Storage is `PadReaderData.LookupHistoryStore` on this app's existing
//  `LookupRecord` entity — an in-memory cache with deferred persistence. A
//  word is the entry key, a dictionary is the source, and the search context
//  is the lookup scope. This file names that mapping, keeps the
//  word/dictId spelling the rest of the app uses, and groups records by
//  date for the history lists.
//
//  `revision` (Combine @Published) changes after every mutation so the UI
//  can react without NotificationCenter.
//

import Combine
import CoreData
import Foundation
import PadReaderCore
import PadReaderData

/// Convenience alias for the (word, dictId) pair used throughout lookup history.
typealias WordDictPair = (word: String, dictId: String)

// MARK: - Value Types (file-scope, nonisolated)

/// Sendable value type representing a lookup history record.
/// At file scope so that Hashable conformance is nonisolated
/// (required by DiffableDataSource under `-default-isolation=MainActor`).
nonisolated struct HistoryItem: Sendable, Hashable, DateGroupable {
    let objectID: NSManagedObjectID?
    let word: String
    let dictId: String
    let dictName: String
    /// Whether the referenced dictionary exists on this device.
    /// `false` for records synced from another device whose dictionary hasn't been synced yet.
    let isDictAvailable: Bool
    let lastLookedUpAt: Date?

    var groupingDate: Date? { lastLookedUpAt }

    nonisolated func hash(into hasher: inout Hasher) {
        hasher.combine(word)
        hasher.combine(dictId)
    }

    nonisolated static func == (lhs: HistoryItem, rhs: HistoryItem) -> Bool {
        lhs.word == rhs.word && lhs.dictId == rhs.dictId
    }
}

/// A single date section with its title and records.
/// Thin wrapper around `DateSection<HistoryItem>` for API convenience.
struct HistorySection {
    let title: String
    let records: [HistoryItem]
}

// MARK: - Service

typealias LookupHistoryService = LookupHistoryStore

extension LookupHistorySchema {
    /// The `LookupRecord` entity of `OpenMDict_iOS.xcdatamodeld`. These
    /// names are also the CloudKit record type and field names, so they
    /// must never change.
    nonisolated static let openMDict = LookupHistorySchema(
        entityName: "LookupRecord",
        sourceIDAttribute: "dictId",
        keyAttribute: "word",
        firstLookedUpAtAttribute: "firstLookedUpAt",
        lastLookedUpAtAttribute: "lastLookedUpAt",
        countAttribute: "lookupCount",
        scopeSourceIDAttribute: "lookupContextDictId",
        scopeCollectionIDAttribute: "lookupContextGroupId"
    )
}

extension LookupScope {
    /// The scope for a search context. Exactly one of the two ids should be
    /// non-nil; both nil means the lookup did not come from a search.
    init?(contextDictId: String?, contextGroupId: String?) {
        if let contextDictId {
            self = .source(contextDictId)
        } else if let contextGroupId {
            self = .collection(contextGroupId)
        } else {
            return nil
        }
    }
}

extension LookupHistoryStore {

    static let shared = LookupHistoryStore(schema: .openMDict, persistence: CoreDataStack.shared)

    /// Per-(word, dictId) lookup count publisher.
    /// Emits the aggregated count across all contexts whenever it changes.
    /// Ideal for ArticleVC which tracks a single word's count.
    func lookupCountPublisher(word: String, dictId: String) -> AnyPublisher<Int, Never> {
        totalCountPublisher(for: EntryReference(sourceID: dictId, key: word))
    }

    // MARK: - Record Lookup

    /// Record a lookup. If a record with the same (word, dictId, context) exists,
    /// update `lastLookedUpAt` and increment `lookupCount`.
    /// Otherwise create a new record.
    ///
    /// Context tuple: exactly one of `lookupContextDictId` / `lookupContextGroupId` should be non-nil.
    ///
    /// Also increments the per-context trophy counter via LookupCountService (monotonically
    /// increasing, independent of history deletion).
    func recordLookup(word: String, dictId: String,
                      lookupContextDictId: String?, lookupContextGroupId: String?) {
        // Increment the CoreData-based trophy counter (deferred save).
        // When searching within a group, bump both the group AND the
        // specific dictionary that produced this result.
        LookupCountService.shared.incrementLookupCount(
            contextDictId: lookupContextDictId, contextGroupId: lookupContextGroupId
        )
        if lookupContextGroupId != nil {
            LookupCountService.shared.incrementLookupCount(
                contextDictId: dictId, contextGroupId: nil
            )
        }

        record(
            EntryReference(sourceID: dictId, key: word),
            scope: LookupScope(contextDictId: lookupContextDictId, contextGroupId: lookupContextGroupId)
        )
    }

    // MARK: - Read (Grouped by Date)

    /// Fetch history records for a specific lookup context, grouped by date category.
    ///
    /// Context tuple: exactly one of `lookupContextDictId` / `lookupContextGroupId` should be non-nil.
    func groupedHistory(lookupContextDictId: String?,
                        lookupContextGroupId: String?) -> [HistorySection] {
        groupRecordsByDate(records(
            in: LookupScope(contextDictId: lookupContextDictId, contextGroupId: lookupContextGroupId)
        ))
    }

    /// Total lookup count for a (word, dictId) pair across all contexts.
    func totalLookupCount(word: String, dictId: String) -> Int {
        totalCount(for: EntryReference(sourceID: dictId, key: word))
    }

    /// Batch-fetch lookup metadata for a list of (word, dictId) pairs.
    /// Returns a dictionary keyed by "word\0dictId" with aggregated lookup info.
    func lookupMetadata(for pairs: [WordDictPair]) -> [String: (lastDate: Date?, count: Int)] {
        let entries = pairs.map { EntryReference(sourceID: $0.dictId, key: $0.word) }
        var result: [String: (lastDate: Date?, count: Int)] = [:]
        for (entry, summary) in summaries(for: entries) {
            result["\(entry.key)\0\(entry.sourceID)"] = (lastDate: summary.lastLookedUpAt, count: summary.count)
        }
        return result
    }

    /// Fetch ALL history records across all contexts, grouped by date.
    /// Deduplicates by (word, dictId) — keeps the most recent record per pair.
    func allGroupedHistory() -> [HistorySection] {
        groupRecordsByDate(latestRecordPerEntry())
    }

    // MARK: - Delete

    /// Delete a single record by its managed object ID.
    func deleteRecord(objectID: NSManagedObjectID) {
        delete(objectID: objectID)
    }

    /// Delete ALL lookup history records across all contexts.
    func clearAllHistory() {
        clearAll()
    }

    // MARK: - Date Grouping

    /// Convert records to HistoryItems and group by date using the shared helper.
    /// Note: `dictName` and `isDictAvailable` are populated with defaults here.
    /// The UI layer resolves the actual display name from `DictMetadataService`.
    private func groupRecordsByDate(_ records: [LookupHistoryRecord]) -> [HistorySection] {
        let items = records.map { record in
            HistoryItem(
                objectID: record.objectID,
                word: record.entry.key,
                dictId: record.entry.sourceID,
                dictName: "",
                isDictAvailable: true,
                lastLookedUpAt: record.lastLookedUpAt
            )
        }
        let dateSections = groupItemsByDate(items)
        return dateSections.map { HistorySection(title: $0.title, records: $0.items) }
    }
}
