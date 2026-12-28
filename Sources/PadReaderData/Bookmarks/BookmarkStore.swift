//
//  BookmarkStore.swift
//  PadReaderData
//
//  Bookmarks on entries, kept in the app's Core Data store.
//
//  The store does not own a managed object model. An app describes its
//  bookmark entity with a `BookmarkSchema`, and records are read and written
//  by attribute name. An app whose model already exists — and may be
//  mirrored to CloudKit under fixed record and field names — can adopt the
//  store without changing that model.
//
//  Reads and single writes use the view context; `clearAll` batch-deletes
//  on a background context. `revision` changes after every mutation, local
//  or remote, so UI can refresh by observing it.
//

import Combine
@preconcurrency import CoreData
import Foundation
import os
import PadReaderCore

// MARK: - Schema

/// Names of the bookmark entity and its attributes in the app's model.
public struct BookmarkSchema: Sendable, Equatable {

    public var entityName: String
    /// String attribute holding `EntryReference.sourceID`.
    public var sourceIDAttribute: String
    /// String attribute holding `EntryReference.key`.
    public var keyAttribute: String
    /// Date attribute holding the creation time.
    public var createdAtAttribute: String
    /// Optional string attribute holding a display title. `nil` when the
    /// model has none; the entry's key then serves as the title.
    public var titleAttribute: String?

    public init(
        entityName: String = "Bookmark",
        sourceIDAttribute: String = "sourceID",
        keyAttribute: String = "entryKey",
        createdAtAttribute: String = "createdAt",
        titleAttribute: String? = "title"
    ) {
        self.entityName = entityName
        self.sourceIDAttribute = sourceIDAttribute
        self.keyAttribute = keyAttribute
        self.createdAtAttribute = createdAtAttribute
        self.titleAttribute = titleAttribute
    }
}

// MARK: - Value type

/// One bookmark, detached from Core Data.
///
/// Two values are equal when they bookmark the same entry, whatever record
/// they were read from. Sync can leave several records for one entry, and
/// `all()` returns each of them, so its result can hold equal values. A
/// diffable data source refuses equal items, so a list shows one value
/// per entry.
public struct Bookmark: Sendable, Hashable {

    public let objectID: NSManagedObjectID
    public let entry: EntryReference
    /// What to show for the entry. Falls back to the entry's key.
    public let title: String
    public let createdAt: Date?

    public init(objectID: NSManagedObjectID, entry: EntryReference, title: String, createdAt: Date?) {
        self.objectID = objectID
        self.entry = entry
        self.title = title
        self.createdAt = createdAt
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(entry)
    }

    public static func == (lhs: Bookmark, rhs: Bookmark) -> Bool {
        lhs.entry == rhs.entry
    }
}

// MARK: - Store

@MainActor
public final class BookmarkStore {

    /// Incremented after every mutation (insert, delete, clear, remote
    /// change). Observe `$revision.dropFirst()` to react to changes.
    @Published public private(set) var revision: UInt = 0

    public let schema: BookmarkSchema

    private let persistence: any PersistenceProviding
    private var remoteChangeCancellable: AnyCancellable?

    private nonisolated static let logger = Logger(subsystem: "PadReader", category: "Bookmarks")

    public init(schema: BookmarkSchema = BookmarkSchema(), persistence: any PersistenceProviding) {
        self.schema = schema
        self.persistence = persistence

        // A remote change may have added or removed bookmarks: have UI re-fetch.
        remoteChangeCancellable = persistence.remoteChanges
            .debounce(for: .milliseconds(500), scheduler: DispatchQueue.main)
            .sink { [weak self] in
                self?.revision &+= 1
            }
    }

    /// Have observers re-fetch, e.g. after the app replaced its store.
    public func resetCaches() {
        revision &+= 1
    }

    // MARK: - Toggle

    /// Bookmarks the entry, or removes its bookmark if it has one.
    ///
    /// - Parameter title: Stored when the schema has a title attribute.
    /// - Returns: `true` if a bookmark was created, `false` if it was removed
    ///   (or the store could not be written).
    @discardableResult
    public func toggle(_ entry: EntryReference, title: String? = nil) -> Bool {
        let context = persistence.viewContext
        // No fetch limit: remove every duplicate that sync may have created.
        let request = fetchRequest(matching: entry)

        do {
            let matches = try context.fetch(request)
            if !matches.isEmpty {
                for match in matches { context.delete(match) }
                try context.save()
                revision &+= 1
                return false
            }

            let record = NSEntityDescription.insertNewObject(
                forEntityName: schema.entityName, into: context
            )
            record.setValue(entry.key, forKey: schema.keyAttribute)
            record.setValue(entry.sourceID, forKey: schema.sourceIDAttribute)
            record.setValue(Date(), forKey: schema.createdAtAttribute)
            if let titleAttribute = schema.titleAttribute {
                record.setValue(title, forKey: titleAttribute)
            }
            try context.save()
            revision &+= 1
            return true
        } catch {
            Self.logger.failure("toggle", error)
            context.rollback()
            return false
        }
    }

    // MARK: - Query

    public func isBookmarked(_ entry: EntryReference) -> Bool {
        let request = fetchRequest(matching: entry)
        request.fetchLimit = 1
        do {
            return try persistence.viewContext.count(for: request) > 0
        } catch {
            Self.logger.failure("isBookmarked", error)
            return false
        }
    }

    /// Every bookmark, most recent first.
    public func all() -> [Bookmark] {
        let request = NSFetchRequest<NSManagedObject>(entityName: schema.entityName)
        request.sortDescriptors = [NSSortDescriptor(key: schema.createdAtAttribute, ascending: false)]

        do {
            return try persistence.viewContext.fetch(request).map { record in
                let key = record.value(forKey: schema.keyAttribute) as? String ?? ""
                let sourceID = record.value(forKey: schema.sourceIDAttribute) as? String ?? ""
                let storedTitle = schema.titleAttribute.flatMap { record.value(forKey: $0) as? String }
                return Bookmark(
                    objectID: record.objectID,
                    entry: EntryReference(sourceID: sourceID, key: key),
                    title: storedTitle ?? key,
                    createdAt: record.value(forKey: schema.createdAtAttribute) as? Date
                )
            }
        } catch {
            Self.logger.failure("fetch", error)
            return []
        }
    }

    // MARK: - Delete

    /// Deletes the given bookmark records in one save, with one revision
    /// change, such as every record `all()` returned for one entry.
    /// Records already gone are skipped; when none is left, nothing
    /// changes.
    public func delete(objectIDs: [NSManagedObjectID]) {
        let context = persistence.viewContext
        var deletedAny = false
        for objectID in objectIDs {
            // `existingObject(with:)`, not `object(with:)`: the latter
            // returns a fault for a record that was deleted meanwhile (by
            // sync, or by an app's own clean-up), and saving that raises an
            // Objective-C exception Swift cannot catch.
            guard let object = try? context.existingObject(with: objectID) else { continue }
            context.delete(object)
            deletedAny = true
        }
        guard deletedAny else { return }
        do {
            try context.save()
            revision &+= 1
        } catch {
            Self.logger.failure("delete", error)
            context.rollback()
        }
    }

    /// Deletes every bookmark that exists now. Returns immediately;
    /// `revision` changes once the records are gone. A bookmark made after
    /// this call is not affected, even if the deletion runs later.
    public func clearAll() {
        let viewContext = persistence.viewContext

        // Pin down what "every bookmark" means at this moment.
        let idRequest = NSFetchRequest<NSManagedObjectID>(entityName: schema.entityName)
        idRequest.resultType = .managedObjectIDResultType
        let objectIDs: [NSManagedObjectID]
        do {
            objectIDs = try viewContext.fetch(idRequest)
        } catch {
            Self.logger.failure("clearAll", error)
            return
        }
        guard !objectIDs.isEmpty else {
            revision &+= 1
            return
        }

        let background = persistence.newBackgroundContext()

        Task.detached { [weak self] in
            do {
                try await background.perform(schedule: .immediate) {
                    let batchDelete = NSBatchDeleteRequest(objectIDs: objectIDs)
                    batchDelete.resultType = .resultTypeObjectIDs

                    let result = try background.execute(batchDelete) as? NSBatchDeleteResult
                    if let deleted = result?.result as? [NSManagedObjectID] {
                        NSManagedObjectContext.mergeChanges(
                            fromRemoteContextSave: [NSDeletedObjectsKey: deleted],
                            into: [viewContext]
                        )
                    }
                }
            } catch {
                Self.logger.failure("clearAll", error)
                return
            }
            await MainActor.run { [weak self] in
                self?.revision &+= 1
            }
        }
    }

    // MARK: - Helpers

    private func fetchRequest(matching entry: EntryReference) -> NSFetchRequest<NSManagedObject> {
        let request = NSFetchRequest<NSManagedObject>(entityName: schema.entityName)
        request.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            NSPredicate(format: "%K == %@", schema.keyAttribute, entry.key),
            NSPredicate(format: "%K == %@", schema.sourceIDAttribute, entry.sourceID),
        ])
        return request
    }
}
