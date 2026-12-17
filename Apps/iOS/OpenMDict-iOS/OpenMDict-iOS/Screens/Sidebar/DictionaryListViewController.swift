//
//  DictionaryListViewController.swift
//  OpenMDict-iOS
//
//  Sidebar with outline groups using custom cell subclasses.
//  Uses updateConfiguration(using:) pattern from WWDC 2020 "Modern cell configuration".
//
//  Key patterns:
//  1. Custom UICollectionViewListCell subclasses override updateConfiguration(using:)
//  2. Cells query state via SidebarStateProvider protocol (weak reference to VC)
//  3. State changes trigger setNeedsUpdateConfiguration() on visible cells
//  4. No reloadItems/reconfigureItems needed - cells update themselves
//

import Combine
import OpenMDictKit
import PadReaderCore
import PadReaderUI
import UIKit

class DictionaryListViewController: UIViewController, SidebarStateProvider {
    
    // MARK: - Callbacks
    
    var onGroupSelected: ((MDicts) -> Void)?
    var onDictionarySelected: ((MDict) -> Void)?
    var onImportDictionarySelected: (() -> Void)?
    var onDictionaryInfoSelected: ((String) -> Void)?  // dictId
    var onGroupInfoSelected: ((String) -> Void)?       // groupId
    var onAddGroupSelected: (() -> Void)?
    var onBookmarksSelected: (() -> Void)?
    var onLookupHistorySelected: (() -> Void)?
    var onManagePresetsSelected: (() -> Void)?
    var onNewUserGuideSelected: (() -> Void)?
    var onChangeAppIconSelected: (() -> Void)?
    /// M15: "Article Search Indexing" tapped (row only shown on iOS 26+).
    var onArticleIndexSelected: (() -> Void)?
    var onTroubleshootSelected: (() -> Void)?
    var onAICoachSelected: (() -> Void)?
    /// DEBUG-only: M15 Phase 3.0.5 article-embedding POC entry. Wired by
    /// MainSplitViewController only under `#if DEBUG`; in release builds
    /// the management section never includes the `.articleEmbedPOC` row,
    /// so this callback is unreachable.
    var onArticleEmbedPOCSelected: (() -> Void)?

    // MARK: - Data Providers

    private let library = OpenMDictSidebarLibrary()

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

    // MARK: - Compact Sidebar Mode

    /// When `true`, the sidebar is configured for compact tab bar mode:
    /// - Collection view top is pinned to safe area (fixes nav bar overlap in child VC context)
    /// - Management section is hidden (covered by the Management tab)
    /// Must be set **before** the view loads.
    var isCompactSidebarMode = false

    // MARK: - SidebarStateProvider

    /// Whether the sidebar is in edit mode
    var isEditingMode: Bool { isEditing }

    /// Current app mode (updated by MainSplitViewController)
    var appMode: AppMode = .lookup
    
    /// Currently active group (when a group is selected)
    private(set) var activeGroupId: String? = nil
    
    /// Currently active dictionary and whether it was selected via a mirror
    private(set) var activeDict: (id: String, mirrored: Bool)? = nil

    /// When true, relaxes guards that require `.loaded` state, hides iCloud status,
    /// and respects tutorial-specific collapse/expand state.
    var isTutorialMode = false {
        didSet { library.hidesSync = isTutorialMode }
    }

    /// When true, the "All Dictionaries" section is collapsed. Tutorial only.
    var tutorialDefaultGroupCollapsed = false

    /// When true, the "My Groups" section is collapsed. Tutorial only.
    /// Import tutorial: true (no user groups to show).
    /// Groups tutorial: false (show "Favorites" group).
    var tutorialMyGroupsCollapsed = true

    /// Expand the "All Dictionaries" section with animation. Tutorial only.
    func expandDefaultGroup(animated: Bool = true) {
        tutorialDefaultGroupCollapsed = false
        guard let defaultGroup = groups.first(where: { $0.isDefault }) else { return }
        let item = LibrarySidebarItem.collection(defaultGroup.id, in: .sources)
        var snapshot = dataSource.snapshot(for: .sources)
        snapshot.expand([item])
        dataSource.apply(snapshot, to: .sources, animatingDifferences: animated)
    }

    /// Handle info button tap from cell
    func didTapInfoButton(forDictId dictId: String) {
        // Guard: only allow info action for fully loaded dictionaries
        guard source(dictId)?.phase == .ready else {
            print("⚠️ Info action ignored: dictionary \(dictId.prefix(8))... not fully loaded")
            return
        }
        
        // Exit edit mode first
        setEditing(false, animated: true)
        // Then notify to show dictionary info
        onDictionaryInfoSelected?(dictId)
    }
    
    /// Handle info button tap from group cell
    func didTapInfoButton(forGroupId groupId: String) {
        // Exit edit mode first
        setEditing(false, animated: true)
        // Then notify to show group info
        onGroupInfoSelected?(groupId)
    }

    // MARK: - Library (SidebarStateProvider)

    func collection(_ id: String) -> SourceCollection? {
        groups.first { $0.id == id }
    }

    func source(_ id: String) -> SidebarSource? {
        library.source(id)
    }

    func syncState(ofSource id: String) -> SourceSyncState? {
        library.syncState(ofSource: id)
    }

    func syncHealth(ofCollection id: String) -> SyncHealth? {
        library.syncHealth(ofCollection: id)
    }

    func syncHealth(of section: LibrarySidebarSection) -> SyncHealth? {
        library.syncHealth(of: section)
    }

    // MARK: - iCloud Sync Alerts (SidebarStateProvider)

    func didTapSyncStatus(forDictId dictId: String) {
        guard let status = syncState(ofSource: dictId) else { return }
        let dictName = source(dictId)?.title ?? dictId.prefix(16).description
        let metadata = metadataProvider.find(dictId: dictId)

        let title: String
        let message: String
        switch status {
        case .synced:
            title = L10n.SyncStatus.syncedTitle
            message = L10n.SyncStatus.syncedDictMessage(name: dictName)
        case .pending:
            title = L10n.SyncStatus.syncingTitle
            message = L10n.SyncStatus.syncingMessage(name: dictName)
        case .tooLarge:
            title = L10n.SyncStatus.cannotSyncTitle
            let sizeString = Self.formattedSize(kb: metadata?.totalSizeKB ?? 0)
            message = L10n.SyncStatus.cannotSyncTooLargeMessage(name: dictName, size: sizeString)
        case .failed:
            title = L10n.SyncStatus.syncErrorTitle
            message = L10n.SyncStatus.syncErrorMessage(name: dictName)
        }
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: L10n.ok, style: .default))
        present(alert, animated: true)
    }

    func didTapSectionSyncStatus() {
        guard let status = syncHealth(of: .sources) else { return }
        let title: String
        let message: String
        switch status {
        case .healthy:
            title = L10n.SyncStatus.iCloudHealthyTitle
            message = L10n.SyncStatus.iCloudHealthyMessage
        case .syncing:
            title = L10n.SyncStatus.iCloudSyncingTitle
            message = L10n.SyncStatus.iCloudSyncingMessage
        case .interrupted, .failed:
            title = L10n.SyncStatus.iCloudIssueTitle
            message = L10n.SyncStatus.iCloudIssueMessage
        }
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: L10n.ok, style: .default))
        present(alert, animated: true)
    }

    func didTapMyGroupsSyncStatus() {
        guard let status = syncHealth(of: .collections) else { return }
        let title: String
        let message: String
        switch status {
        case .healthy:
            title = L10n.SyncStatus.iCloudHealthyTitle
            let userGroups = groups.filter { !$0.isDefault }
            message = userGroups.isEmpty
                ? L10n.SyncStatus.iCloudNoGroupsMessage
                : L10n.SyncStatus.iCloudGroupsHealthyMessage
        case .syncing:
            title = L10n.SyncStatus.iCloudSyncingTitle
            message = L10n.SyncStatus.iCloudSyncingMessage
        case .interrupted, .failed:
            title = L10n.SyncStatus.iCloudIssueTitle
            message = L10n.SyncStatus.iCloudIssueMessage
        }
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: L10n.ok, style: .default))
        present(alert, animated: true)
    }

    func didTapGroupSyncStatus(forGroupId groupId: String) {
        let groupName = collection(groupId)?.name ?? groupId.prefix(16).description
        let status = syncHealth(ofCollection: groupId) ?? .healthy

        let title: String
        let message: String
        switch status {
        case .healthy:
            title = L10n.SyncStatus.syncedTitle
            message = L10n.SyncStatus.syncedGroupMessage(name: groupName)
        case .syncing:
            title = L10n.SyncStatus.iCloudSyncingTitle
            message = L10n.SyncStatus.iCloudSyncingMessage
        case .interrupted, .failed:
            title = L10n.SyncStatus.iCloudIssueTitle
            message = L10n.SyncStatus.iCloudIssueMessage
        }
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

    // MARK: - Data
    
    private var groups: [SourceCollection] { library.collections }
    private var dataSource: UICollectionViewDiffableDataSource<Section, LibrarySidebarItem>!
    
    // MARK: - Subscriptions
    
    private var libraryCancellable: AnyCancellable?

    private typealias Section = LibrarySidebarSection

    /// The management section's rows as last shown, by id.
    private var shownDestinations: [String: SidebarDestination] = [:]

    // MARK: - UI
    
    private lazy var collectionView: UICollectionView = {
        var config = UICollectionLayoutListConfiguration(appearance: .sidebar)
        config.headerMode = .none
        
        // Trailing swipe: delete user groups
        config.trailingSwipeActionsConfigurationProvider = { [weak self] indexPath in
            guard let self,
                  let item = self.dataSource?.itemIdentifier(for: indexPath),
                  item.kind == .collection, item.section == .collections else {
                return nil
            }
            let id = item.id
            
            let deleteAction = UIContextualAction(style: .destructive, title: L10n.delete) { [weak self] _, _, completion in
                self?.confirmDeleteGroup(id: id)
                completion(true)
            }
            deleteAction.image = UIImage(systemName: "trash")
            return UISwipeActionsConfiguration(actions: [deleteAction])
        }
        
        let layout = UICollectionViewCompositionalLayout.list(using: config)
        
        let cv = UICollectionView(frame: .zero, collectionViewLayout: layout)
        cv.translatesAutoresizingMaskIntoConstraints = false
        cv.delegate = self
        return cv
    }()
    
    // MARK: - Lifecycle
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        navigationItem.backButtonDisplayMode = .minimal
        navigationItem.backButtonTitle = L10n.Sidebar.dictionaries
        
        title = "OpenMDict"
        navigationController?.navigationBar.prefersLargeTitles = true
        navigationItem.largeTitleDisplayMode = .always
        
        // Edit button (system editButtonItem handles Edit/Done toggle)
        navigationItem.rightBarButtonItem = editButtonItem
        
        // In compact sidebar mode the nav controller is a manually-added child VC
        // of the tab bar controller (via addChild), NOT one of its managed tabs.
        // UITabBarController only propagates safe area to its own viewControllers,
        // so the nav bar height never reaches this VC's safeAreaInsets.
        // Setting edgesForExtendedLayout = [] tells the UINavigationController to
        // place this VC's view BELOW the nav bar instead of behind it — this changes
        // the view frame directly and doesn't rely on safe area propagation.
        if isCompactSidebarMode {
            edgesForExtendedLayout = []
        }

        view.backgroundColor = .systemGroupedBackground
        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        
        configureDataSource()
        applySnapshot(animated: false)
        setupSubscriptions()
        
        // Apply any pending selection (set before view was loaded)
        applyPendingSelection()
    }
    
    /// Apply pending selection after snapshot is ready
    private func applyPendingSelection() {
        if let groupId = activeGroupId {
            // Find the group to determine if it's default
            let isDefault = groups.first(where: { $0.id == groupId })?.isDefault ?? false
            if let indexPath = dataSource.indexPath(for: .collection(groupId, in: isDefault ? .sources : .collections)) {
                collectionView.selectItem(at: indexPath, animated: false, scrollPosition: [])
                invalidateVisibleCellConfigurations()
            }
        } else if let dictInfo = activeDict {
            // TODO: Handle pending dictionary selection if needed
            _ = dictInfo
        }
    }
    
    /// Called when editing mode changes (tutorial uses this to detect Edit button tap).
    var onEditingChanged: ((Bool) -> Void)?

    override func setEditing(_ editing: Bool, animated: Bool) {
        super.setEditing(editing, animated: animated)
        onEditingChanged?(editing)
        applySnapshot(animated: animated)
        invalidateVisibleCellConfigurations()
    }
    
    // MARK: - State Subscriptions

    private func setupSubscriptions() {
        libraryCancellable = library.changes
            .sink { [weak self] change in
                self?.libraryDidChange(change)
            }

        NotificationCenter.default.addObserver(
            self, selector: #selector(handleDidBecomeActive),
            name: UIScene.didActivateNotification, object: nil
        )
    }

    private func libraryDidChange(_ change: LibrarySidebarChange) {
        if change.contains(.outline) {
            applySubscriptionSnapshot()
        }
        if change.contains(.names) {
            // When only a name changed the outline is identical, so the
            // rows are redrawn explicitly.
            refreshGroupAndDictCells()
        }
        if change.contains(.status) {
            invalidateVisibleCellConfigurations()
        }
    }

    @objc private func handleDidBecomeActive() {
        // Always asked, so that the icons appear when cloud sync is enabled
        // after this view controller was created (setup flow).
        library.refreshAccountStatus()
        // M14 POC: the AI Coach sidebar row is gated by a Settings.bundle
        // toggle the user flips outside the app. When they come back,
        // rebuild the snapshot so the row appears/disappears immediately
        // — `applySubscriptionSnapshot()` is cheap when the outline is
        // unchanged (the last one short-circuits the apply), so this is
        // safe to call unconditionally.
        debugLog("🪄 sidebar didBecomeActive → \(AICoach.diagnosticSummary)")
        applySubscriptionSnapshot()
    }

    // MARK: - Data Source Configuration
    
    func setActiveGroup(_ group: MDicts) {
        activeGroupId = group.id
        activeDict = nil
        
        // Select corresponding cell if collectionView has already been loaded
        if isViewLoaded,
           let indexPath = dataSource.indexPath(for: .collection(group.id, in: group.isDefault ? .sources : .collections)) {
            collectionView.selectItem(at: indexPath, animated: false, scrollPosition: [])
            invalidateVisibleCellConfigurations()
        }
    }
    
    func setActiveDictionary(_ dict: MDict) {
        activeGroupId = nil
        activeDict = (dict.id, false)

        guard isViewLoaded else { return }

        // Find the group containing this dictionary and select the cell
        for group in groups {
            if group.sourceIDs.contains(dict.id) {
                let section: Section = group.isDefault ? .sources : .collections
                if let indexPath = dataSource.indexPath(for: .source(dict.id, of: group.id, in: section)) {
                    collectionView.selectItem(at: indexPath, animated: false, scrollPosition: [])
                    invalidateVisibleCellConfigurations()
                    return
                }
            }
        }
    }
    
    private func configureDataSource() {
        
        // Default Group Cell (All Dictionaries)
        let defaultGroupReg = UICollectionView.CellRegistration<DefaultGroupCell, String> {
            [weak self] cell, indexPath, groupId in
            guard let group = self?.collection(groupId) else { return }
            cell.group = group
            cell.stateProvider = self
        }
        
        // User Group Cell
        let userGroupReg = UICollectionView.CellRegistration<UserGroupCell, String> {
            [weak self] cell, indexPath, groupId in
            guard let group = self?.collection(groupId) else { return }
            cell.group = group
            cell.stateProvider = self
        }
        
        // Default Group Dictionary Cell
        let defaultDictReg = UICollectionView.CellRegistration<DefaultGroupDictCell, (String, String)> {
            [weak self] cell, indexPath, tuple in
            let (dictId, groupId) = tuple
            guard let source = self?.source(dictId) else { return }
            cell.dictId = dictId
            cell.source = source
            cell.groupId = groupId
            cell.stateProvider = self
        }

        // User Group Dictionary Cell (Mirror)
        let userDictReg = UICollectionView.CellRegistration<UserGroupDictCell, (String, String)> {
            [weak self] cell, indexPath, tuple in
            let (dictId, groupId) = tuple
            guard let source = self?.source(dictId) else { return }
            cell.dictId = dictId
            cell.source = source
            cell.groupId = groupId
            cell.stateProvider = self
        }
        
        // Section Header Cell
        let headerReg = UICollectionView.CellRegistration<SidebarHeaderCell, (String, Bool, Bool)> {
            [weak self] cell, indexPath, tuple in
            let (title, isBold, showsSyncStatus) = tuple
            cell.title = title
            cell.isBold = isBold
            cell.showsSyncStatus = showsSyncStatus
            cell.stateProvider = self
        }
        
        // Destination Cell
        let destinationReg = UICollectionView.CellRegistration<SidebarDestinationCell, LibrarySidebarItem> {
            [weak self] cell, indexPath, item in
            guard let destination = self?.shownDestinations[item.id] else { return }
            cell.destination = destination
            cell.isInline = item.isInlineDestination
            cell.stateProvider = self
        }
        
        // Create data source with cell provider
        dataSource = UICollectionViewDiffableDataSource<Section, LibrarySidebarItem>(collectionView: collectionView) {
            collectionView, indexPath, item in
            
            switch item.kind {
            case .header:
                // "My Groups" header shows iCloud sync status; "Management" does not.
                let isGroups = item.section == .collections
                let title = isGroups ? L10n.Sidebar.myGroups : L10n.Sidebar.management
                return collectionView.dequeueConfiguredReusableCell(
                    using: headerReg, for: indexPath, item: (title, false, isGroups)
                )
                
            case .collection:
                return item.section == .sources
                    ? collectionView.dequeueConfiguredReusableCell(
                        using: defaultGroupReg, for: indexPath, item: item.id
                    )
                    : collectionView.dequeueConfiguredReusableCell(
                        using: userGroupReg, for: indexPath, item: item.id
                    )
                
            case .source:
                // The rows of the default group are in the first section.
                let groupId = item.collectionID ?? ""
                return item.section == .sources
                    ? collectionView.dequeueConfiguredReusableCell(
                        using: defaultDictReg, for: indexPath, item: (item.id, groupId)
                    )
                    : collectionView.dequeueConfiguredReusableCell(
                        using: userDictReg, for: indexPath, item: (item.id, groupId)
                    )
                
            case .destination:
                return collectionView.dequeueConfiguredReusableCell(
                    using: destinationReg, for: indexPath, item: item
                )
            }
        }
    }
    
    // MARK: - Snapshot

    /// The outline the rows were last listed from. Applying an identical
    /// section snapshot to an outline parent (DefaultGroupCell) causes
    /// UIKit to reset its accessories, which makes the iCloud button
    /// disappear, so equal rows are not applied again.
    private var outline: LibrarySidebarOutline?

    /// Handle subscription-driven updates.
    /// If the rows haven't changed, just invalidate visible cell
    /// configurations (cheap, preserves accessories). Only list them again
    /// when they differ (import/delete/reorder).
    private func applySubscriptionSnapshot() {
        if makeOutline() == outline {
            // Rows unchanged — only cell content (sync status, display name) changed.
            invalidateVisibleCellConfigurations()
            return
        }
        applySnapshot(animated: false)
    }

    /// The rows for the groups and destinations now; nil without a default
    /// group.
    private func makeOutline() -> LibrarySidebarOutline? {
        LibrarySidebarOutline(
            collections: groups,
            destinations: OpenMDictDestination.forSidebar,
            isEditing: isEditing,
            // The management section is hidden in compact sidebar mode,
            // because all management actions live in the Management tab.
            showsDestinations: !isCompactSidebarMode
        )
    }

    /// Without a default group the rows stay as they are.
    func applySnapshot(animated: Bool) {
        guard let outline = makeOutline() else { return }
        self.outline = outline
        shownDestinations = Dictionary(uniqueKeysWithValues: OpenMDictDestination.forSidebar.map { ($0.id, $0) })

        for section in Section.allCases {
            // A section without rows, such as the management section in
            // compact sidebar mode, is applied empty.
            var snapshot = NSDiffableDataSourceSectionSnapshot<LibrarySidebarItem>()
            if let root = outline.root(of: section) {
                append(root, to: nil, in: &snapshot)
                if !isTutorialCollapsed(section) {
                    snapshot.expand([root.item])
                }
            }
            dataSource.apply(snapshot, to: section, animatingDifferences: animated)
        }
    }

    /// Adds `row` and the rows below it; a group is unfolded.
    private func append(_ row: LibrarySidebarOutline.Row, to parent: LibrarySidebarItem?,
                        in snapshot: inout NSDiffableDataSourceSectionSnapshot<LibrarySidebarItem>) {
        snapshot.append([row.item], to: parent)
        for child in row.children {
            append(child, to: row.item, in: &snapshot)
        }
        if parent != nil, row.item.kind == .collection {
            snapshot.expand([row.item])
        }
    }

    private func isTutorialCollapsed(_ section: Section) -> Bool {
        switch section {
        case .sources: isTutorialMode && tutorialDefaultGroupCollapsed
        case .collections: isTutorialMode && tutorialMyGroupsCollapsed
        case .destinations: false
        }
    }
    
    // MARK: - State Update
    
    /// Invalidate all visible cells to trigger updateConfiguration(using:).
    /// This is the Apple-recommended approach instead of reloadItems/reconfigureItems.
    /// Each cell will re-query state from the provider and update itself.
    private func invalidateVisibleCellConfigurations() {
        for cell in collectionView.visibleCells {
            cell.setNeedsUpdateConfiguration()
        }
    }

    /// Redraw the group and dictionary cells at once.
    ///
    /// `setNeedsUpdateConfiguration()` alone is not reliable for outline-
    /// disclosure parent cells (UIKit may skip `updateConfiguration` when
    /// the cell configuration state hasn't changed), so this calls
    /// `updateConfiguration(using:)` directly. Cells read their group or
    /// dictionary there.
    private func refreshGroupAndDictCells() {
        for cell in collectionView.visibleCells {
            if let cell = cell as? SidebarLibraryCell, cell.isInLibrary {
                cell.updateConfiguration(using: cell.configurationState)
            } else {
                cell.setNeedsUpdateConfiguration()
            }
        }
    }
    
    /// Programmatically select the Bookmarks sidebar item (called by keyboard shortcut)
    func selectBookmarksItem() { select(.bookmarks) }

    /// Programmatically select the Lookup History sidebar item (called by keyboard shortcut)
    func selectLookupHistoryItem() { select(.lookupHistory) }

    /// Programmatically select the management "Add New Group" sidebar item
    func selectMgmtAddGroupItem() { select(.addGroup) }

    /// Programmatically select the management "Import Dictionary" sidebar item
    func selectMgmtImportItem() { select(.importDictionary) }

    private func select(_ destination: OpenMDictDestination) {
        guard isViewLoaded,
              let indexPath = dataSource.indexPath(for: .destination(destination.rawValue, in: .destinations)) else { return }
        // Deselect all other items
        for selectedIndexPath in collectionView.indexPathsForSelectedItems ?? [] {
            if selectedIndexPath != indexPath {
                collectionView.deselectItem(at: selectedIndexPath, animated: false)
            }
        }
        collectionView.selectItem(at: indexPath, animated: false, scrollPosition: [])
        activeGroupId = nil
        activeDict = nil
        invalidateVisibleCellConfigurations()
    }

    /// Deselect management-related items (called when switching back to lookup mode)
    func deselectManagementItems() {
        let items: [(OpenMDictDestination, Section)] = [
            (.importDictionary, .sources), (.importDictionary, .destinations), (.addGroup, .destinations),
        ]
        for (destination, section) in items {
            let item = LibrarySidebarItem.destination(destination.rawValue, in: section)
            if let indexPath = dataSource.indexPath(for: item) {
                collectionView.deselectItem(at: indexPath, animated: true)
            }
        }
    }
    
    /// Reload sidebar data (called after import/delete)
    func reloadData() {
        // Not loaded in the compact layout (iPhone): nothing to refresh.
        guard isViewLoaded, dataSource != nil else { return }
        applySnapshot(animated: true)
    }
    
    /// Trigger all visible cells to update their configuration (e.g., when app mode changes)
    func setNeedsUpdateAllCells() {
        for cell in collectionView.visibleCells {
            cell.setNeedsUpdateConfiguration()
        }
    }
}

// MARK: - UICollectionViewDelegate

extension DictionaryListViewController: UICollectionViewDelegate {

    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        // Ensure cells pick up current state (editing, selection, sync status)
        // when scrolling into view — invalidateVisibleCellConfigurations()
        // only updates cells already on screen.
        cell.setNeedsUpdateConfiguration()
    }

    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return false }
        
        switch item.kind {
        case .header:
            // Headers should not be selectable
            return false
            
        case .collection:
            // In edit mode, groups are not selectable (only drag reorder allowed)
            // Exit edit mode is only via Done button or navigating to a management action
            if isEditing {
                return false
            }
            return true
            
        case .source:
            // In edit mode, dictionaries are not selectable
            // (info button tap is handled separately, not via selection)
            if isEditing {
                return false
            }
            
            // Only allow selecting loaded dictionaries
            guard let dict = dictionaryProvider.dict(id: item.id) else { return false }
            if dict.state != .loaded {
                let message = dict.state == .loading ? L10n.loading : L10n.Sidebar.dictionaryNotLoaded
                print("⚠️ \(message): \(dict.metadata?.title ?? dict.id)")
                return false
            }
            return true
            
        case .destination:
            // The management section is disabled in edit mode; the actions
            // inside the other sections are there for it.
            return item.isInlineDestination || !isEditing
        }
    }
    
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return }
        
        switch item.kind {
        case .header:
            // Should not reach here due to shouldSelectItemAt
            break
            
        case .collection:
            guard let group = dictionaryProvider.group(id: item.id) else { return }
            // Update state
            activeGroupId = group.id
            activeDict = nil
            // Trigger cell updates
            invalidateVisibleCellConfigurations()
            // Notify delegate
            onGroupSelected?(group)
            
        case .source:
            guard let dict = dictionaryProvider.dict(id: item.id) else { return }
            // Note: unloaded dicts are already blocked by shouldSelectItemAt
            
            // Update state - track if selection was via mirror
            let group = item.collectionID.flatMap(collection)
            let isMirror = !(group?.isDefault ?? true)
            activeGroupId = nil
            activeDict = (dict.id, isMirror)
            // Trigger cell updates
            invalidateVisibleCellConfigurations()
            // Notify delegate
            onDictionarySelected?(dict)
            
        case .destination:
            guard let destination = shownDestinations[item.id] else { return }
            if item.isInlineDestination {
                // An action inside another section: exit edit mode first
                setEditing(false, animated: true)
            }
            if destination.staysSelected {
                // Clear active state so other cells don't show as active
                activeGroupId = nil
                activeDict = nil

                // Deselect all other items except this one
                for selectedIndexPath in collectionView.indexPathsForSelectedItems ?? [] {
                    if selectedIndexPath != indexPath {
                        collectionView.deselectItem(at: selectedIndexPath, animated: true)
                    }
                }

                // Trigger cell updates to remove active styling from other cells
                invalidateVisibleCellConfigurations()
            }
            if item.isInlineDestination || !destination.staysSelected {
                // An action, not a place the sidebar stays on
                collectionView.deselectItem(at: indexPath, animated: true)
            }
            open(destination)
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
    
    // MARK: - Context Menu
    
    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemAt indexPath: IndexPath, point: CGPoint) -> UIContextMenuConfiguration? {
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return nil }
        let id = item.id
        
        switch item.kind {
        case .collection where item.section == .collections:
            return UIContextMenuConfiguration(actionProvider: { [weak self] _ in
                guard let self else { return UIMenu(children: []) }
                
                let editAction = UIAction(
                    title: L10n.Sidebar.editInfo,
                    image: UIImage(systemName: "info.circle")
                ) { _ in
                    self.onGroupInfoSelected?(id)
                }
                
                // Move Up / Move Down
                let userGroups = self.groups.filter { !$0.isDefault }
                let currentIndex = userGroups.firstIndex(where: { $0.id == id })
                
                let moveUpAction = UIAction(
                    title: L10n.Sidebar.moveUp,
                    image: UIImage(systemName: "arrow.up"),
                    attributes: currentIndex == 0 || currentIndex == nil ? .disabled : []
                ) { _ in
                    self.moveGroup(id: id, direction: .up)
                }
                
                let moveDownAction = UIAction(
                    title: L10n.Sidebar.moveDown,
                    image: UIImage(systemName: "arrow.down"),
                    attributes: currentIndex == (userGroups.count - 1) || currentIndex == nil ? .disabled : []
                ) { _ in
                    self.moveGroup(id: id, direction: .down)
                }
                
                let deleteAction = UIAction(
                    title: L10n.Sidebar.deleteGroup,
                    image: UIImage(systemName: "trash"),
                    attributes: .destructive
                ) { _ in
                    self.confirmDeleteGroup(id: id)
                }
                
                let moveMenu = UIMenu(title: "", options: .displayInline, children: [moveUpAction, moveDownAction])
                return UIMenu(children: [editAction, moveMenu, deleteAction])
            })
            
        case .collection:
            return UIContextMenuConfiguration(actionProvider: { [weak self] _ in
                let viewAction = UIAction(
                    title: L10n.Sidebar.viewInfo,
                    image: UIImage(systemName: "info.circle")
                ) { _ in
                    self?.onGroupInfoSelected?(id)
                }
                return UIMenu(children: [viewAction])
            })
            
        case .source:
            // Context menu on dictionaries in default group: Edit Info
            guard let groupId = item.collectionID, collection(groupId)?.isDefault == true else { return nil }
            
            return UIContextMenuConfiguration(actionProvider: { [weak self] _ in
                let editAction = UIAction(
                    title: L10n.Sidebar.editInfo,
                    image: UIImage(systemName: "info.circle")
                ) { _ in
                    self?.onDictionaryInfoSelected?(id)
                }
                return UIMenu(children: [editAction])
            })
            
        case .header, .destination:
            return nil
        }
    }
    
    // MARK: - Group Reorder
    
    private enum MoveDirection { case up, down }
    
    private func moveGroup(id: String, direction: MoveDirection) {
        var userGroupIds = groups.filter { !$0.isDefault }.map { $0.id }
        guard let index = userGroupIds.firstIndex(of: id) else { return }
        
        let targetIndex: Int
        switch direction {
        case .up:   targetIndex = index - 1
        case .down: targetIndex = index + 1
        }
        guard userGroupIds.indices.contains(targetIndex) else { return }
        
        userGroupIds.swapAt(index, targetIndex)
        
        library.reorderCollections(userGroupIds)
        applySnapshot(animated: true)
    }
    
    // MARK: - Group Deletion
    
    private func confirmDeleteGroup(id: String) {
        let groupName = collection(id)?.name ?? "this group"
        
        let alert = UIAlertController(
            title: L10n.Sidebar.deleteGroup,
            message: L10n.GroupInfo.deleteGroupMessage(name: groupName),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: L10n.cancel, style: .cancel))
        alert.addAction(UIAlertAction(title: L10n.delete, style: .destructive) { [weak self] _ in
            self?.performDeleteGroup(id: id)
        })
        present(alert, animated: true)
    }
    
    private func performDeleteGroup(id: String) {
        library.deleteCollection(id)
        applySnapshot(animated: true)
    }
}
