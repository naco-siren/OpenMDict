//
//  BookmarkCountService.swift
//  OpenMDict-iOS
//
//  Per-context trophy bookmark counts: how many bookmarks were ever made in
//  a dictionary ("bd:{dictId}") or in a group ("bg:{groupId}").
//
//  Stored in the same counter store as the lookup trophies
//  (`CounterStore.trophies`, see LookupCountService.swift), under distinct
//  key prefixes.
//

import Foundation
import OpenMDictKit
import PadReaderData

// MARK: - Service

final class BookmarkCountService {

    static let shared = BookmarkCountService()

    private var store: CounterStore { .trophies }

    private init() {}

    // MARK: - Reset

    /// Discard all in-memory state.  Called during iCloud nuclear reset
    /// after the CoreData store has been deleted and recreated.
    func resetCaches() {
        store.resetCaches()
    }

    // MARK: - Public API

    /// Increment the bookmark trophy counter for a context.
    func incrementBookmarkCount(contextDictId: String?, contextGroupId: String?) {
        guard let key = Self.contextKey(dictId: contextDictId, groupId: contextGroupId) else { return }
        store.increment(key)
    }

    /// Get the bookmark trophy counter for a context.
    func bookmarkCount(contextDictId: String?, contextGroupId: String?) -> Int {
        guard let key = Self.contextKey(dictId: contextDictId, groupId: contextGroupId) else { return 0 }
        return Int(store.count(for: key))
    }

    /// All per-dictionary bookmark trophy counts. Key = dictId (prefix stripped).
    func allDictBookmarkCounts() -> [String: Int64] {
        store.counts(withPrefix: Self.dictPrefix)
    }

    /// Bump the dictionary's counter and the counter of every group that
    /// contains the dictionary.
    func incrementAll(dictId: String) {
        incrementBookmarkCount(contextDictId: dictId, contextGroupId: nil)
        for group in DictionaryService.shared.groups where group.dictionaryIds.contains(dictId) {
            incrementBookmarkCount(contextDictId: nil, contextGroupId: group.id)
        }
    }

    // MARK: - Key Building

    private static let dictPrefix = "bd:"
    private static let groupPrefix = "bg:"

    private static func contextKey(dictId: String?, groupId: String?) -> String? {
        if let dictId { return dictPrefix + dictId }
        if let groupId { return groupPrefix + groupId }
        return nil
    }
}
