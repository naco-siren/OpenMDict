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

/// Sendable value type representing a bookmark, detached from
/// NSManagedObject. At file scope (not nested inside BookmarkService) so
/// that its Hashable conformance is nonisolated under the project's
/// `-default-isolation=MainActor` setting.
nonisolated struct BookmarkItem: Sendable, Hashable {
    let objectID: NSManagedObjectID
    let word: String
    let dictId: String
    let dictName: String
    /// Whether the referenced dictionary exists on this device.
    /// `false` for records synced from another device whose dictionary hasn't been synced yet.
    let isDictAvailable: Bool
    let createdAt: Date?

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

    /// Every bookmark, most recent first, for the AI Coach games, which
    /// read only the word and dictionary id: `dictName` is left empty and
    /// `isDictAvailable` true.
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
}
