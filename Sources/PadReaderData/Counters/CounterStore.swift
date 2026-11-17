//
//  CounterStore.swift
//  PadReaderData
//
//  Named counters that only ever go up — "how many times has the user done
//  X in Y" — kept in the app's Core Data store.
//
//  The counters are independent of the records they count: deleting history
//  does not lower a lookup counter. Keys are plain strings chosen by the
//  app; a prefix convention (`kind:id`) lets one entity hold several
//  families of counters.
//
//  The in-memory cache is the single source of truth for reads. A change
//  updates the cache at once and is written to Core Data later (see
//  `DeferredFlush`). Because counters are monotonic, every merge — with
//  what is on disk, or with what another device synced — takes the larger
//  value, so a merge never lowers a counter. It cannot add up increments
//  that two writers made to the same counter at the same time: the larger
//  of the two totals wins.
//

import Combine
@preconcurrency import CoreData
import Foundation
import os

// MARK: - Schema

/// Names of the counter entity and its attributes in the app's model.
public struct CounterSchema: Sendable, Equatable {

    public var entityName: String
    /// Non-optional string attribute holding the counter's key.
    public var keyAttribute: String
    /// 64-bit integer attribute holding the count.
    public var countAttribute: String
    /// Date attribute set whenever the count is written.
    public var updatedAtAttribute: String

    public init(
        entityName: String = "Counter",
        keyAttribute: String = "key",
        countAttribute: String = "count",
        updatedAtAttribute: String = "updatedAt"
    ) {
        self.entityName = entityName
        self.keyAttribute = keyAttribute
        self.countAttribute = countAttribute
        self.updatedAtAttribute = updatedAtAttribute
    }
}

// MARK: - Store

@MainActor
public final class CounterStore {

    /// Incremented after every change to the cache, local or remote.
    @Published public private(set) var revision: UInt = 0

    public let schema: CounterSchema

    private let persistence: any PersistenceProviding

    /// The single source of truth: key → count.
    private var cache: [String: Int64] = [:]
    private var isCachePopulated = false
    /// Keys whose cached value has not been written to Core Data yet.
    private var dirtyKeys: Set<String> = []

    private var deferredFlush: DeferredFlush!
    private var remoteChangeCancellable: AnyCancellable?

    private nonisolated static let logger = Logger(subsystem: "PadReader", category: "Counters")

    public init(schema: CounterSchema = CounterSchema(), persistence: any PersistenceProviding) {
        self.schema = schema
        self.persistence = persistence

        deferredFlush = DeferredFlush { [weak self] in self?.flush() }

        // Counters synced from another device: fold them into the cache.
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
        dirtyKeys.removeAll()
        isCachePopulated = false
        revision &+= 1
    }

    // MARK: - Counting

    /// Adds one to the counter with this key, creating it if needed.
    public func increment(_ key: String) {
        ensureCachePopulated()
        cache[key, default: 0] += 1
        dirtyKeys.insert(key)
        revision &+= 1
        deferredFlush.schedule(backlog: dirtyKeys.count)
    }

    /// The counter's value, or 0 if it has never been incremented.
    public func count(for key: String) -> Int64 {
        ensureCachePopulated()
        return cache[key] ?? 0
    }

    /// Every counter whose key starts with `prefix`, keyed by the rest of
    /// the key.
    public func counts(withPrefix prefix: String) -> [String: Int64] {
        ensureCachePopulated()
        var result: [String: Int64] = [:]
        for (key, count) in cache where key.hasPrefix(prefix) {
            result[String(key.dropFirst(prefix.count))] = count
        }
        return result
    }

    // MARK: - Cache

    private func ensureCachePopulated() {
        guard !isCachePopulated else { return }
        mergeStoredCounts(into: &cache)
        isCachePopulated = true
    }

    /// Fold what is on disk into the cache after a remote change.
    ///
    /// This must not flush. A background save posts a remote-change
    /// notification of its own (persistent history tracking reports local
    /// saves too), which would call back into here and loop. Unsaved values
    /// are safe without it: taking the larger value keeps them, and they are
    /// still marked dirty for the normal flush schedule.
    private func reloadCache() {
        guard isCachePopulated else { return }
        mergeStoredCounts(into: &cache)
        revision &+= 1
    }

    /// Raises each cached counter to its stored value where that is larger.
    /// Counters that exist only in the cache are left alone.
    private func mergeStoredCounts(into cache: inout [String: Int64]) {
        let request = NSFetchRequest<NSManagedObject>(entityName: schema.entityName)
        do {
            for record in try persistence.viewContext.fetch(request) {
                guard let key = record.value(forKey: schema.keyAttribute) as? String else { continue }
                let stored = (record.value(forKey: schema.countAttribute) as? NSNumber)?.int64Value ?? 0
                cache[key] = max(cache[key] ?? 0, stored)
            }
        } catch {
            Self.logger.failure("load", error)
        }
    }

    // MARK: - Persistence

    /// Writes every pending change to Core Data now. Returns immediately;
    /// the save runs on a background context.
    public func flush() {
        deferredFlush.cancel()

        let keysToFlush = dirtyKeys
        guard !keysToFlush.isEmpty else { return }

        let snapshot: [String: Int64] = keysToFlush.reduce(into: [:]) { result, key in
            if let value = cache[key] { result[key] = value }
        }
        dirtyKeys.removeAll()

        let background = persistence.newBackgroundContext()
        let schema = schema

        Task.detached { [weak self] in
            do {
                try await background.perform(schedule: .immediate) {
                    for (key, count) in snapshot {
                        let request = NSFetchRequest<NSManagedObject>(entityName: schema.entityName)
                        request.predicate = NSPredicate(format: "%K == %@", schema.keyAttribute, key)
                        request.fetchLimit = 1

                        let record: NSManagedObject
                        if let existing = try? background.fetch(request).first {
                            record = existing
                        } else {
                            record = NSEntityDescription.insertNewObject(
                                forEntityName: schema.entityName, into: background
                            )
                            record.setValue(key, forKey: schema.keyAttribute)
                        }
                        // Another device may have counted further: keep the larger.
                        let stored = (record.value(forKey: schema.countAttribute) as? NSNumber)?.int64Value ?? 0
                        record.setValue(NSNumber(value: max(stored, count)), forKey: schema.countAttribute)
                        record.setValue(Date(), forKey: schema.updatedAtAttribute)
                    }
                    try background.save()
                }
                await MainActor.run { [weak self] in
                    self?.deferredFlush.flushSucceeded()
                }
            } catch {
                Self.logger.failure("save", error)
                // Put the keys back so the next flush retries them.
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.dirtyKeys.formUnion(keysToFlush)
                    self.deferredFlush.scheduleRetry()
                }
            }
        }
    }
}
