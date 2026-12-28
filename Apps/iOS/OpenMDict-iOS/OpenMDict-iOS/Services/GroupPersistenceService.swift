//
//  GroupPersistenceService.swift
//  OpenMDict-iOS
//
//  CoreData-backed persistence for dictionary groups and group entries.
//
//  Storage is `PadReaderData.CollectionStore` on this app's existing
//  `DictionaryGroupRecord` / `GroupEntryRecord` entities: a group is a
//  collection, a dictionary is a source. The store writes through to the
//  view context and saves by diff (see CollectionStore.swift for why).
//
//  Architecture:
//  - DictionaryService owns the in-memory MDicts array (single source of truth for UI).
//  - The store handles CoreData reads/writes only.
//  - On launch, DictionaryService calls `load()` to populate MDicts from CoreData.
//  - On every group mutation, DictionaryService calls `save(_:preserving:allowBootstrapInsert:)`.
//

import Foundation
import PadReaderData

typealias GroupPersistenceService = CollectionStore

extension CollectionSchema {
    /// The `DictionaryGroupRecord` and `GroupEntryRecord` entities of
    /// `OpenMDict_iOS.xcdatamodeld`. These names are also the CloudKit
    /// record type and field names, so they must never change.
    nonisolated static let openMDict = CollectionSchema(
        collectionEntityName: "DictionaryGroupRecord",
        idAttribute: "groupId",
        nameAttribute: "name",
        isDefaultAttribute: "isDefault",
        sortOrderAttribute: "sortOrder",
        createdAtAttribute: "createdAt",
        modifiedAtAttribute: "modifiedAt",
        memberEntityName: "GroupEntryRecord",
        memberCollectionIDAttribute: "groupId",
        memberSourceIDAttribute: "dictId",
        memberSortOrderAttribute: "sortOrder"
    )
}

extension CollectionStore {
    static let shared = CollectionStore(schema: .openMDict, persistence: CoreDataStack.shared)
}
