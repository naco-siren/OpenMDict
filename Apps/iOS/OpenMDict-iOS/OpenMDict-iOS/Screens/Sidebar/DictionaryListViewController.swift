//
//  DictionaryListViewController.swift
//  OpenMDict-iOS
//
//  The library as an outline: All Dictionaries, the groups the user made
//  with their dictionaries, and the management actions. One row is selected,
//  which says what the columns beside the sidebar show.
//
//  While it is edited, rows offer their details and the state of their
//  iCloud sync, and the actions that add to the library show next to what
//  they add to.
//

import Combine
import OpenMDictKit
import PadReaderCore
import PadReaderUI
import UIKit

class DictionaryListViewController: UIViewController {

    // MARK: - Callbacks

    var onGroupSelected: ((MDicts) -> Void)?
    var onDictionarySelected: ((MDict) -> Void)?
    var onImportDictionarySelected: (() -> Void)?
    /// Receives the dictionary's id.
    var onDictionaryInfoSelected: ((String) -> Void)?
    /// Receives the group's id.
    var onGroupInfoSelected: ((String) -> Void)?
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
    /// Called when editing begins or ends, before the rows change.
    var onEditingChanged: ((Bool) -> Void)?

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

    // MARK: - State

    /// Current app mode (updated by MainSplitViewController). What is
    /// selected here shows in the other columns in lookup mode only.
    var appMode: AppMode = .lookup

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

    // MARK: - What the sidebar lists

    /// Each id once.
    var destinations: [SidebarDestination] { OpenMDictDestination.forSidebar }

    var collapsedSections: Set<LibrarySidebarSection> {
        guard isTutorialMode else { return [] }
        var collapsed: Set<LibrarySidebarSection> = []
        if tutorialDefaultGroupCollapsed { collapsed.insert(.sources) }
        if tutorialMyGroupsCollapsed { collapsed.insert(.collections) }
        return collapsed
    }

    /// The user can have signed in to or out of iCloud meanwhile, and cloud
    /// sync can have been enabled after this view controller was created
    /// (setup flow).
    func sceneDidActivate() {
        library.refreshAccountStatus()
        debugLog("🪄 sidebar didBecomeActive → \(AICoach.diagnosticSummary)")
    }

    /// Says on the console why a tap on a dictionary does nothing.
    func unavailableSourceTapped(_ id: String, details: Bool) {
        if details {
            print("⚠️ Info action ignored: dictionary \(id.prefix(8))... not fully loaded")
        } else if let dict = dictionaryProvider.dict(id: id) {
            let message = dict.state == .loading ? L10n.loading : L10n.Sidebar.dictionaryNotLoaded
            print("⚠️ \(message): \(dict.metadata?.title ?? dict.id)")
        }
    }

    // MARK: - Contents

    var dataSource: any LibrarySidebarDataSource { library }
    let strings = LibrarySidebarStrings.openMDict
    let symbols = LibrarySidebarSymbols.openMDict

    /// Whether the sidebar belongs to a compact layout that slides it over
    /// its tabs and lists the destinations in one of them: the section of
    /// destinations is left out, and the list starts below the navigation
    /// bar. Set before the view loads.
    var isCompactSidebarMode = false

    /// Whether the columns beside the sidebar show what is selected in it,
    /// so that the selected collection or source is highlighted. After a
    /// change call `setNeedsUpdateAllCells()`.
    var isBrowsing: Bool { appMode == .lookup }

    /// The selected collection.
    private(set) var activeCollectionID: String?
    /// The selected source. Its rows in other collections are highlighted,
    /// too.
    private(set) var activeSourceID: String?

    /// The outline the rows were last listed from.
    private var outline: LibrarySidebarOutline?
    /// The destinations as last read, by id.
    private(set) var shownDestinations: [String: SidebarDestination] = [:]

    private var changesSubscription: AnyCancellable?
    private(set) var rows: UICollectionViewDiffableDataSource<LibrarySidebarSection, LibrarySidebarItem>!

    // MARK: - Lifecycle

    /// Lists the library, follows its changes, and selects the collection
    /// set before the view was loaded.
    override func viewDidLoad() {
        super.viewDidLoad()

        navigationItem.backButtonDisplayMode = .minimal
        navigationItem.backButtonTitle = strings.backButton

        title = strings.title
        navigationController?.navigationBar.prefersLargeTitles = true
        navigationItem.largeTitleDisplayMode = .always

        navigationItem.rightBarButtonItem = editButtonItem

        // A tab bar controller gives its safe area to its own tabs only. A
        // sidebar whose navigation controller it merely shows therefore
        // never learns the height of the navigation bar. Without extended
        // edges the navigation controller places the view below the bar.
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

        configureRows()
        listRows(animated: false)

        changesSubscription = dataSource.changes.sink { [weak self] change in
            self?.libraryDidChange(change)
        }
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleSceneActivation),
            name: UIScene.didActivateNotification,
            object: nil
        )

        if let activeCollectionID {
            showSelection(ofCollection: activeCollectionID)
        }
    }

    override func setEditing(_ editing: Bool, animated: Bool) {
        super.setEditing(editing, animated: animated)
        onEditingChanged?(editing)
        listRows(animated: animated)
        setNeedsUpdateAllCells()
    }

    // MARK: - Changes

    private func libraryDidChange(_ change: LibrarySidebarChange) {
        if change.contains(.outline) {
            refreshOutline()
        }
        if change.contains(.names) {
            updateLibraryCells()
        }
        if change.contains(.status) {
            setNeedsUpdateAllCells()
        }
    }

    /// Whether a destination is offered can depend on something the user
    /// changed outside the app, such as a switch in Settings, so the rows
    /// are listed again if they differ.
    @objc private func handleSceneActivation() {
        sceneDidActivate()
        refreshOutline()
    }

    // MARK: - Library

    func collection(_ id: String) -> SourceCollection? {
        dataSource.collections.first { $0.id == id }
    }

    func source(_ id: String) -> SidebarSource? {
        dataSource.source(id)
    }

    // MARK: - Views

    private lazy var collectionView: UICollectionView = {
        var configuration = UICollectionLayoutListConfiguration(appearance: .sidebar)
        configuration.headerMode = .none
        configuration.trailingSwipeActionsConfigurationProvider = { [weak self] indexPath in
            self?.swipeActions(at: indexPath)
        }
        let layout = UICollectionViewCompositionalLayout.list(using: configuration)

        let collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.delegate = self
        return collectionView
    }()

    private func configureRows() {
        let defaultCollectionCell = UICollectionView.CellRegistration<DefaultCollectionCell, LibrarySidebarItem> {
            [weak self] cell, _, item in
            guard let self, let collection = collection(item.id) else { return }
            cell.collection = collection
            cell.show(item, in: self)
        }
        let userCollectionCell = UICollectionView.CellRegistration<UserCollectionCell, LibrarySidebarItem> {
            [weak self] cell, _, item in
            guard let self, let collection = collection(item.id) else { return }
            cell.collection = collection
            cell.show(item, in: self)
        }
        let sourceCell = UICollectionView.CellRegistration<SourceCell, LibrarySidebarItem> {
            [weak self] cell, _, item in
            guard let self, let source = source(item.id) else { return }
            cell.source = source
            cell.show(item, in: self)
        }
        let memberCell = UICollectionView.CellRegistration<MemberCell, LibrarySidebarItem> {
            [weak self] cell, _, item in
            guard let self, let source = source(item.id) else { return }
            cell.source = source
            cell.show(item, in: self)
        }
        let headerCell = UICollectionView.CellRegistration<SidebarHeaderCell, LibrarySidebarItem> {
            [weak self] cell, _, item in
            guard let self else { return }
            cell.title = item.section == .collections ? strings.collectionsHeader : strings.destinationsHeader
            cell.show(item, in: self)
        }
        let destinationCell = UICollectionView.CellRegistration<DestinationCell, LibrarySidebarItem> {
            [weak self] cell, _, item in
            guard let self, let destination = shownDestinations[item.id] else { return }
            cell.destination = destination
            cell.show(item, in: self)
        }

        rows = UICollectionViewDiffableDataSource(collectionView: collectionView) {
            collectionView, indexPath, item in
            switch item.kind {
            case .header:
                return collectionView.dequeueConfiguredReusableCell(using: headerCell, for: indexPath, item: item)
            case .collection:
                return item.section == .sources
                    ? collectionView.dequeueConfiguredReusableCell(using: defaultCollectionCell, for: indexPath, item: item)
                    : collectionView.dequeueConfiguredReusableCell(using: userCollectionCell, for: indexPath, item: item)
            case .source:
                return item.section == .sources
                    ? collectionView.dequeueConfiguredReusableCell(using: sourceCell, for: indexPath, item: item)
                    : collectionView.dequeueConfiguredReusableCell(using: memberCell, for: indexPath, item: item)
            case .destination:
                return collectionView.dequeueConfiguredReusableCell(using: destinationCell, for: indexPath, item: item)
            }
        }
    }

    // MARK: - Outline

    /// Lists the rows again, with every section unfolded but those in
    /// `collapsedSections`. Does nothing before the view loads.
    func reloadData() {
        listRows(animated: true)
    }

    /// Lists the rows again when they are not the ones shown, and else only
    /// redraws them: UIKit resets the accessories of a row with a
    /// disclosure control when it is given the same rows again.
    private func refreshOutline() {
        let destinations = destinations
        if makeOutline(destinations) == outline {
            shownDestinations = Dictionary(uniqueKeysWithValues: destinations.map { ($0.id, $0) })
            setNeedsUpdateAllCells()
        } else {
            listRows(animated: false)
        }
    }

    private func makeOutline(_ destinations: [SidebarDestination]) -> LibrarySidebarOutline? {
        LibrarySidebarOutline(
            collections: dataSource.collections,
            destinations: destinations,
            isEditing: isEditing,
            showsDestinations: !isCompactSidebarMode
        )
    }

    /// Without a default collection the rows stay as they are.
    private func listRows(animated: Bool) {
        guard isViewLoaded else { return }
        let destinations = destinations
        guard let outline = makeOutline(destinations) else { return }
        self.outline = outline
        shownDestinations = Dictionary(uniqueKeysWithValues: destinations.map { ($0.id, $0) })

        for section in LibrarySidebarSection.allCases {
            var snapshot = NSDiffableDataSourceSectionSnapshot<LibrarySidebarItem>()
            if let root = outline.root(of: section) {
                append(root, to: nil, in: &snapshot)
                if !collapsedSections.contains(section) {
                    snapshot.expand([root.item])
                }
            }
            rows.apply(snapshot, to: section, animatingDifferences: animated)
        }
    }

    /// Adds `row` and the rows below it, those unfolded.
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

    /// Unfolds `section` without listing its rows again. Does nothing
    /// before the view loads.
    func expand(_ section: LibrarySidebarSection, animated: Bool) {
        guard isViewLoaded else { return }
        var snapshot = rows.snapshot(for: section)
        guard let root = snapshot.rootItems.first else { return }
        snapshot.expand([root])
        rows.apply(snapshot, to: section, animatingDifferences: animated)
    }

    // MARK: - Redrawing

    /// Tells every row on screen that what it shows may have changed. Each
    /// reads it again when it updates.
    func setNeedsUpdateAllCells() {
        for cell in collectionView.visibleCells {
            cell.setNeedsUpdateConfiguration()
        }
    }

    /// Redraws the rows of sources and collections at once. UIKit may leave
    /// out a row with a disclosure control that only needs an update when
    /// its selection and highlight have not changed.
    private func updateLibraryCells() {
        for cell in collectionView.visibleCells {
            if let cell = cell as? LibrarySidebarCell, cell.isInLibrary {
                cell.updateConfiguration(using: cell.configurationState)
            } else {
                cell.setNeedsUpdateConfiguration()
            }
        }
    }

    /// The frames in `view` of the rows on screen that match.
    func frames(in view: UIView, where matches: (LibrarySidebarItem) -> Bool) -> [CGRect] {
        collectionView.visibleCells.compactMap { cell in
            guard let item = (cell as? LibrarySidebarCell)?.item, matches(item) else { return nil }
            return cell.convert(cell.bounds, to: view)
        }
    }

    // MARK: - Selecting from outside

    /// Selects the collection `id` without calling back. Before the view
    /// loads the selection is kept until then.
    func setActiveCollection(_ id: String) {
        activeCollectionID = id
        activeSourceID = nil
        if isViewLoaded {
            showSelection(ofCollection: id)
        }
    }

    private func showSelection(ofCollection id: String) {
        // The default collection is in the first section, the others in the
        // second; an id is in one of them.
        guard let indexPath = rows.indexPath(for: .collection(id, in: .sources))
                ?? rows.indexPath(for: .collection(id, in: .collections)) else { return }
        collectionView.selectItem(at: indexPath, animated: false, scrollPosition: [])
        setNeedsUpdateAllCells()
    }

    /// Selects the source `id` without calling back, in the first
    /// collection that is unfolded and has it. Before the view loads, or
    /// when no such row shows, its rows are highlighted only.
    func setActiveSource(_ id: String) {
        activeCollectionID = nil
        activeSourceID = id
        guard isViewLoaded else { return }

        for collection in dataSource.collections where collection.sourceIDs.contains(id) {
            let section: LibrarySidebarSection = collection.isDefault ? .sources : .collections
            if let indexPath = rows.indexPath(for: .source(id, of: collection.id, in: section)) {
                collectionView.selectItem(at: indexPath, animated: false, scrollPosition: [])
                setNeedsUpdateAllCells()
                return
            }
        }
    }

    /// Selects the destination `id` in the section of destinations, in
    /// place of everything else, without calling back. Does nothing while
    /// its row does not show.
    func selectDestination(_ id: String) {
        guard isViewLoaded, let indexPath = rows.indexPath(for: .destination(id, in: .destinations)) else { return }
        deselectRows(except: indexPath, animated: false)
        collectionView.selectItem(at: indexPath, animated: false, scrollPosition: [])
        clearActive()
        setNeedsUpdateAllCells()
    }

    /// Takes the selection off `items`, where they show.
    func deselect(_ items: [LibrarySidebarItem]) {
        guard isViewLoaded else { return }
        for item in items {
            if let indexPath = rows.indexPath(for: item) {
                collectionView.deselectItem(at: indexPath, animated: true)
            }
        }
    }

    private func deselectRows(except indexPath: IndexPath, animated: Bool) {
        for selected in collectionView.indexPathsForSelectedItems ?? [] where selected != indexPath {
            collectionView.deselectItem(at: selected, animated: animated)
        }
    }

    private func clearActive() {
        activeCollectionID = nil
        activeSourceID = nil
    }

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

    // MARK: - Taps

    /// Headings are never selected. While the sidebar is edited only the
    /// destinations below the rows of other sections are, which are there
    /// for that. A source has to be ready.
    func canSelectRow(at indexPath: IndexPath) -> Bool {
        guard let item = rows.itemIdentifier(for: indexPath) else { return false }
        switch item.kind {
        case .header: return false
        case .collection: return !isEditing
        case .source:
            guard !isEditing, let source = source(item.id) else { return false }
            if source.phase != .ready {
                unavailableSourceTapped(item.id, details: false)
            }
            return source.phase == .ready
        case .destination: return !isEditing || item.isInlineDestination
        }
    }

    func selectRow(at indexPath: IndexPath) {
        guard let item = rows.itemIdentifier(for: indexPath) else { return }
        switch item.kind {
        case .header:
            break

        case .collection:
            guard let group = dictionaryProvider.group(id: item.id) else { return }
            activeCollectionID = item.id
            activeSourceID = nil
            setNeedsUpdateAllCells()
            onGroupSelected?(group)

        case .source:
            guard let dict = dictionaryProvider.dict(id: item.id) else { return }
            activeCollectionID = nil
            activeSourceID = item.id
            setNeedsUpdateAllCells()
            onDictionarySelected?(dict)

        case .destination:
            guard let destination = shownDestinations[item.id] else { return }
            if item.isInlineDestination {
                setEditing(false, animated: true)
            }
            if destination.staysSelected {
                clearActive()
                deselectRows(except: indexPath, animated: true)
                setNeedsUpdateAllCells()
            }
            if item.isInlineDestination || !destination.staysSelected {
                collectionView.deselectItem(at: indexPath, animated: true)
            }
            open(destination)
        }
    }

    /// The details of a source need its content, so nothing happens before
    /// it is ready, although the button shows as soon as its description is
    /// known. Editing ends before the app is told.
    func infoButtonTapped(on item: LibrarySidebarItem) {
        switch item.kind {
        case .collection:
            setEditing(false, animated: true)
            onGroupInfoSelected?(item.id)
        case .source:
            guard source(item.id)?.phase == .ready else {
                unavailableSourceTapped(item.id, details: true)
                return
            }
            setEditing(false, animated: true)
            onDictionaryInfoSelected?(item.id)
        case .header, .destination:
            break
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

    // MARK: - Menus

    /// A collection offers its details and, unless it is the default one,
    /// its place and its removal. A source offers its details in the
    /// default collection only. The actions are made when the menu opens.
    func contextMenu(at indexPath: IndexPath) -> UIContextMenuConfiguration? {
        guard let item = rows.itemIdentifier(for: indexPath) else { return nil }
        switch item.kind {
        case .collection:
            break
        case .source:
            guard let collectionID = item.collectionID, collection(collectionID)?.isDefault == true else { return nil }
        case .header, .destination:
            return nil
        }
        return UIContextMenuConfiguration(actionProvider: { [weak self] _ in
            self?.menu(for: item)
        })
    }

    func menu(for item: LibrarySidebarItem) -> UIMenu {
        let isDefault = item.kind == .collection && item.section == .sources
        let info = UIAction(
            title: isDefault ? strings.viewInfo : strings.editInfo,
            image: UIImage(systemName: "info.circle")
        ) { [weak self] _ in
            if item.kind == .collection {
                self?.onGroupInfoSelected?(item.id)
            } else {
                self?.onDictionaryInfoSelected?(item.id)
            }
        }
        guard item.kind == .collection, !isDefault else { return UIMenu(children: [info]) }

        let ids = userCollectionIDs
        let index = ids.firstIndex(of: item.id)
        let moveUp = UIAction(
            title: strings.moveUp,
            image: UIImage(systemName: "arrow.up"),
            attributes: index == nil || index == 0 ? .disabled : []
        ) { [weak self] _ in
            self?.moveCollection(item.id, by: -1)
        }
        let moveDown = UIAction(
            title: strings.moveDown,
            image: UIImage(systemName: "arrow.down"),
            attributes: index == nil || index == ids.count - 1 ? .disabled : []
        ) { [weak self] _ in
            self?.moveCollection(item.id, by: 1)
        }
        let delete = UIAction(
            title: strings.deleteCollection,
            image: UIImage(systemName: "trash"),
            attributes: .destructive
        ) { [weak self] _ in
            self?.confirmDeletion(of: item.id)
        }
        let move = UIMenu(title: "", options: .displayInline, children: [moveUp, moveDown])
        return UIMenu(children: [info, move, delete])
    }

    /// Deletes a collection the user made.
    func swipeActions(at indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        guard let item = rows?.itemIdentifier(for: indexPath),
              item.kind == .collection, item.section == .collections else { return nil }
        let delete = UIContextualAction(style: .destructive, title: strings.delete) { [weak self] _, _, completion in
            self?.confirmDeletion(of: item.id)
            completion(true)
        }
        delete.image = UIImage(systemName: "trash")
        return UISwipeActionsConfiguration(actions: [delete])
    }

    // MARK: - Editing collections

    private var userCollectionIDs: [String] {
        dataSource.collections.filter { !$0.isDefault }.map(\.id)
    }

    private func moveCollection(_ id: String, by offset: Int) {
        var ids = userCollectionIDs
        guard let index = ids.firstIndex(of: id), ids.indices.contains(index + offset) else { return }
        ids.swapAt(index, index + offset)
        dataSource.reorderCollections(ids)
        listRows(animated: true)
    }

    private func confirmDeletion(of id: String) {
        let alert = UIAlertController(
            title: strings.deleteCollection,
            message: strings.deleteCollectionMessage(collection(id)?.name),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: strings.cancel, style: .cancel))
        alert.addAction(UIAlertAction(title: strings.delete, style: .destructive) { [weak self] _ in
            self?.dataSource.deleteCollection(id)
            self?.listRows(animated: true)
        })
        present(alert, animated: true)
    }

    // MARK: - iCloud Sync Alerts

    func syncStatusTapped(on item: LibrarySidebarItem) {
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

// MARK: - UICollectionViewDelegate

extension DictionaryListViewController: UICollectionViewDelegate {
    /// A row made ahead of time may have missed a change: the sidebar tells
    /// only the rows on screen to update.
    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell,
                        forItemAt indexPath: IndexPath) {
        cell.setNeedsUpdateConfiguration()
    }

    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        canSelectRow(at: indexPath)
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        selectRow(at: indexPath)
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemAt indexPath: IndexPath,
                        point: CGPoint) -> UIContextMenuConfiguration? {
        contextMenu(at: indexPath)
    }
}
