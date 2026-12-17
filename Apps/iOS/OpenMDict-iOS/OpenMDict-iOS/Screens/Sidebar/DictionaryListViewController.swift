//
//  DictionaryListViewController.swift
//  OpenMDict-iOS
//
//  OpenMDict's sidebar: PadReaderUI's library sidebar with the user's
//  dictionaries and groups, and the management actions as destinations.
//

import OpenMDictKit
import PadReaderCore
import PadReaderUI
import UIKit

class DictionaryListViewController: LibrarySidebarViewController {

    // MARK: - Callbacks

    var onGroupSelected: ((MDicts) -> Void)?
    var onDictionarySelected: ((MDict) -> Void)?
    var onImportDictionarySelected: (() -> Void)?
    /// Receives the dictionary's id.
    var onDictionaryInfoSelected: ((String) -> Void)? {
        get { onSourceInfoSelected }
        set { onSourceInfoSelected = newValue }
    }
    /// Receives the group's id.
    var onGroupInfoSelected: ((String) -> Void)? {
        get { onCollectionInfoSelected }
        set { onCollectionInfoSelected = newValue }
    }
    var onAddGroupSelected: (() -> Void)?
    var onBookmarksSelected: (() -> Void)?
    var onLookupHistorySelected: (() -> Void)?
    var onManagePresetsSelected: (() -> Void)?
    var onNewUserGuideSelected: (() -> Void)?
    var onChangeAppIconSelected: (() -> Void)?
    /// "Article Search Indexing" tapped (row only shown on iOS 26+).
    var onArticleIndexSelected: (() -> Void)?
    var onTroubleshootSelected: (() -> Void)?
    var onAICoachSelected: (() -> Void)?
    /// The article-embedding throughput test, offered in DEBUG builds only.
    var onArticleEmbedPOCSelected: (() -> Void)?

    // MARK: - Data Providers

    private let library: OpenMDictSidebarLibrary

    /// Dictionary/group data source. Defaults to production singleton.
    var dictionaryProvider: any DictionaryDataProvider {
        get { library.dictionaries }
        set { library.dictionaries = newValue }
    }

    /// Dictionary metadata source. Defaults to production singleton.
    var metadataProvider: any DictMetadataProvider {
        get { library.metadata }
        set { library.metadata = newValue }
    }

    // MARK: - State

    /// Current app mode (updated by MainSplitViewController). What is
    /// selected here shows in the other columns in lookup mode only.
    var appMode: AppMode = .lookup {
        didSet { isBrowsing = appMode == .lookup }
    }

    /// When true, hides iCloud status and respects the tutorial-specific
    /// collapse/expand state.
    var isTutorialMode = false {
        didSet { library.hidesSync = isTutorialMode }
    }

    /// When true, the "All Dictionaries" section is collapsed. Tutorial only.
    var tutorialDefaultGroupCollapsed = false

    /// When true, the "My Groups" section is collapsed. Tutorial only.
    /// Import tutorial: true (no user groups to show).
    /// Groups tutorial: false (show "Favorites" group).
    var tutorialMyGroupsCollapsed = true

    // MARK: - Init

    init() {
        library = OpenMDictSidebarLibrary()
        super.init(dataSource: library, strings: .openMDict, symbols: .openMDict)

        onCollectionSelected = { [weak self] id in
            guard let self, let group = dictionaryProvider.group(id: id) else { return }
            onGroupSelected?(group)
        }
        onSourceSelected = { [weak self] id in
            guard let self, let dict = dictionaryProvider.dict(id: id) else { return }
            onDictionarySelected?(dict)
        }
        onDestinationSelected = { [weak self] in self?.open($0) }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - LibrarySidebarViewController

    override var destinations: [SidebarDestination] { OpenMDictDestination.forSidebar }

    override var collapsedSections: Set<LibrarySidebarSection> {
        guard isTutorialMode else { return [] }
        var collapsed: Set<LibrarySidebarSection> = []
        if tutorialDefaultGroupCollapsed { collapsed.insert(.sources) }
        if tutorialMyGroupsCollapsed { collapsed.insert(.collections) }
        return collapsed
    }

    /// The user can have signed in to or out of iCloud meanwhile, and cloud
    /// sync can have been enabled after this view controller was created
    /// (setup flow).
    override func sceneDidActivate() {
        library.refreshAccountStatus()
        debugLog("🪄 sidebar didBecomeActive → \(AICoach.diagnosticSummary)")
    }

    /// Says on the console why a tap on a dictionary does nothing.
    override func unavailableSourceTapped(_ id: String, details: Bool) {
        if details {
            print("⚠️ Info action ignored: dictionary \(id.prefix(8))... not fully loaded")
        } else if let dict = dictionaryProvider.dict(id: id) {
            let message = dict.state == .loading ? L10n.loading : L10n.Sidebar.dictionaryNotLoaded
            print("⚠️ \(message): \(dict.metadata?.title ?? dict.id)")
        }
    }

    private func open(_ destination: SidebarDestination) {
        guard let place = OpenMDictDestination(rawValue: destination.id) else { return }
        switch place {
        case .aiCoach: onAICoachSelected?()
        case .bookmarks: onBookmarksSelected?()
        case .lookupHistory: onLookupHistorySelected?()
        case .addGroup: onAddGroupSelected?()
        case .importDictionary: onImportDictionarySelected?()
        case .managePresets: onManagePresetsSelected?()
        case .newUserGuide: onNewUserGuideSelected?()
        case .iCloudTroubleshoot: onTroubleshootSelected?()
        case .changeAppIcon: onChangeAppIconSelected?()
        case .articleIndex: onArticleIndexSelected?()
        case .articleEmbedPOC: onArticleEmbedPOCSelected?()
        case .settings:
            if let url = URL(string: UIApplication.openSettingsURLString) {
                UIApplication.shared.open(url)
            }
        }
    }

    // MARK: - Selecting from outside

    func setActiveGroup(_ group: MDicts) {
        setActiveCollection(group.id)
    }

    func setActiveDictionary(_ dict: MDict) {
        setActiveSource(dict.id)
    }

    /// Programmatically select the Bookmarks sidebar item (called by keyboard shortcut)
    func selectBookmarksItem() { selectDestination(OpenMDictDestination.bookmarks.rawValue) }

    /// Programmatically select the Lookup History sidebar item (called by keyboard shortcut)
    func selectLookupHistoryItem() { selectDestination(OpenMDictDestination.lookupHistory.rawValue) }

    /// Programmatically select the management "Add New Group" sidebar item
    func selectMgmtAddGroupItem() { selectDestination(OpenMDictDestination.addGroup.rawValue) }

    /// Programmatically select the management "Import Dictionary" sidebar item
    func selectMgmtImportItem() { selectDestination(OpenMDictDestination.importDictionary.rawValue) }

    /// Deselect management-related items (called when switching back to lookup mode)
    func deselectManagementItems() {
        deselect([
            .destination(OpenMDictDestination.importDictionary.rawValue, in: .sources),
            .destination(OpenMDictDestination.importDictionary.rawValue, in: .destinations),
            .destination(OpenMDictDestination.addGroup.rawValue, in: .destinations),
        ])
    }

    /// Expand the "All Dictionaries" section with animation. Tutorial only.
    func expandDefaultGroup(animated: Bool = true) {
        tutorialDefaultGroupCollapsed = false
        expand(.sources, animated: animated)
    }

    // MARK: - iCloud Sync Alerts

    override func syncStatusTapped(on item: LibrarySidebarItem) {
        switch item.kind {
        case .source: showSyncStatus(ofDictionary: item.id)
        case .collection where item.section == .sources: showSyncStatusOfAllDictionaries()
        case .collection: showSyncStatus(ofGroup: item.id)
        case .header: showSyncStatusOfMyGroups()
        case .destination: break
        }
    }

    private func showSyncStatus(ofDictionary dictId: String) {
        guard let status = library.syncState(ofSource: dictId) else { return }
        let dictName = library.source(dictId)?.title ?? dictId.prefix(16).description

        switch status {
        case .synced:
            showAlert(L10n.SyncStatus.syncedTitle, L10n.SyncStatus.syncedDictMessage(name: dictName))
        case .pending:
            showAlert(L10n.SyncStatus.syncingTitle, L10n.SyncStatus.syncingMessage(name: dictName))
        case .tooLarge:
            let sizeString = Self.formattedSize(kb: metadataProvider.find(dictId: dictId)?.totalSizeKB ?? 0)
            showAlert(L10n.SyncStatus.cannotSyncTitle,
                      L10n.SyncStatus.cannotSyncTooLargeMessage(name: dictName, size: sizeString))
        case .failed:
            showAlert(L10n.SyncStatus.syncErrorTitle, L10n.SyncStatus.syncErrorMessage(name: dictName))
        }
    }

    private func showSyncStatusOfAllDictionaries() {
        guard let status = library.syncHealth(of: .sources) else { return }
        showAlert(for: status, healthy: (L10n.SyncStatus.iCloudHealthyTitle, L10n.SyncStatus.iCloudHealthyMessage))
    }

    private func showSyncStatusOfMyGroups() {
        guard let status = library.syncHealth(of: .collections) else { return }
        let hasGroups = library.collections.contains { !$0.isDefault }
        showAlert(for: status, healthy: (
            L10n.SyncStatus.iCloudHealthyTitle,
            hasGroups ? L10n.SyncStatus.iCloudGroupsHealthyMessage : L10n.SyncStatus.iCloudNoGroupsMessage
        ))
    }

    private func showSyncStatus(ofGroup groupId: String) {
        let groupName = dictionaryProvider.group(id: groupId)?.name ?? groupId.prefix(16).description
        let status = library.syncHealth(ofCollection: groupId) ?? .healthy
        showAlert(for: status, healthy: (
            L10n.SyncStatus.syncedTitle, L10n.SyncStatus.syncedGroupMessage(name: groupName)
        ))
    }

    private func showAlert(for status: SyncHealth, healthy: (title: String, message: String)) {
        switch status {
        case .healthy:
            showAlert(healthy.title, healthy.message)
        case .syncing:
            showAlert(L10n.SyncStatus.iCloudSyncingTitle, L10n.SyncStatus.iCloudSyncingMessage)
        case .interrupted, .failed:
            showAlert(L10n.SyncStatus.iCloudIssueTitle, L10n.SyncStatus.iCloudIssueMessage)
        }
    }

    private func showAlert(_ title: String, _ message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: L10n.ok, style: .default))
        present(alert, animated: true)
    }

    /// Format KB size into a human-readable string (e.g. "323.76 MB")
    private static func formattedSize(kb: Int64) -> String {
        let bytes = Double(kb) * 1024
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: Int64(bytes))
    }
}
