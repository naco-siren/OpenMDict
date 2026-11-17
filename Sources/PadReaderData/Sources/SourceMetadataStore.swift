//
//  SourceMetadataStore.swift
//  PadReaderData
//
//  The list of installed sources, kept in the app's Core Data store: one
//  record per source.
//
//  There is no cache. Reads go to the view context and writes save at
//  once; the app's own library object holds whatever it needs at run time.
//  A write that cannot be saved is undone, so that it neither shows up in
//  later reads nor makes every later save on the context fail.
//  `revision` changes after a write that others should react to and after
//  a remote change, which may have added or removed sources.
//
//  The store handles the fields every source has (`SourceMetadata`). An
//  app's record usually carries more. The app sets those when a record is
//  inserted (`insert(_:configure:)`), changes them through `update`, and
//  reads them from the records themselves (`record(id:)`, `records()`).
//

import Combine
@preconcurrency import CoreData
import Foundation
import os
import PadReaderCore

// MARK: - Schema

/// Names of the source entity and its common attributes in the app's model.
public struct SourceMetadataSchema: Sendable, Equatable {

    public var entityName: String
    /// Non-optional string attribute holding `SourceMetadata.id`.
    public var idAttribute: String
    public var displayNameAttribute: String
    public var originalFileNameAttribute: String
    public var importedAtAttribute: String
    public var updatedAtAttribute: String
    /// 64-bit integer attribute: size in kilobytes.
    public var sizeAttribute: String
    /// 16-bit integer attribute: the app's sync status code.
    public var syncStatusAttribute: String

    public init(
        entityName: String = "Source",
        idAttribute: String = "sourceID",
        displayNameAttribute: String = "displayName",
        originalFileNameAttribute: String = "originalFileName",
        importedAtAttribute: String = "importedAt",
        updatedAtAttribute: String = "updatedAt",
        sizeAttribute: String = "sizeInKilobytes",
        syncStatusAttribute: String = "syncStatus"
    ) {
        self.entityName = entityName
        self.idAttribute = idAttribute
        self.displayNameAttribute = displayNameAttribute
        self.originalFileNameAttribute = originalFileNameAttribute
        self.importedAtAttribute = importedAtAttribute
        self.updatedAtAttribute = updatedAtAttribute
        self.sizeAttribute = sizeAttribute
        self.syncStatusAttribute = syncStatusAttribute
    }
}

// MARK: - Store

@MainActor
public final class SourceMetadataStore {

    /// Incremented after a write that listeners should react to, after a
    /// remote change, and when a download starts or ends.
    @Published public private(set) var revision: UInt = 0

    public let schema: SourceMetadataSchema

    /// Sources whose files are being downloaded right now. Kept in memory
    /// only: writing "in progress" into a synced record would send it back
    /// to the device that has the files.
    public private(set) var downloadingIDs = Set<String>()

    private let persistence: any PersistenceProviding
    private var remoteChangeCancellable: AnyCancellable?

    private nonisolated static let logger = Logger(subsystem: "PadReader", category: "Sources")

    public init(schema: SourceMetadataSchema = SourceMetadataSchema(), persistence: any PersistenceProviding) {
        self.schema = schema
        self.persistence = persistence

        remoteChangeCancellable = persistence.remoteChanges
            .debounce(for: .milliseconds(500), scheduler: DispatchQueue.main)
            .sink { [weak self] in
                self?.revision &+= 1
            }
    }

    /// Forget transient state and have listeners re-read, e.g. after the
    /// app replaced its store.
    public func resetCaches() {
        downloadingIDs.removeAll()
        revision &+= 1
    }

    // MARK: - Read

    /// Every source's common fields, oldest import first.
    public func all() -> [SourceMetadata] {
        records().map(metadata(of:))
    }

    public func metadata(for id: String) -> SourceMetadata? {
        record(id: id).map(metadata(of:))
    }

    /// The first source imported from a file of this name, if any.
    public func metadata(originalFileName: String) -> SourceMetadata? {
        record(originalFileName: originalFileName).map(metadata(of:))
    }

    /// The stored record of the first source imported from a file of this
    /// name. A main-queue object.
    public func record(originalFileName: String) -> NSManagedObject? {
        let request = NSFetchRequest<NSManagedObject>(entityName: schema.entityName)
        request.predicate = NSPredicate(format: "%K == %@", schema.originalFileNameAttribute, originalFileName)
        request.sortDescriptors = [NSSortDescriptor(key: schema.importedAtAttribute, ascending: true)]
        request.fetchLimit = 1
        do {
            return try persistence.viewContext.fetch(request).first
        } catch {
            Self.logger.failure("find by file name", error)
            return nil
        }
    }

    /// Whether no source is recorded at all.
    public var isEmpty: Bool {
        let request = NSFetchRequest<NSManagedObject>(entityName: schema.entityName)
        request.fetchLimit = 1
        do {
            return try persistence.viewContext.count(for: request) == 0
        } catch {
            Self.logger.failure("count", error)
            return true
        }
    }

    /// The stored records, oldest import first — for reading attributes
    /// the app keeps beside the common ones. Main-queue objects.
    public func records() -> [NSManagedObject] {
        let request = NSFetchRequest<NSManagedObject>(entityName: schema.entityName)
        request.sortDescriptors = [NSSortDescriptor(key: schema.importedAtAttribute, ascending: true)]
        do {
            return try persistence.viewContext.fetch(request)
        } catch {
            Self.logger.failure("fetch", error)
            return []
        }
    }

    /// The stored record of one source. A main-queue object.
    public func record(id: String) -> NSManagedObject? {
        let request = NSFetchRequest<NSManagedObject>(entityName: schema.entityName)
        request.predicate = NSPredicate(format: "%K == %@", schema.idAttribute, id)
        request.fetchLimit = 1
        do {
            return try persistence.viewContext.fetch(request).first
        } catch {
            Self.logger.failure("fetch by id", error)
            return nil
        }
    }

    /// The common fields of a record.
    public func metadata(of record: NSManagedObject) -> SourceMetadata {
        SourceMetadata(
            id: record.value(forKey: schema.idAttribute) as? String ?? "",
            displayName: record.value(forKey: schema.displayNameAttribute) as? String ?? "",
            originalFileName: record.value(forKey: schema.originalFileNameAttribute) as? String ?? "",
            importedAt: record.value(forKey: schema.importedAtAttribute) as? Date ?? Date(),
            updatedAt: record.value(forKey: schema.updatedAtAttribute) as? Date ?? Date(),
            sizeInKilobytes: (record.value(forKey: schema.sizeAttribute) as? NSNumber)?.int64Value ?? 0,
            syncStatus: (record.value(forKey: schema.syncStatusAttribute) as? NSNumber)?.int16Value ?? 0
        )
    }

    // MARK: - Write

    /// Records a new source. Does nothing if one with this id exists.
    ///
    /// The sync status is not written: a new record starts with the
    /// model's default, and the app's sync code moves it on from there.
    ///
    /// - Parameter configure: Sets the attributes the app keeps beside the
    ///   common ones, before the record is saved.
    /// - Returns: `true` if a record was inserted and saved.
    @discardableResult
    public func insert(_ metadata: SourceMetadata, configure: ((NSManagedObject) -> Void)? = nil) -> Bool {
        guard record(id: metadata.id) == nil else { return false }

        let context = persistence.viewContext
        let record = NSEntityDescription.insertNewObject(forEntityName: schema.entityName, into: context)
        record.setValue(metadata.id, forKey: schema.idAttribute)
        record.setValue(metadata.displayName, forKey: schema.displayNameAttribute)
        record.setValue(metadata.originalFileName, forKey: schema.originalFileNameAttribute)
        record.setValue(metadata.importedAt, forKey: schema.importedAtAttribute)
        record.setValue(metadata.updatedAt, forKey: schema.updatedAtAttribute)
        record.setValue(NSNumber(value: metadata.sizeInKilobytes), forKey: schema.sizeAttribute)
        configure?(record)

        guard save(context) else { return false }
        revision &+= 1
        return true
    }

    /// Removes a source's record — and any duplicates of it that sync left
    /// behind. Does nothing if there is none.
    public func remove(id: String) {
        let context = persistence.viewContext
        let request = NSFetchRequest<NSManagedObject>(entityName: schema.entityName)
        request.predicate = NSPredicate(format: "%K == %@", schema.idAttribute, id)
        let matches: [NSManagedObject]
        do {
            matches = try context.fetch(request)
        } catch {
            Self.logger.failure("fetch by id", error)
            return
        }
        guard !matches.isEmpty else { return }
        for match in matches {
            context.delete(match)
        }
        guard save(context) else { return }
        revision &+= 1
    }

    /// Changes the name shown for a source.
    public func rename(id: String, to newName: String) {
        update(id: id) { record in
            record.setValue(newName, forKey: self.schema.displayNameAttribute)
        }
    }

    /// Changes a source's record and stamps it as updated now.
    ///
    /// - Parameters:
    ///   - notifying: Whether `revision` changes. Pass `false` for
    ///     bookkeeping that no listener needs to redraw for.
    ///   - change: Sets attributes on the record — common ones or the app's.
    /// - Returns: `false` if the source has no record, or the change could
    ///   not be saved.
    @discardableResult
    public func update(id: String, notifying: Bool = true, _ change: (NSManagedObject) -> Void) -> Bool {
        guard let record = record(id: id) else { return false }
        change(record)
        record.setValue(Date(), forKey: schema.updatedAtAttribute)
        guard save(persistence.viewContext) else { return false }
        if notifying {
            revision &+= 1
        }
        return true
    }

    // MARK: - Downloads

    public func markDownloading(_ id: String) {
        downloadingIDs.insert(id)
        revision &+= 1
    }

    public func clearDownloading(_ id: String) {
        downloadingIDs.remove(id)
        revision &+= 1
    }

    // MARK: - Helpers

    /// Saves, or undoes the pending changes if they cannot be saved.
    private func save(_ context: NSManagedObjectContext) -> Bool {
        guard context.hasChanges else { return true }
        do {
            try context.save()
            return true
        } catch {
            Self.logger.failure("save", error)
            context.rollback()
            return false
        }
    }
}
