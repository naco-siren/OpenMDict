//
//  OpenMDictPageProvider.swift
//  OpenMDict-iOS
//
//  What PadReaderUI's open paths take from OpenMDict: the dictionaries
//  DictionaryService lists, whether one it does not list may still come,
//  an article's content looked up with every fallback, and the entry a
//  Jump Search selection finds with full-width folding only. OpenMDict
//  gives no titles: an article is shown under its key.
//

import OpenMDictKit
import PadReaderCore
import PadReaderData
import PadReaderUI

struct OpenMDictPageProvider: PageContentProvider {

    func listedSource(_ sourceID: String) -> ListedSource? {
        DictionaryService.shared.dict(id: sourceID).map { ListedSource(title: $0.preferredTitle) }
    }

    /// Whether a dictionary the service does not list may still join it: the
    /// library has not been read yet, or, with iCloud sync on, its files are
    /// downloading or can still come (its record says they are in iCloud or
    /// will be uploaded), or its complete folder may be adopted again when its
    /// record comes back after an iCloud reset. Offline, nothing else arrives.
    func isSourceExpected(_ sourceID: String) -> Bool {
        guard DictionaryService.shared.hasListedDictionaries else { return true }
        guard SyncModeService.shared.isCloudSyncEnabled,
              SourcePathRules.isUsableSourceID(sourceID) else { return false }
        let records = DictMetadataService.shared
        if records.downloadingDictIds.contains(sourceID) { return true }
        if let record = records.find(dictId: sourceID) {
            switch CloudSyncStatus(rawValue: record.cloudSyncStatus) {
            case .synced?, .pending?, .error?: return true
            case .tooLarge?, nil: return false
            }
        }
        let stack = CoreDataStack.shared
        return (stack.isMirroringResetSuspected || stack.lastSuccessfulImportEnd == nil)
            && DictionaryStorageService.shared.hasCompleteDictionary(id: sourceID)
    }

    /// An article as opening one looks it up: with every fallback
    /// (`MDict.lookup`'s default) in the dictionary listed now. nil while the
    /// dictionary is not listed or not open, as `lookup` gives nothing then;
    /// `.notFound` when it is open and lacks the word.
    func pageContent(for entry: EntryReference) -> PageLookupResult? {
        guard let dict = DictionaryService.shared.dict(id: entry.sourceID), dict.isLoaded else { return nil }
        guard let found = dict.lookup(entry.key) else {
            return PageLookupResult(entry: entry, content: .notFound)
        }
        return Self.result(of: found, askedFor: entry)
    }

    /// Jump Search's lookup: the selection as typed, or with its full-width
    /// characters folded, through DictionaryService. A direct hit is shown
    /// under the key found.
    func resolveSelection(_ text: String, inSource sourceID: String) -> PageLookupResult? {
        guard let dict = DictionaryService.shared.dict(id: sourceID),
              let article = DictionaryService.shared.lookup(text, in: dict, fallbacks: .width) else { return nil }
        return PageLookupResult(entry: article.entry, content: article.content,
                                resolvedFrom: article.resolvedFrom)
    }

    /// The answer for `found`, looked up as `entry`: a fallback hit is the
    /// entry under the key it matched, labelled with the key asked; a direct
    /// hit, case variants included, keeps the entry asked for.
    nonisolated static func result(of found: MDictWordEntry,
                                   askedFor entry: EntryReference) -> PageLookupResult {
        let content = PageContent.loaded(html: found.article.html, css: nil)
        guard found.fallback != nil else { return PageLookupResult(entry: entry, content: content) }
        return PageLookupResult(entry: EntryReference(sourceID: entry.sourceID, key: found.key),
                                content: content, resolvedFrom: entry.key)
    }
}
