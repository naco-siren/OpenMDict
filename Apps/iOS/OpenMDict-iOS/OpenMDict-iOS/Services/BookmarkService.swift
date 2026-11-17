//
//  BookmarkService.swift
//  OpenMDict-iOS
//
//  Bookmarks on (word, dictionary) pairs.
//
//  Storage is `PadReaderData.BookmarkStore`, pointed at this app's existing
//  `BookmarkRecord` entity: a word is the entry key, a dictionary is the
//  source. This file names that mapping and keeps the word/dictId spelling
//  the rest of the app uses.
//
//  `revision` (Combine @Published) changes after every mutation so the UI
//  can react without NotificationCenter.
//

import Combine
import CoreData
import Foundation
import PadReaderCore
import PadReaderData

// MARK: - Value Type (Sendable, Hashable)

/// Sendable value type representing a bookmark.
/// Decouples the UI layer from NSManagedObject.
/// Defined at file scope (not nested inside BookmarkService) so that
/// Hashable conformance is nonisolated — required for DiffableDataSource
/// under the project's `-default-isolation=MainActor` setting.
nonisolated struct BookmarkItem: Sendable, Hashable, DateGroupable {
    let objectID: NSManagedObjectID
    let word: String
    let dictId: String
    let dictName: String
    /// Whether the referenced dictionary exists on this device.
    /// `false` for records synced from another device whose dictionary hasn't been synced yet.
    let isDictAvailable: Bool
    let createdAt: Date?

    var groupingDate: Date? { createdAt }

    func hash(into hasher: inout Hasher) {
        hasher.combine(word)
        hasher.combine(dictId)
    }

    static func == (lhs: BookmarkItem, rhs: BookmarkItem) -> Bool {
        lhs.word == rhs.word && lhs.dictId == rhs.dictId
    }
}

// MARK: - BookmarkService

typealias BookmarkService = BookmarkStore

extension BookmarkSchema {
    /// The `BookmarkRecord` entity of `OpenMDict_iOS.xcdatamodeld`. These
    /// names are also the CloudKit record type and field names, so they
    /// must never change.
    nonisolated static let openMDict = BookmarkSchema(
        entityName: "BookmarkRecord",
        sourceIDAttribute: "dictId",
        keyAttribute: "word",
        createdAtAttribute: "createdAt",
        titleAttribute: nil
    )
}

extension BookmarkStore {

    static let shared = BookmarkStore(schema: .openMDict, persistence: CoreDataStack.shared)

    /// Toggle a bookmark. If a record with the same (word, dictId) exists,
    /// delete it; otherwise create a new one.
    ///
    /// - Returns: `true` if a bookmark was created, `false` if it was removed.
    @discardableResult
    func toggleBookmark(word: String, dictId: String) -> Bool {
        toggle(EntryReference(sourceID: dictId, key: word))
    }

    /// Check if a (word, dictId) pair is bookmarked.
    func isBookmarked(word: String, dictId: String) -> Bool {
        isBookmarked(EntryReference(sourceID: dictId, key: word))
    }

    /// Fetch all bookmarks, most recent first.
    /// Note: `dictName` and `isDictAvailable` are populated with defaults here.
    /// The UI layer resolves the actual display name from `DictMetadataService`.
    func allBookmarks() -> [BookmarkItem] {
        all().map { bookmark in
            BookmarkItem(
                objectID: bookmark.objectID,
                word: bookmark.entry.key,
                dictId: bookmark.entry.sourceID,
                dictName: "",
                isDictAvailable: true,
                createdAt: bookmark.createdAt
            )
        }
    }

    /// Delete a single bookmark by its managed object ID.
    func deleteBookmark(objectID: NSManagedObjectID) {
        delete(objectID: objectID)
    }
}
