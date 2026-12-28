//
//  MockGroupManagementDataSource.swift
//  OpenMDict-iOS
//
//  Mock CollectionManagementDataSource for the Dictionary Groups tutorial.
//  Provides a "Japanese" group with JMDict, KANJIDIC2, Unihan members
//  and fake statistics (lookup=514, bookmarks=114).
//

import Combine
import Foundation
import OpenMDictKit
import PadReaderCore
import PadReaderUI

final class MockGroupManagementDataSource: CollectionManagementDataSource {

    static let tutorialGroupId = "__tutorial_user_group__"

    // Reuse the shared mock dicts from MockDictionaryDataProvider
    private let dictProvider: MockDictionaryDataProvider

    init(dictProvider: MockDictionaryDataProvider) {
        self.dictProvider = dictProvider
    }

    var collections: [SourceCollection] {
        dictProvider.groups.map(SourceCollection.init(group:))
    }

    func collection(_ id: String) -> SourceCollection? {
        dictProvider.group(id: id).map(SourceCollection.init(group:))
    }

    var sourceIDs: [String] {
        dictProvider.allDictionaries.map(\.id)
    }

    func source(_ id: String) -> SourceSummary? {
        dictProvider.dict(id: id).map(SourceSummary.init(dictionary:))
    }

    func memberChanges(ofCollection id: String) -> AnyPublisher<Void, Never>? {
        dictProvider.group(id: id)?.memberChanges
    }

    func counts(ofCollection id: String) -> [CollectionCount] {
        CollectionCount.openMDict(lookups: 514, bookmarks: 114)
    }

    // Tutorial doesn't use creating mode — the draft is the real session's
    // (it won't be accessed since we only use managing mode)

    var draftMemberIDs: [String] {
        get { DictionaryService.shared.groupSession.pendingDictionaryIds }
        set { DictionaryService.shared.groupSession.pendingDictionaryIds = newValue }
    }

    var draftMemberChanges: AnyPublisher<[String], Never> {
        DictionaryService.shared.groupSession.$pendingDictionaryIds
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .eraseToAnyPublisher()
    }

    func discardDraft() {
        DictionaryService.shared.groupSession.reset()
    }

    // No-ops for mutations (tutorial is view-only)
    func createCollection(named name: String) -> String { MDicts().id }
    func renameCollection(_ id: String, to name: String) throws {}
    func deleteCollection(_ id: String) {}
    func setMembers(_ memberIDs: [String], ofCollection id: String) {}
    func addMember(_ sourceID: String, toCollection id: String) {}
    func removeMember(_ sourceID: String, fromCollection id: String) {}
}
