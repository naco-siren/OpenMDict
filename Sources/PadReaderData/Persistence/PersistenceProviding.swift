//
//  PersistenceProviding.swift
//  PadReaderData
//
//  What the framework's stores need from an app's Core Data stack.
//
//  The app owns the stack: the model, the store files, whether and how it
//  mirrors to CloudKit. Stores never hold on to a context — they ask for
//  one each time, because an app may tear its container down and build a
//  new one (for example when the user resets sync).
//

import Combine
@preconcurrency import CoreData

@MainActor
public protocol PersistenceProviding: AnyObject {

    /// The main-queue context of the current container.
    var viewContext: NSManagedObjectContext { get }

    /// A fresh private-queue context of the current container.
    func newBackgroundContext() -> NSManagedObjectContext

    /// Fires after changes made elsewhere (another process, another device)
    /// have been merged into the store.
    var remoteChanges: AnyPublisher<Void, Never> { get }
}
