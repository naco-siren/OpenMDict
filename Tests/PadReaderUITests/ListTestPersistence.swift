import Combine
@preconcurrency import CoreData
import Foundation
import PadReaderData
import Testing

/// A throwaway Core Data stack for the store-backed list providers: a
/// programmatic model with the entities the stores' default schemas name,
/// and a SQLite store that lives nowhere (batch deletes need a SQLite
/// store).
@MainActor
final class ListTestPersistence: PersistenceProviding {

    let container: NSPersistentContainer
    let remoteChangeSubject = PassthroughSubject<Void, Never>()

    /// An entity whose attributes are all optional.
    nonisolated static func entity(
        _ name: String, _ attributes: [(String, NSAttributeType)]
    ) -> NSEntityDescription {
        let entity = NSEntityDescription()
        entity.name = name
        entity.managedObjectClassName = "NSManagedObject"
        entity.properties = attributes.map { name, type in
            let attribute = NSAttributeDescription()
            attribute.name = name
            attribute.attributeType = type
            attribute.isOptional = true
            return attribute
        }
        return entity
    }

    /// The saved-entry, history and source entities under their default
    /// names.
    nonisolated static func defaultEntities() -> [NSEntityDescription] {
        [
            entity("Bookmark", [
                ("sourceID", .stringAttributeType),
                ("entryKey", .stringAttributeType),
                ("createdAt", .dateAttributeType),
                ("title", .stringAttributeType),
            ]),
            entity("Lookup", [
                ("sourceID", .stringAttributeType),
                ("entryKey", .stringAttributeType),
                ("scopeSourceID", .stringAttributeType),
                ("scopeCollectionID", .stringAttributeType),
                ("firstLookedUpAt", .dateAttributeType),
                ("lastLookedUpAt", .dateAttributeType),
                ("lookupCount", .integer32AttributeType),
            ]),
            entity("Source", [
                ("sourceID", .stringAttributeType),
                ("displayName", .stringAttributeType),
                ("originalFileName", .stringAttributeType),
                ("importedAt", .dateAttributeType),
                ("updatedAt", .dateAttributeType),
                ("sizeInKilobytes", .integer64AttributeType),
                ("syncStatus", .integer16AttributeType),
            ]),
        ]
    }

    init() throws {
        let model = NSManagedObjectModel()
        model.entities = Self.defaultEntities()

        container = NSPersistentContainer(name: "PadReaderUITests", managedObjectModel: model)
        let description = NSPersistentStoreDescription(url: URL(fileURLWithPath: "/dev/null"))
        description.shouldAddStoreAsynchronously = false
        container.persistentStoreDescriptions = [description]

        var loadError: (any Error)?
        container.loadPersistentStores { _, error in loadError = error }
        if let loadError { throw loadError }

        // As in an app: saves on background contexts show up in the view context.
        container.viewContext.automaticallyMergesChangesFromParent = true
    }

    var viewContext: NSManagedObjectContext { container.viewContext }
    func newBackgroundContext() -> NSManagedObjectContext { container.newBackgroundContext() }
    var remoteChanges: AnyPublisher<Void, Never> { remoteChangeSubject.eraseToAnyPublisher() }

    /// Inserts and saves a record directly, as sync or another process would.
    @discardableResult
    func insert(_ entityName: String, _ values: [String: Any?]) throws -> NSManagedObjectID {
        let record = NSEntityDescription.insertNewObject(forEntityName: entityName, into: viewContext)
        for (key, value) in values {
            record.setValue(value, forKey: key)
        }
        try viewContext.save()
        return record.objectID
    }

    /// Polls every 10 ms until `condition` holds; records an issue after
    /// five seconds.
    static func waitUntil(_ what: String, _ condition: @MainActor () throws -> Bool) async throws {
        for _ in 0..<500 {
            if try condition() { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        Issue.record("timed out waiting until \(what)")
    }
}
