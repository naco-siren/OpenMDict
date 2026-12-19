//
//  OpenMDictCollectionLibrary.swift
//  OpenMDict-iOS
//
//  The library the group screens show and edit: the groups and
//  dictionaries of DictionaryService, its group session for a group that is
//  being created, and the lookup and bookmark counters of a group.
//

import Combine
import Foundation
import OpenMDictKit
import PadReaderCore
import PadReaderUI

final class OpenMDictCollectionLibrary: CollectionManagementDataSource {

    private var service: DictionaryService { .shared }

    // MARK: - Reading

    var collections: [SourceCollection] {
        service.groups.map(SourceCollection.init(group:))
    }

    func collection(_ id: String) -> SourceCollection? {
        service.group(id: id).map(SourceCollection.init(group:))
    }

    var sourceIDs: [String] {
        service.allDictionaries.map(\.id)
    }

    func source(_ id: String) -> SourceSummary? {
        service.dict(id: id).map(SourceSummary.init(dictionary:))
    }

    func memberChanges(ofCollection id: String) -> AnyPublisher<Void, Never>? {
        service.group(id: id)?.memberChanges
    }

    func counts(ofCollection id: String) -> [CollectionCount] {
        CollectionCount.openMDict(
            lookups: LookupCountService.shared.lookupCount(contextDictId: nil, contextGroupId: id),
            bookmarks: BookmarkCountService.shared.bookmarkCount(contextDictId: nil, contextGroupId: id)
        )
    }

    // MARK: - The group being created

    /// The draft lives in the service's one group session, so every
    /// library shares it.
    var draftMemberIDs: [String] {
        get { service.groupSession.pendingDictionaryIds }
        set { service.groupSession.pendingDictionaryIds = newValue }
    }

    /// The session publishes before it changes, so each change is passed on
    /// a main-queue turn later.
    var draftMemberChanges: AnyPublisher<[String], Never> {
        service.groupSession.$pendingDictionaryIds
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .eraseToAnyPublisher()
    }

    func discardDraft() {
        service.groupSession.reset()
    }

    // MARK: - Edits

    func createCollection(named name: String) -> String {
        service.createGroup(name: name).id
    }

    func renameCollection(_ id: String, to name: String) throws {
        try service.renameGroup(id: id, newName: name)
    }

    func deleteCollection(_ id: String) {
        service.deleteGroup(id: id)
    }

    func setMembers(_ memberIDs: [String], ofCollection id: String) {
        service.reorderDictionariesInGroup(groupId: id, newOrder: memberIDs)
    }

    func addMember(_ sourceID: String, toCollection id: String) {
        service.addDictionaryToGroup(groupId: id, dictId: sourceID)
    }

    func removeMember(_ sourceID: String, fromCollection id: String) {
        service.removeDictionaryFromGroup(groupId: id, dictId: sourceID)
    }
}

extension SourceCollection {
    /// A group with its members as stored, which may name dictionaries this
    /// device has not loaded.
    init(group: MDicts) {
        self.init(
            id: group.id, name: group.name, isDefault: group.isDefault, sourceIDs: group.dictionaryIds,
            createdAt: group.createdAt, modifiedAt: group.modifiedAt
        )
    }
}

extension SourceSummary {
    init(dictionary: MDict) {
        self.init(title: dictionary.preferredTitle, phase: SourcePhase(dictionary.state))
    }
}

extension MDicts {
    /// Changes of the dictionaries in the group. `items` publishes before
    /// it changes, so each change is passed on a main-queue turn later.
    var memberChanges: AnyPublisher<Void, Never> {
        $items
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .map { _ in }
            .eraseToAnyPublisher()
    }
}

extension CollectionCount {
    /// A group's lookup and bookmark counters, in this order.
    static func openMDict(lookups: Int, bookmarks: Int) -> [CollectionCount] {
        [
            CollectionCount(title: L10n.GroupInfo.lookupCount, symbol: "number.circle", value: lookups),
            CollectionCount(title: L10n.GroupInfo.bookmarkCount, symbol: "bookmark", value: bookmarks),
        ]
    }
}

extension CollectionManagement {
    /// The group screens over `dataSource`, in the app's words.
    static func openMDict(
        _ dataSource: any CollectionManagementDataSource = OpenMDictCollectionLibrary()
    ) -> CollectionManagement {
        CollectionManagement(
            dataSource: dataSource, strings: .openMDict, symbols: .openMDict,
            log: { debugLog($0, file: $1, line: $2) }
        )
    }
}

extension CollectionManagementStrings {
    /// One formatter for the process, made when the first date is shown,
    /// so dates keep the format of that moment.
    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    static var openMDict: CollectionManagementStrings {
        CollectionManagementStrings(
            title: L10n.GroupInfo.group,
            newCollection: L10n.GroupInfo.newGroup,
            defaultCollectionTitle: L10n.GroupInfo.allDictionaries,
            defaultNameHeader: L10n.GroupInfo.groupName,
            nameHeader: L10n.GroupInfo.customName,
            untitled: L10n.GroupInfo.untitledGroup,
            emptyName: L10n.GroupInfo.nameCannotBeEmpty,
            nameTaken: L10n.GroupInfo.nameAlreadyTaken,
            membersHeader: L10n.GroupInfo.containedItems,
            memberCount: { L10n.dictionaryCount($0) },
            addMembersPrompt: L10n.GroupInfo.tapToAddDictionaries,
            needsMembers: L10n.GroupInfo.addAtLeastOne,
            reorderMembers: L10n.GroupInfo.reorderDictionaries,
            detailsHeader: L10n.GroupInfo.groupInfoHeader,
            created: L10n.GroupInfo.created,
            modified: L10n.GroupInfo.modified,
            date: { Self.dateFormatter.string(from: $0) },
            deleteCollection: L10n.GroupInfo.deleteGroup,
            deleteCollectionMessage: { L10n.GroupInfo.deleteGroupMessage(name: $0 ?? "this group") },
            discardNewTitle: L10n.GroupInfo.discardNewGroupTitle,
            discardNewMessage: L10n.GroupInfo.discardNewGroupMessage,
            discardChangesTitle: L10n.discardChangesTitle,
            discardChangesMessage: L10n.discardChangesMessage,
            keepEditing: L10n.keepEditing,
            discard: L10n.discard,
            cancel: L10n.cancel,
            delete: L10n.delete,
            membersTitle: L10n.DictEditor.dictionaries,
            noSelectionTitle: L10n.DictEditor.noSelection,
            noSelectionMessage: L10n.DictEditor.noSelectionSubtitle,
            inCollectionHeader: L10n.DictEditor.inThisGroup,
            availableHeader: L10n.DictEditor.available,
            noMembers: L10n.DictEditor.noDictionariesInGroup,
            allAdded: L10n.DictEditor.allAdded,
            orderHeader: L10n.DictEditor.sectionDictionaries,
            noSources: L10n.DictEditor.noDictionaries
        )
    }
}

extension CollectionManagementSymbols {
    /// Dictionaries are books: filled ones are in the group, outlined ones
    /// can be added.
    static var openMDict: CollectionManagementSymbols {
        CollectionManagementSymbols(members: "books.vertical", member: "book.closed.fill", candidate: "book.closed")
    }
}
