//
//  OpenMDictSidebarLibrary.swift
//  OpenMDict-iOS
//
//  The library OpenMDict's sidebar shows: the dictionaries and groups of
//  DictionaryService, the iCloud records of DictMetadataService, and the
//  state of the user's iCloud account. The tutorials put made-up providers
//  in place of the two services.
//

import CloudKit
import Combine
import OpenMDictKit
import PadReaderCore
import PadReaderUI

/// One per sidebar.
final class OpenMDictSidebarLibrary: LibrarySidebarDataSource {

    // MARK: - Providers

    // Set before the sidebar's view loads.

    /// Dictionary/group data source. Defaults to production singleton.
    var dictionaries: any DictionaryDataProvider = DictionaryService.shared

    /// Dictionary metadata source. Defaults to production singleton.
    var metadata: any DictMetadataProvider = DictMetadataService.shared

    /// Whether to show nothing about iCloud, as for made-up dictionaries.
    var hidesSync = false

    // MARK: - Library

    var collections: [SourceCollection] {
        dictionaries.groups.map {
            SourceCollection(id: $0.id, name: $0.name, isDefault: $0.isDefault, sourceIDs: $0.items.map(\.id))
        }
    }

    func source(_ id: String) -> SourceSummary? {
        dictionaries.dict(id: id).map { SourceSummary(title: $0.preferredTitle, phase: SourcePhase($0.state)) }
    }

    func reorderCollections(_ ids: [String]) {
        dictionaries.reorderUserGroups(newOrder: ids)
    }

    func deleteCollection(_ id: String) {
        dictionaries.deleteGroup(id: id)
    }

    // MARK: - Changes

    private let changeSubject = PassthroughSubject<LibrarySidebarChange, Never>()
    private var cancellables = Set<AnyCancellable>()
    /// Subscriptions to individual MDict.$state (re-created when list changes)
    private var dictStateCancellables = Set<AnyCancellable>()
    /// Subscriptions to each MDicts.$items (re-created when groups change)
    private var groupItemsCancellables = Set<AnyCancellable>()

    /// The providers are followed from the subscription on: the sidebar has
    /// just listed what they hold then. They publish before they change, so
    /// each change is passed on a main-queue turn later.
    var changes: AnyPublisher<LibrarySidebarChange, Never> {
        Deferred { [self] in
            follow()
            return changeSubject
        }
        .eraseToAnyPublisher()
    }

    private func follow() {
        cancellables.removeAll()

        // Dictionaries imported or deleted.
        dictionaries.allDictionariesPublisher
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                followDictionaryStates()
                // Cloud sync may have been enabled mid-session (setup flow:
                // CoreData reloads with CloudKit=true).
                refreshAccountStatus()
                changeSubject.send(.outline)
            }
            .store(in: &cancellables)

        // Groups added, removed, reordered, or replaced by new MDicts after
        // an iCloud import, which can be a rename only.
        dictionaries.groupsPublisher
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                followGroupItems()
                changeSubject.send([.outline, .names])
            }
            .store(in: &cancellables)

        followDictionaryStates()
        followGroupItems()

        // Groups renamed, dictionaries renamed on another device.
        dictionaries.displayNameRevisionPublisher
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.changeSubject.send(.names)
            }
            .store(in: &cancellables)

        // cloudSyncStatus changed after an upload or download.
        metadata.revisionPublisher
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.changeSubject.send(.status)
            }
            .store(in: &cancellables)

        refreshAccountStatus()
    }

    private func followDictionaryStates() {
        dictStateCancellables.removeAll()

        for dict in dictionaries.allDictionaries {
            dict.$state
                .dropFirst()
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in
                    self?.changeSubject.send(.status)
                }
                .store(in: &dictStateCancellables)
        }
    }

    /// Dictionaries added to or removed from a group.
    private func followGroupItems() {
        groupItemsCancellables.removeAll()

        for group in dictionaries.groups {
            group.$items
                .dropFirst()
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in
                    self?.changeSubject.send(.outline)
                }
                .store(in: &groupItemsCancellables)
        }
    }

    // MARK: - iCloud

    /// The last known state of the iCloud account; nil while sync is off.
    /// Starts as available, so that the first rows have their icons;
    /// `refreshAccountStatus()` corrects it.
    private var accountStatus: CKAccountStatus? =
        SyncModeService.shared.isCloudSyncEnabled ? .available : nil

    /// Asks for the account's state again. The user can have signed in or
    /// out, or chosen another sync mode, since it was read last.
    func refreshAccountStatus() {
        guard SyncModeService.shared.isCloudSyncEnabled else {
            if accountStatus != nil {
                accountStatus = nil
                changeSubject.send(.status)
            }
            return
        }
        Task {
            let container = CKContainer(identifier: AppIdentifiers.cloudKitContainerID)
            let status = try? await container.accountStatus()
            accountStatus = status ?? .couldNotDetermine
            changeSubject.send(.status)
        }
    }

    private var showsSync: Bool {
        !hidesSync && SyncModeService.shared.isCloudSyncEnabled
    }

    func syncState(ofSource id: String) -> SourceSyncState? {
        guard showsSync, let record = metadata.find(dictId: id) else { return nil }
        // Downloading is an in-memory flag, not written to CoreData to avoid
        // CloudKit export ping-pong. Synced in iCloud but not loaded on this
        // device yet means queued for download, after a fresh install or a
        // mirroring reset.
        return .shown(
            recorded: SourceSyncState(recorded: record.cloudSyncStatus),
            isTransferring: metadata.downloadingDictIds.contains(id),
            isInLibrary: dictionaries.dict(id: id) != nil
        )
    }

    /// The account does not count here: a group says how its own
    /// dictionaries stand.
    func syncHealth(ofCollection id: String) -> SyncHealth? {
        guard showsSync else { return nil }
        guard let group = dictionaries.group(id: id) else { return .healthy }

        let downloading = metadata.downloadingDictIds
        return .ofCollection(group.items.lazy.compactMap { dict in
            self.metadata.find(dictId: dict.id).map {
                SyncHealth(recorded: SourceSyncState(recorded: $0.cloudSyncStatus),
                           isTransferring: downloading.contains(dict.id))
            }
        })
    }

    /// Every dictionary with a record counts for the first section, loaded
    /// on this device or not.
    func syncHealth(of section: LibrarySidebarSection) -> SyncHealth? {
        guard showsSync else { return nil }
        let account = accountStatus.map(SyncHealth.init(account:))
        switch section {
        case .sources:
            let downloading = metadata.downloadingDictIds
            return .ofAllSources(metadata.loadAll().lazy.map {
                SyncHealth(recorded: SourceSyncState(recorded: $0.cloudSyncStatus),
                           isTransferring: downloading.contains($0.dictId))
            }, account: account)
        case .collections:
            // DictionaryService keeps the default group first, so it is
            // left out by its position.
            return .ofUserCollections(dictionaries.groups.dropFirst().lazy.compactMap {
                self.syncHealth(ofCollection: $0.id)
            }, account: account)
        case .destinations:
            return nil
        }
    }
}

extension SourcePhase {
    nonisolated init(_ state: MDictLoadState) {
        switch state {
        case .unloaded: self = .unloaded
        case .loading: self = .loading
        case .metadataLoaded: self = .described
        case .loaded: self = .ready
        case .error: self = .failed
        }
    }
}

extension SourceSyncState {
    /// The state in a dictionary's record, or nil when the record holds a
    /// value this version does not know.
    nonisolated init?(recorded rawValue: Int16) {
        switch CloudSyncStatus(rawValue: rawValue) {
        case .pending?: self = .pending
        case .synced?: self = .synced
        case .tooLarge?: self = .tooLarge
        case .error?: self = .failed
        case nil: return nil
        }
    }
}

extension SyncHealth {
    /// What the iCloud account alone says about syncing.
    nonisolated init(account status: CKAccountStatus) {
        switch status {
        case .available: self = .healthy
        case .noAccount, .restricted: self = .failed
        case .temporarilyUnavailable, .couldNotDetermine: self = .interrupted
        @unknown default: self = .interrupted
        }
    }
}

extension LibrarySidebarStrings {
    static var openMDict: LibrarySidebarStrings {
        LibrarySidebarStrings(
            title: "OpenMDict",
            backButton: L10n.Sidebar.dictionaries,
            collectionsHeader: L10n.Sidebar.myGroups,
            destinationsHeader: L10n.Sidebar.management,
            editInfo: L10n.Sidebar.editInfo,
            viewInfo: L10n.Sidebar.viewInfo,
            moveUp: L10n.Sidebar.moveUp,
            moveDown: L10n.Sidebar.moveDown,
            deleteCollection: L10n.Sidebar.deleteGroup,
            deleteCollectionMessage: { L10n.GroupInfo.deleteGroupMessage(name: $0 ?? "this group") },
            cancel: L10n.cancel,
            delete: L10n.delete
        )
    }
}

extension LibrarySidebarSymbols {
    /// Dictionaries are books: filled ones in All Dictionaries, outlined
    /// ones in the groups that list them once more.
    static var openMDict: LibrarySidebarSymbols {
        LibrarySidebarSymbols(
            defaultCollection: "books.vertical.fill",
            collection: "folder",
            selectedCollection: "folder.fill",
            source: "book.closed.fill",
            openSource: "book.fill",
            member: "book.closed",
            openMember: "book"
        )
    }
}
