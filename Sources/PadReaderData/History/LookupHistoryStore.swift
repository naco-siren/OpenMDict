//
//  LookupHistoryStore.swift
//  PadReaderData
//
//  Which entries the user has looked up, when, how often, and in which
//  scope — kept in the app's Core Data store.
//
//  There is one record per (entry, scope): looking the same entry up again
//  in the same scope updates that record's time and count instead of adding
//  another.
//
//  The in-memory cache is the single source of truth for reads. A lookup
//  updates the cache at once and is written to Core Data later (see
//  `DeferredFlush`); deletions are applied to Core Data immediately.
//  `revision` changes after every mutation, local or remote.
//
//  Three rules keep the cache and the store from disagreeing:
//
//  - Background work runs in the order it was asked for. A clear that
//    follows a flush removes what the flush wrote; lookups made after a
//    clear are written after it and survive.
//  - A flush adds this store's new lookups to the count that is stored,
//    rather than overwriting it. The app, an extension of the app and
//    other devices may all be counting lookups of the same entry.
//  - A lookup stays in the cache from the moment it is recorded until its
//    save has finished, whatever is re-read from the store in between.
//

import Combine
@preconcurrency import CoreData
import Foundation
import os
import PadReaderCore

// MARK: - Schema

/// Names of the history entity and its attributes in the app's model.
public struct LookupHistorySchema: Sendable, Equatable {

    public var entityName: String
    /// String attribute holding `EntryReference.sourceID`.
    public var sourceIDAttribute: String
    /// String attribute holding `EntryReference.key`.
    public var keyAttribute: String
    /// Date attribute: when the entry was first looked up in this scope.
    public var firstLookedUpAtAttribute: String
    /// Date attribute: when it was last looked up in this scope.
    public var lastLookedUpAtAttribute: String
    /// Integer attribute: how many times.
    public var countAttribute: String
    /// Optional string attribute: the source id of a `.source` scope.
    public var scopeSourceIDAttribute: String
    /// Optional string attribute: the collection id of a `.collection` scope.
    public var scopeCollectionIDAttribute: String

    public init(
        entityName: String = "Lookup",
        sourceIDAttribute: String = "sourceID",
        keyAttribute: String = "entryKey",
        firstLookedUpAtAttribute: String = "firstLookedUpAt",
        lastLookedUpAtAttribute: String = "lastLookedUpAt",
        countAttribute: String = "lookupCount",
        scopeSourceIDAttribute: String = "scopeSourceID",
        scopeCollectionIDAttribute: String = "scopeCollectionID"
    ) {
        self.entityName = entityName
        self.sourceIDAttribute = sourceIDAttribute
        self.keyAttribute = keyAttribute
        self.firstLookedUpAtAttribute = firstLookedUpAtAttribute
        self.lastLookedUpAtAttribute = lastLookedUpAtAttribute
        self.countAttribute = countAttribute
        self.scopeSourceIDAttribute = scopeSourceIDAttribute
        self.scopeCollectionIDAttribute = scopeCollectionIDAttribute
    }
}

// MARK: - Value types

/// One history record, detached from Core Data.
public struct LookupHistoryRecord: Sendable {

    /// Identifies the stored record for `delete(objectID:)`. `nil` until the
    /// record has been written to Core Data.
    public let objectID: NSManagedObjectID?
    public let entry: EntryReference
    /// The scope the lookups happened in, if any.
    public let scope: LookupScope?
    public let firstLookedUpAt: Date
    public let lastLookedUpAt: Date
    public let count: Int
}

/// What is known about an entry across every scope.
public struct LookupSummary: Sendable, Equatable {
    /// The most recent lookup in any scope.
    public let lastLookedUpAt: Date
    /// Lookups in all scopes added together.
    public let count: Int
}

// MARK: - Store

@MainActor
public final class LookupHistoryStore {

    /// Incremented after every change to the cache, local or remote.
    @Published public private(set) var revision: UInt = 0

    public let schema: LookupHistorySchema

    private let persistence: any PersistenceProviding

    /// A record's identity: the entry plus the scope columns as stored
    /// ("" where the column is empty).
    private struct Key: Hashable, Sendable {
        let entry: EntryReference
        let scopeSourceID: String
        let scopeCollectionID: String
    }

    private struct Cached: Sendable {
        var objectID: NSManagedObjectID?
        let entry: EntryReference
        var firstLookedUpAt: Date
        var lastLookedUpAt: Date
        var count: Int
        /// The scope columns exactly as stored; at most one is normally set.
        let scopeSourceID: String?
        let scopeCollectionID: String?

        var scope: LookupScope? {
            if let id = scopeSourceID, !id.isEmpty { return .source(id) }
            if let id = scopeCollectionID, !id.isEmpty { return .collection(id) }
            return nil
        }

        var record: LookupHistoryRecord {
            LookupHistoryRecord(
                objectID: objectID, entry: entry, scope: scope,
                firstLookedUpAt: firstLookedUpAt, lastLookedUpAt: lastLookedUpAt, count: count
            )
        }
    }

    /// What one flush writes for one record.
    private struct Write: Sendable {
        let key: Key
        let cached: Cached
        /// Lookups recorded since the record was last handed to a save.
        let increments: Int
    }

    /// The single source of truth for reads once populated.
    private var cache: [Key: Cached] = [:]
    private var isCachePopulated = false
    /// Lookups not yet handed to a save, per record.
    private var pending: [Key: Int] = [:]
    /// Lookups handed to a save that has not finished, per record.
    private var inFlight: [Key: Int] = [:]
    /// The last piece of background work; each new piece waits for it.
    private var writeChain: Task<Void, Never>?

    private var deferredFlush: DeferredFlush!
    private var remoteChangeCancellable: AnyCancellable?

    private nonisolated static let logger = Logger(subsystem: "PadReader", category: "History")

    public init(schema: LookupHistorySchema = LookupHistorySchema(), persistence: any PersistenceProviding) {
        self.schema = schema
        self.persistence = persistence

        deferredFlush = DeferredFlush { [weak self] in self?.flush() }

        // Records synced from another device: reload from Core Data.
        remoteChangeCancellable = persistence.remoteChanges
            .debounce(for: .milliseconds(500), scheduler: DispatchQueue.main)
            .sink { [weak self] in
                self?.reloadCache()
            }
    }

    /// Discard all in-memory state, e.g. after the app replaced its store.
    public func resetCaches() {
        deferredFlush.cancel()
        cache.removeAll()
        pending.removeAll()
        isCachePopulated = false
        revision &+= 1
    }

    // MARK: - Record

    /// Records one lookup of `entry` made in `scope`.
    public func record(_ entry: EntryReference, scope: LookupScope?, at date: Date = Date()) {
        ensureCachePopulated()

        let (scopeSourceID, scopeCollectionID) = Self.columns(for: scope)
        let key = Key(
            entry: entry,
            scopeSourceID: scopeSourceID ?? "",
            scopeCollectionID: scopeCollectionID ?? ""
        )

        if var existing = cache[key] {
            existing.lastLookedUpAt = date
            existing.count += 1
            cache[key] = existing
        } else {
            cache[key] = Cached(
                objectID: nil,
                entry: entry,
                firstLookedUpAt: date,
                lastLookedUpAt: date,
                count: 1,
                scopeSourceID: scopeSourceID,
                scopeCollectionID: scopeCollectionID
            )
        }

        pending[key, default: 0] += 1
        deferredFlush.schedule(backlog: pending.count)
        revision &+= 1
    }

    // MARK: - Read

    /// Records made in `scope`, most recent first. `nil` returns every
    /// record, in every scope.
    public func records(in scope: LookupScope?) -> [LookupHistoryRecord] {
        ensureCachePopulated()

        let matching: [Cached]
        switch scope {
        case .source(let id):
            matching = cache.values.filter { ($0.scopeSourceID ?? "") == id }
        case .collection(let id):
            matching = cache.values.filter { ($0.scopeCollectionID ?? "") == id }
        case nil:
            matching = Array(cache.values)
        }
        return matching
            .sorted { $0.lastLookedUpAt > $1.lastLookedUpAt }
            .map(\.record)
    }

    /// One record per entry — its most recent, whatever the scope — most
    /// recent first.
    public func latestRecordPerEntry() -> [LookupHistoryRecord] {
        ensureCachePopulated()

        var seen = Set<EntryReference>()
        return cache.values
            .sorted { $0.lastLookedUpAt > $1.lastLookedUpAt }
            .filter { seen.insert($0.entry).inserted }
            .map(\.record)
    }

    /// How many times `entry` has been looked up, in all scopes together.
    public func totalCount(for entry: EntryReference) -> Int {
        ensureCachePopulated()
        return cache.values
            .filter { $0.entry == entry }
            .reduce(0) { $0 + $1.count }
    }

    /// `totalCount(for:)` as a publisher: emits the current value, then
    /// again whenever it changes.
    public func totalCountPublisher(for entry: EntryReference) -> AnyPublisher<Int, Never> {
        $revision
            .map { [weak self] _ in self?.totalCount(for: entry) ?? 0 }
            .removeDuplicates()
            .eraseToAnyPublisher()
    }

    /// Summaries for several entries at once. Entries that were never looked
    /// up are absent from the result.
    public func summaries(for entries: [EntryReference]) -> [EntryReference: LookupSummary] {
        guard !entries.isEmpty else { return [:] }
        ensureCachePopulated()

        let wanted = Set(entries)
        var result: [EntryReference: LookupSummary] = [:]
        for cached in cache.values where wanted.contains(cached.entry) {
            if let existing = result[cached.entry] {
                result[cached.entry] = LookupSummary(
                    lastLookedUpAt: max(existing.lastLookedUpAt, cached.lastLookedUpAt),
                    count: existing.count + cached.count
                )
            } else {
                result[cached.entry] = LookupSummary(
                    lastLookedUpAt: cached.lastLookedUpAt, count: cached.count
                )
            }
        }
        return result
    }

    // MARK: - Delete

    /// Deletes one stored record — and any duplicates of it that sync left
    /// behind. Does nothing if it is already gone.
    public func delete(objectID: NSManagedObjectID) {
        ensureCachePopulated()

        let key = cache.first(where: { $0.value.objectID == objectID })?.key
        if let key {
            cache.removeValue(forKey: key)
            pending.removeValue(forKey: key)
        }

        let context = persistence.viewContext
        do {
            // `existingObject(with:)`, not `object(with:)`: the latter returns
            // a fault for a record that was deleted meanwhile (by sync, or by
            // an app's own clean-up), and saving that raises an Objective-C
            // exception Swift cannot catch.
            if let object = try? context.existingObject(with: objectID) {
                context.delete(object)
            }
            if let key {
                let request = NSFetchRequest<NSManagedObject>(entityName: schema.entityName)
                request.predicate = Self.predicate(
                    entry: key.entry, scopeSourceID: key.scopeSourceID,
                    scopeCollectionID: key.scopeCollectionID, schema: schema
                )
                for duplicate in try context.fetch(request) where !duplicate.isDeleted {
                    context.delete(duplicate)
                }
            }
            if context.hasChanges {
                try context.save()
            }
        } catch {
            Self.logger.failure("delete", error)
            context.rollback()
        }

        revision &+= 1
    }

    /// Deletes every record made in `scope`.
    public func clear(scope: LookupScope) {
        let attribute: String
        let id: String
        switch scope {
        case .source(let sourceID):
            attribute = schema.scopeSourceIDAttribute
            id = sourceID
        case .collection(let collectionID):
            attribute = schema.scopeCollectionIDAttribute
            id = collectionID
        }
        // An empty id is how "no scope" is stored; it names no scope to clear.
        guard !id.isEmpty else { return }

        ensureCachePopulated()
        switch scope {
        case .source: removeFromCache { $0.scopeSourceID == id }
        case .collection: removeFromCache { $0.scopeCollectionID == id }
        }

        batchDelete(matching: (attribute, id))
        revision &+= 1
    }

    /// Deletes all history.
    public func clearAll() {
        ensureCachePopulated()

        cache.removeAll()
        pending.removeAll()
        deferredFlush.cancel()

        batchDelete(matching: nil)
        revision &+= 1
    }

    private func removeFromCache(where matches: (Key) -> Bool) {
        for key in cache.keys.filter(matches) {
            cache.removeValue(forKey: key)
            pending.removeValue(forKey: key)
        }
    }

    /// Deletes the records whose `attribute` equals `value`, or all records.
    /// Runs after any flush that is already under way, so it also removes
    /// what that flush writes.
    private func batchDelete(matching filter: (attribute: String, value: String)?) {
        let background = persistence.newBackgroundContext()
        let viewContext = persistence.viewContext
        let entityName = schema.entityName

        enqueue {
            do {
                try await background.perform(schedule: .immediate) {
                    let request = NSFetchRequest<NSFetchRequestResult>(entityName: entityName)
                    if let filter {
                        request.predicate = NSPredicate(format: "%K == %@", filter.attribute, filter.value)
                    }
                    let batchDelete = NSBatchDeleteRequest(fetchRequest: request)
                    batchDelete.resultType = .resultTypeObjectIDs

                    let result = try background.execute(batchDelete) as? NSBatchDeleteResult
                    if let objectIDs = result?.result as? [NSManagedObjectID] {
                        NSManagedObjectContext.mergeChanges(
                            fromRemoteContextSave: [NSDeletedObjectsKey: objectIDs],
                            into: [viewContext]
                        )
                    }
                }
            } catch {
                Self.logger.failure("batch delete", error)
            }
        }
    }

    // MARK: - Cache

    private func ensureCachePopulated() {
        guard !isCachePopulated else { return }
        populateCache()
        isCachePopulated = true
    }

    /// Reload from Core Data after a remote change.
    ///
    /// This must not flush. A background save posts a remote-change
    /// notification of its own (persistent history tracking reports local
    /// saves too), which would call back into here and loop. Instead, every
    /// record with lookups that are not saved yet — waiting, or in a save
    /// that has not finished — is carried over and combined with what was
    /// read.
    private func reloadCache() {
        guard isCachePopulated else { return }

        let unsavedKeys = Set(pending.keys).union(inFlight.keys)
        let unsaved: [Key: Cached] = unsavedKeys.reduce(into: [:]) { result, key in
            if let cached = cache[key] { result[key] = cached }
        }

        cache.removeAll()
        populateCache()

        for (key, mine) in unsaved {
            let waiting = pending[key] ?? 0
            if let stored = cache[key] {
                // The stored count may already include lookups from elsewhere;
                // ours that are still waiting come on top of it. Lookups in a
                // save that is under way are in `mine.count` either way.
                var merged = stored
                merged.count = max(mine.count, stored.count + waiting)
                merged.lastLookedUpAt = max(mine.lastLookedUpAt, stored.lastLookedUpAt)
                merged.firstLookedUpAt = min(mine.firstLookedUpAt, stored.firstLookedUpAt)
                cache[key] = merged
            } else {
                // Not stored: either new and not saved yet, or deleted
                // elsewhere. Only the lookups that are still ours count, and
                // the record no longer has a stored identity.
                var fresh = mine
                fresh.objectID = nil
                fresh.count = max(waiting + (inFlight[key] ?? 0), 1)
                cache[key] = fresh
            }
        }

        revision &+= 1
    }

    private func populateCache() {
        let request = NSFetchRequest<NSManagedObject>(entityName: schema.entityName)
        do {
            for record in try persistence.viewContext.fetch(request) {
                let entry = EntryReference(
                    sourceID: record.value(forKey: schema.sourceIDAttribute) as? String ?? "",
                    key: record.value(forKey: schema.keyAttribute) as? String ?? ""
                )
                let scopeSourceID = record.value(forKey: schema.scopeSourceIDAttribute) as? String
                let scopeCollectionID = record.value(forKey: schema.scopeCollectionIDAttribute) as? String
                let key = Key(
                    entry: entry,
                    scopeSourceID: scopeSourceID ?? "",
                    scopeCollectionID: scopeCollectionID ?? ""
                )
                let loaded = Cached(
                    objectID: record.objectID,
                    entry: entry,
                    firstLookedUpAt: record.value(forKey: schema.firstLookedUpAtAttribute) as? Date ?? Date(),
                    lastLookedUpAt: record.value(forKey: schema.lastLookedUpAtAttribute) as? Date ?? Date(),
                    count: (record.value(forKey: schema.countAttribute) as? NSNumber)?.intValue ?? 0,
                    scopeSourceID: scopeSourceID,
                    scopeCollectionID: scopeCollectionID
                )
                if var existing = cache[key] {
                    // Sync can leave two records for one (entry, scope) until
                    // the app merges them. Show them as the one they will
                    // become: the larger count, the widest time span.
                    existing.count = max(existing.count, loaded.count)
                    existing.lastLookedUpAt = max(existing.lastLookedUpAt, loaded.lastLookedUpAt)
                    existing.firstLookedUpAt = min(existing.firstLookedUpAt, loaded.firstLookedUpAt)
                    cache[key] = existing
                } else {
                    cache[key] = loaded
                }
            }
        } catch {
            Self.logger.failure("load", error)
        }
    }

    // MARK: - Persistence

    /// Writes every pending lookup to Core Data now. Returns immediately;
    /// the save runs on a background context.
    public func flush() {
        deferredFlush.cancel()

        guard !pending.isEmpty else { return }
        let writes: [Write] = pending.compactMap { key, increments in
            cache[key].map { Write(key: key, cached: $0, increments: increments) }
        }
        pending.removeAll()
        guard !writes.isEmpty else { return }

        for write in writes {
            inFlight[write.key, default: 0] += write.increments
        }

        let background = persistence.newBackgroundContext()
        let schema = schema

        enqueue { [weak self] in
            do {
                try await background.perform(schedule: .immediate) {
                    for write in writes {
                        let cached = write.cached
                        let request = NSFetchRequest<NSManagedObject>(entityName: schema.entityName)
                        request.predicate = Self.predicate(
                            entry: cached.entry,
                            scopeSourceID: cached.scopeSourceID ?? "",
                            scopeCollectionID: cached.scopeCollectionID ?? "",
                            schema: schema
                        )
                        request.fetchLimit = 1

                        if let existing = try background.fetch(request).first {
                            // Add our lookups to whatever is stored now.
                            let storedCount = (existing.value(forKey: schema.countAttribute) as? NSNumber)?.intValue ?? 0
                            let storedLast = existing.value(forKey: schema.lastLookedUpAtAttribute) as? Date
                            existing.setValue(
                                Self.storable(storedCount + write.increments), forKey: schema.countAttribute
                            )
                            existing.setValue(
                                storedLast.map { max($0, cached.lastLookedUpAt) } ?? cached.lastLookedUpAt,
                                forKey: schema.lastLookedUpAtAttribute
                            )
                        } else if cached.objectID == nil {
                            let record = NSEntityDescription.insertNewObject(
                                forEntityName: schema.entityName, into: background
                            )
                            record.setValue(cached.entry.key, forKey: schema.keyAttribute)
                            record.setValue(cached.entry.sourceID, forKey: schema.sourceIDAttribute)
                            record.setValue(cached.scopeSourceID, forKey: schema.scopeSourceIDAttribute)
                            record.setValue(cached.scopeCollectionID, forKey: schema.scopeCollectionIDAttribute)
                            record.setValue(cached.firstLookedUpAt, forKey: schema.firstLookedUpAtAttribute)
                            record.setValue(cached.lastLookedUpAt, forKey: schema.lastLookedUpAtAttribute)
                            record.setValue(Self.storable(cached.count), forKey: schema.countAttribute)
                        }
                        // Otherwise the record was stored when this lookup
                        // was made and is gone now: it was deleted in the
                        // meantime, and is not brought back.
                    }
                    if background.hasChanges {
                        try background.save()
                    }
                }
                await MainActor.run { [weak self] in
                    self?.flushFinished(writes, succeeded: true)
                }
            } catch {
                Self.logger.failure("save", error)
                await MainActor.run { [weak self] in
                    self?.flushFinished(writes, succeeded: false)
                }
            }
        }
    }

    private func flushFinished(_ writes: [Write], succeeded: Bool) {
        for write in writes {
            let remaining = (inFlight[write.key] ?? 0) - write.increments
            inFlight[write.key] = remaining > 0 ? remaining : nil
        }

        if succeeded {
            deferredFlush.flushSucceeded()
            // Records created by this save now have ids: remember them so
            // they can be deleted individually.
            backfillObjectIDs(for: writes.map(\.key))
        } else {
            // Hand the lookups back so the next flush retries them — unless
            // their record was deleted while the save was under way.
            for write in writes where cache[write.key] != nil {
                pending[write.key, default: 0] += write.increments
            }
            if !pending.isEmpty {
                deferredFlush.scheduleRetry()
            }
        }
    }

    private func backfillObjectIDs(for keys: [Key]) {
        let context = persistence.viewContext
        for key in keys {
            guard let cached = cache[key], cached.objectID == nil else { continue }
            let request = NSFetchRequest<NSManagedObject>(entityName: schema.entityName)
            request.predicate = Self.predicate(
                entry: key.entry,
                scopeSourceID: key.scopeSourceID,
                scopeCollectionID: key.scopeCollectionID,
                schema: schema
            )
            request.fetchLimit = 1
            if let record = try? context.fetch(request).first {
                cache[key]?.objectID = record.objectID
            }
        }
    }

    /// Runs `operation` after every piece of background work asked for
    /// before it.
    private func enqueue(_ operation: @escaping @Sendable () async -> Void) {
        let previous = writeChain
        writeChain = Task.detached {
            await previous?.value
            await operation()
        }
    }

    /// Returns once every flush and deletion asked for so far has finished.
    func waitForPendingWrites() async {
        await writeChain?.value
    }

    // MARK: - Helpers

    /// A count as stored. The attribute may be 32 bits wide; a count beyond
    /// that stays at the largest value instead of wrapping around.
    private nonisolated static func storable(_ count: Int) -> NSNumber {
        NSNumber(value: Int32(clamping: count))
    }

    /// The two scope columns for a scope: (source id, collection id).
    private nonisolated static func columns(for scope: LookupScope?) -> (String?, String?) {
        switch scope {
        case .source(let id): return (id, nil)
        case .collection(let id): return (nil, id)
        case nil: return (nil, nil)
        }
    }

    /// Matches the record(s) for an entry in a scope. An empty scope column
    /// may be stored as NULL or as an empty string; both count as "none".
    private nonisolated static func predicate(
        entry: EntryReference,
        scopeSourceID: String,
        scopeCollectionID: String,
        schema: LookupHistorySchema
    ) -> NSPredicate {
        func scopeColumn(_ attribute: String, _ value: String) -> NSPredicate {
            value.isEmpty
                ? NSPredicate(format: "%K == nil OR %K == %@", attribute, attribute, "")
                : NSPredicate(format: "%K == %@", attribute, value)
        }
        return NSCompoundPredicate(andPredicateWithSubpredicates: [
            NSPredicate(format: "%K == %@", schema.keyAttribute, entry.key),
            NSPredicate(format: "%K == %@", schema.sourceIDAttribute, entry.sourceID),
            scopeColumn(schema.scopeSourceIDAttribute, scopeSourceID),
            scopeColumn(schema.scopeCollectionIDAttribute, scopeCollectionID),
        ])
    }
}
