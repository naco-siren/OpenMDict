//
//  SourceCollection.swift
//  PadReaderCore
//
//  A named, ordered set of sources that the user searches together.
//
//  A collection holds source ids, not sources: what a source is belongs to
//  the app. One collection may be marked as the default — typically the one
//  that contains everything.
//

import Foundation

public struct SourceCollection: Identifiable, Hashable, Sendable {

    public var id: String
    public var name: String
    /// The built-in collection, as opposed to one the user made.
    public var isDefault: Bool
    /// Member sources, in the user's order.
    public var sourceIDs: [String]
    public var createdAt: Date?
    public var modifiedAt: Date?

    public init(
        id: String,
        name: String,
        isDefault: Bool = false,
        sourceIDs: [String] = [],
        createdAt: Date? = nil,
        modifiedAt: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.isDefault = isDefault
        self.sourceIDs = sourceIDs
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
    }
}
