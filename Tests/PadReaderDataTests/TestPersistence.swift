import Combine
import Testing
import Foundation
@preconcurrency import CoreData
import PadReaderData

/// A throwaway Core Data stack for store tests: a programmatic model and a
/// SQLite store that lives nowhere (batch deletes need a SQLite store).
@MainActor
final class TestPersistence: PersistenceProviding {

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

    init(entities: [NSEntityDescription]) throws {
        let model = NSManagedObjectModel()
        model.entities = entities

        container = NSPersistentContainer(name: "PadReaderDataTests", managedObjectModel: model)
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

    /// Every stored record of an entity, read fresh from the store.
    func storedRecords(_ entityName: String) throws -> [NSManagedObject] {
        let context = container.newBackgroundContext()
        return try context.performAndWait {
            try context.fetch(NSFetchRequest<NSManagedObject>(entityName: entityName))
        }
    }

    /// Stored values of one attribute, read fresh from the store.
    func storedValues<T>(_ entityName: String, _ attribute: String, as type: T.Type = T.self) throws -> [T] {
        let context = container.newBackgroundContext()
        return try context.performAndWait {
            try context.fetch(NSFetchRequest<NSManagedObject>(entityName: entityName))
                .compactMap { $0.value(forKey: attribute) as? T }
        }
    }
}

/// Polls until `condition` holds; records an issue after a few seconds.
@MainActor
func waitUntil(_ what: String, _ condition: () throws -> Bool) async throws {
    for _ in 0..<500 {
        if try condition() { return }
        try await Task.sleep(nanoseconds: 10_000_000)
    }
    Issue.record("timed out waiting until \(what)")
}
