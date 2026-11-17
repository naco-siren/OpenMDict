//
//  CollectionStore.swift
//  PadReaderData
//
//  Reads and writes the user's collections of sources in the app's Core
//  Data store: one record per collection, one record per member.
//
//  Collections change rarely and only by an explicit user action, so there
//  is no cache: every call goes straight to the view context. The app keeps
//  the collections it shows in memory and calls `save` after each change.
//
//  Saving is a diff, not delete-all-then-insert: only records that differ
//  are inserted, updated or deleted. When the store is mirrored to CloudKit
//  every delete reaches every device, and a record that is deleted and
//  re-created is a different record there.
//

@preconcurrency import CoreData
import Foundation
import os
import PadReaderCore

// MARK: - Schema

/// Names of the collection entity, the member entity and their attributes
/// in the app's model.
public struct CollectionSchema: Sendable, Equatable {

    public var collectionEntityName: String
    /// Non-optional string attribute holding `SourceCollection.id`.
    public var idAttribute: String
    /// Non-optional string attribute holding the name.
    public var nameAttribute: String
    /// Boolean attribute marking the default collection.
    public var isDefaultAttribute: String
    /// 32-bit integer attribute: the collection's position among collections.
    public var sortOrderAttribute: String
    public var createdAtAttribute: String
    public var modifiedAtAttribute: String

    public var memberEntityName: String
    /// Non-optional string attribute: the id of the member's collection.
    public var memberCollectionIDAttribute: String
    /// Non-optional string attribute: the member source's id.
    public var memberSourceIDAttribute: String
    /// 32-bit integer attribute: the member's position in its collection.
    public var memberSortOrderAttribute: String

    public init(
        collectionEntityName: String = "Collection",
        idAttribute: String = "collectionID",
        nameAttribute: String = "name",
        isDefaultAttribute: String = "isDefault",
        sortOrderAttribute: String = "sortOrder",
        createdAtAttribute: String = "createdAt",
        modifiedAtAttribute: String = "modifiedAt",
        memberEntityName: String = "CollectionMember",
        memberCollectionIDAttribute: String = "collectionID",
        memberSourceIDAttribute: String = "sourceID",
        memberSortOrderAttribute: String = "sortOrder"
    ) {
        self.collectionEntityName = collectionEntityName
        self.idAttribute = idAttribute
        self.nameAttribute = nameAttribute
        self.isDefaultAttribute = isDefaultAttribute
        self.sortOrderAttribute = sortOrderAttribute
        self.createdAtAttribute = createdAtAttribute
        self.modifiedAtAttribute = modifiedAtAttribute
        self.memberEntityName = memberEntityName
        self.memberCollectionIDAttribute = memberCollectionIDAttribute
        self.memberSourceIDAttribute = memberSourceIDAttribute
        self.memberSortOrderAttribute = memberSortOrderAttribute
    }
}

// MARK: - Store

@MainActor
public final class CollectionStore {

    public let schema: CollectionSchema

    private let persistence: any PersistenceProviding

    private nonisolated static let logger = Logger(subsystem: "PadReader", category: "Collections")

    public init(schema: CollectionSchema = CollectionSchema(), persistence: any PersistenceProviding) {
        self.schema = schema
        self.persistence = persistence
    }

    // MARK: - Read

    /// Every stored collection with its members, in stored order.
    /// Empty when nothing has been stored yet, or if the store cannot be read.
    public func load() -> [SourceCollection] {
        let context = persistence.viewContext

        let collectionRequest = NSFetchRequest<NSManagedObject>(entityName: schema.collectionEntityName)
        collectionRequest.sortDescriptors = [NSSortDescriptor(key: schema.sortOrderAttribute, ascending: true)]

        let collectionRecords: [NSManagedObject]
        do {
            collectionRecords = try context.fetch(collectionRequest)
        } catch {
            Self.logger.failure("fetching collections", error)
            return []
        }
        guard !collectionRecords.isEmpty else { return [] }

        let memberRequest = NSFetchRequest<NSManagedObject>(entityName: schema.memberEntityName)
        memberRequest.sortDescriptors = [
            NSSortDescriptor(key: schema.memberCollectionIDAttribute, ascending: true),
            NSSortDescriptor(key: schema.memberSortOrderAttribute, ascending: true),
        ]

        let memberRecords: [NSManagedObject]
        do {
            memberRecords = try context.fetch(memberRequest)
        } catch {
            Self.logger.failure("fetching members", error)
            return []
        }

        var sourceIDsByCollection: [String: [String]] = [:]
        for record in memberRecords {
            sourceIDsByCollection[string(record, schema.memberCollectionIDAttribute), default: []]
                .append(string(record, schema.memberSourceIDAttribute))
        }

        return collectionRecords.map { record in
            let id = string(record, schema.idAttribute)
            return SourceCollection(
                id: id,
                name: string(record, schema.nameAttribute),
                isDefault: (record.value(forKey: schema.isDefaultAttribute) as? NSNumber)?.boolValue ?? false,
                sourceIDs: sourceIDsByCollection[id] ?? [],
                createdAt: record.value(forKey: schema.createdAtAttribute) as? Date,
                modifiedAt: record.value(forKey: schema.modifiedAtAttribute) as? Date
            )
        }
    }

    // MARK: - Save

    /// Makes the store hold exactly `collections`, in that order, by
    /// inserting, updating and deleting only what differs.
    ///
    /// - Parameters:
    ///   - collections: Every collection, in display order. Collections that
    ///     are stored but not listed are deleted with their members.
    ///   - preserving: Source ids whose stored memberships are kept even
    ///     though `collections` does not list them — sources this device
    ///     knows about but has not loaded (see `CollectionMembership.merge`).
    ///   - allowBootstrapInsert: Permit inserting collections into an EMPTY
    ///     collection table. Only an app's first-launch setup should pass
    ///     `true`. At any other time an empty table means that CloudKit
    ///     mirroring is resetting (it purges every mirrored row before it
    ///     re-imports the zone); inserting then would create new records for
    ///     the same collections, and de-duplication could delete the
    ///     originals on every device.
    /// - Returns: `true` when the collections were saved or nothing had to
    ///   change; `false` when the save was refused or failed.
    @discardableResult
    public func save(
        _ collections: [SourceCollection],
        preserving: Set<String> = [],
        allowBootstrapInsert: Bool = false
    ) -> Bool {
        let context = persistence.viewContext

        // Stored collections by id. Sync may have left duplicates that have
        // not been merged yet: take the first of each.
        let existingCollections: [String: NSManagedObject]
        do {
            let records = try context.fetch(NSFetchRequest<NSManagedObject>(entityName: schema.collectionEntityName))
            existingCollections = Dictionary(
                records.map { (string($0, schema.idAttribute), $0) },
                uniquingKeysWith: { first, _ in first }
            )
        } catch {
            Self.logger.failure("fetching collections", error)
            return false
        }

        if existingCollections.isEmpty && !collections.isEmpty && !allowBootstrapInsert {
            Self.logger.warning("collection table is empty: refusing to insert \(collections.count) collections (mirroring reset in progress?)")
            return false
        }

        // Stored members by collection id.
        var existingMembers: [String: [NSManagedObject]] = [:]
        do {
            let records = try context.fetch(NSFetchRequest<NSManagedObject>(entityName: schema.memberEntityName))
            for record in records {
                existingMembers[string(record, schema.memberCollectionIDAttribute), default: []].append(record)
            }
        } catch {
            Self.logger.failure("fetching members", error)
            return false
        }

        // Delete collections that are no longer listed, with their members.
        let incomingIDs = Set(collections.map(\.id))
        for id in Set(existingCollections.keys).subtracting(incomingIDs) {
            if let record = existingCollections[id] {
                context.delete(record)
            }
            for member in existingMembers[id] ?? [] {
                context.delete(member)
            }
        }

        // Update or insert each listed collection, then reconcile its members.
        for (index, collection) in collections.enumerated() {
            if let existing = existingCollections[collection.id] {
                existing.setValue(collection.name, forKey: schema.nameAttribute)
                existing.setValue(NSNumber(value: collection.isDefault), forKey: schema.isDefaultAttribute)
                existing.setValue(NSNumber(value: Int32(index)), forKey: schema.sortOrderAttribute)
                existing.setValue(collection.modifiedAt, forKey: schema.modifiedAtAttribute)
            } else {
                let record = NSEntityDescription.insertNewObject(
                    forEntityName: schema.collectionEntityName, into: context
                )
                record.setValue(collection.id, forKey: schema.idAttribute)
                record.setValue(collection.name, forKey: schema.nameAttribute)
                record.setValue(NSNumber(value: collection.isDefault), forKey: schema.isDefaultAttribute)
                record.setValue(NSNumber(value: Int32(index)), forKey: schema.sortOrderAttribute)
                record.setValue(collection.createdAt, forKey: schema.createdAtAttribute)
                record.setValue(collection.modifiedAt, forKey: schema.modifiedAtAttribute)
            }

            let storedMembers = (existingMembers[collection.id] ?? []).sorted {
                sortOrder($0, schema.memberSortOrderAttribute) < sortOrder($1, schema.memberSortOrderAttribute)
            }
            reconcileMembers(
                of: collection.id,
                incoming: CollectionMembership.merge(
                    incoming: Self.removingRepeats(collection.sourceIDs),
                    existing: storedMembers.map { string($0, schema.memberSourceIDAttribute) },
                    preserved: preserving
                ),
                existing: storedMembers,
                in: context
            )
        }

        guard context.hasChanges else { return true }
        do {
            try context.save()
            return true
        } catch {
            Self.logger.failure("save", error)
            // Undo what could not be saved, so it neither shows up in later
            // reads nor makes every later save on the context fail.
            context.rollback()
            return false
        }
    }

    // MARK: - Helpers

    /// Makes one collection's member records match `incoming`: deletes
    /// members that left, renumbers those that stayed, inserts new ones.
    private func reconcileMembers(
        of collectionID: String,
        incoming: [String],
        existing: [NSManagedObject],
        in context: NSManagedObjectContext
    ) {
        // Sync may have left duplicate members: take the first of each.
        let existingBySourceID = Dictionary(
            existing.map { (string($0, schema.memberSourceIDAttribute), $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let incomingSet = Set(incoming)

        for member in existing where !incomingSet.contains(string(member, schema.memberSourceIDAttribute)) {
            context.delete(member)
        }

        for (index, sourceID) in incoming.enumerated() {
            if let member = existingBySourceID[sourceID] {
                member.setValue(NSNumber(value: Int32(index)), forKey: schema.memberSortOrderAttribute)
            } else {
                let member = NSEntityDescription.insertNewObject(
                    forEntityName: schema.memberEntityName, into: context
                )
                member.setValue(collectionID, forKey: schema.memberCollectionIDAttribute)
                member.setValue(sourceID, forKey: schema.memberSourceIDAttribute)
                member.setValue(NSNumber(value: Int32(index)), forKey: schema.memberSortOrderAttribute)
            }
        }
    }

    /// A source is in a collection once: later repeats of an id are dropped.
    private nonisolated static func removingRepeats(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        return ids.filter { seen.insert($0).inserted }
    }

    private func string(_ record: NSManagedObject, _ attribute: String) -> String {
        record.value(forKey: attribute) as? String ?? ""
    }

    private func sortOrder(_ record: NSManagedObject, _ attribute: String) -> Int32 {
        (record.value(forKey: attribute) as? NSNumber)?.int32Value ?? 0
    }
}
