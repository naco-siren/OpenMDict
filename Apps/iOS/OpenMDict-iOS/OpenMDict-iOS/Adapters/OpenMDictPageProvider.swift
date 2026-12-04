//
//  OpenMDictPageProvider.swift
//  OpenMDict-iOS
//
//  What PadReaderUI's open paths and page containers take from OpenMDict:
//  the dictionaries DictionaryService lists and the instance of each,
//  whether one it does not list may still come, the changes that can end
//  an article's wait, an article's content looked up with every fallback,
//  and the entry a Jump Search selection finds with full-width folding
//  only. OpenMDict gives no titles: an article is shown under its key.
//

import Combine
import OpenMDictKit
import PadReaderCore
import PadReaderData
import PadReaderUI

/// One per scene: MainSplitViewController creates it and hands it to
/// CompactTabBarController and every page container of the window, so that
/// one object answers them all. It keeps the instance number of each
/// dictionary it has listed, so a page container can tell a replaced
/// dictionary from the one it watched.
final class OpenMDictPageProvider: PageContentProvider {

    /// The dictionary object an id was last listed with, and its instance
    /// number. Weak: a freed object reads nil, which differs from any listed
    /// one, so a new object at a reused address still gets a new number.
    private struct Listing {
        weak var dict: MDict?
        var instance: Int
    }

    private var listings: [String: Listing] = [:]

    func listedSource(_ sourceID: String) -> ListedSource? {
        guard let dict = DictionaryService.shared.dict(id: sourceID) else { return nil }
        return ListedSource(title: dict.preferredTitle,
                            instance: instance(of: dict, listedAs: sourceID),
                            readiness: Self.readiness(of: dict.state))
    }

    /// The dictionary list, and the records and iCloud imports that change
    /// whether a missing dictionary is expected. The list replays its value
    /// on subscription, which is not a change, and publishes before it
    /// changes; containers read it a main-queue turn later.
    var libraryChanges: AnyPublisher<Void, Never> {
        Publishers.Merge3(
            DictionaryService.shared.$allDictionaries.dropFirst().map { _ in },
            DictMetadataService.shared.$revision.dropFirst().map { _ in },
            CoreDataStack.shared.cloudKitImportCompletedPublisher.map { _ in })
            .eraseToAnyPublisher()
    }

    /// The load state of the dictionary listed under the id now. Articles
    /// are never answered `.pending`, so no content arrives later.
    func sourceChanges(of sourceID: String) -> AnyPublisher<Void, Never> {
        guard let dict = DictionaryService.shared.dict(id: sourceID) else {
            return Empty().eraseToAnyPublisher()
        }
        return dict.$state.dropFirst().map { _ in }.eraseToAnyPublisher()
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
    /// (`MDict.lookup`'s default) in the dictionary listed now. nil while
    /// that dictionary is not listed, or neither open nor loaded; then the
    /// waiting-article decision fills it once it has loaded. `.notFound`
    /// when the lookup finds nothing, also for a loaded dictionary without
    /// a reader.
    func pageContent(for entry: EntryReference) -> PageLookupResult? {
        guard let dict = DictionaryService.shared.dict(id: entry.sourceID),
              dict.isLoaded || dict.state == .loaded else { return nil }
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
    private nonisolated static func result(of found: MDictWordEntry,
                                   askedFor entry: EntryReference) -> PageLookupResult {
        let content = PageContent.loaded(html: found.article.html, css: nil)
        guard found.fallback != nil else { return PageLookupResult(entry: entry, content: content) }
        return PageLookupResult(entry: EntryReference(sourceID: entry.sourceID, key: found.key),
                                content: content, resolvedFrom: entry.key)
    }

    /// The instance number of `dict`, listed under `sourceID`: the last one
    /// given, or the next when another object is listed now.
    private func instance(of dict: MDict, listedAs sourceID: String) -> Int {
        var listing = listings[sourceID] ?? Listing(dict: nil, instance: 0)
        if listing.dict !== dict {
            listing.dict = dict
            listing.instance += 1
            listings[sourceID] = listing
        }
        return listing.instance
    }

    /// How far a listed dictionary has come, as the waiting-article
    /// decision reads it.
    private nonisolated static func readiness(of state: MDictLoadState) -> PendingPageSource.Readiness {
        switch state {
        case .loaded:
            return .ready
        case .unloaded, .loading, .metadataLoaded:
            return .opening
        case .error:
            // Nothing loads a failed dictionary again by itself.
            return .failed
        }
    }
}
