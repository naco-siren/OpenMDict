//
//  LibrarySidebarViewController.swift
//  PadReaderUI
//
//  The library as an outline: the default collection with every source, the
//  collections the user made with their sources, and the app's other
//  destinations. One row is selected, which says what the columns beside
//  the sidebar show.
//
//  While it is edited, rows offer their details and the state of their
//  sync, and the destinations that add to the library show next to what
//  they add to.
//
//  Why: what is in the library, how far each source has come and what a
//  destination opens is the app's. It supplies a LibrarySidebarDataSource,
//  the wording and the symbols, subclasses the sidebar to say which
//  destinations there are, and is told by callbacks what the user picked.
//

#if os(iOS)
import Combine
import PadReaderCore
import UIKit

/// The library sidebar. An app passes its library, wording and symbols to
/// the initializer and subclasses it for its destinations, folding and hooks.
@MainActor
open class LibrarySidebarViewController: UIViewController {

    // MARK: - Callbacks

    /// The user selected the collection with this id.
    public var onCollectionSelected: ((String) -> Void)?
    /// The user selected the source with this id, which is ready.
    public var onSourceSelected: ((String) -> Void)?
    /// The user tapped a destination. The sidebar opens nothing itself.
    public var onDestinationSelected: ((SidebarDestination) -> Void)?
    /// The user asked for the details of the collection with this id.
    public var onCollectionInfoSelected: ((String) -> Void)?
    /// The user asked for the details of the source with this id.
    public var onSourceInfoSelected: ((String) -> Void)?
    /// Editing began or ended. Called before the rows change.
    public var onEditingChanged: ((Bool) -> Void)?

    // MARK: - What an app decides

    /// The app's destinations, in order, each id once. Read each time the
    /// rows are listed or a scene becomes active, so which ones there are
    /// and what they say can depend on a setting.
    open var destinations: [SidebarDestination] { [] }

    /// The sections that are folded up each time the rows are listed. The
    /// others are unfolded then, also where the user folded them.
    open var collapsedSections: Set<LibrarySidebarSection> { [] }

    /// Called when the user taps the sign of the sync on a row: a source, a
    /// collection, or the heading of the collections. The sign of the
    /// default collection stands for every source.
    open func syncStatusTapped(on item: LibrarySidebarItem) {}

    /// Called when a scene becomes active, before the rows are listed
    /// again if they differ.
    open func sceneDidActivate() {}

    /// Called when the user taps, outside editing, the row of a source that
    /// is not ready, or the details button of a source that is not ready or
    /// not in the library. Nothing else happens then.
    ///
    /// - Parameter details: Whether it was the details button.
    open func unavailableSourceTapped(_ id: String, details: Bool) {}

    // MARK: - State

    let dataSource: any LibrarySidebarDataSource
    let strings: LibrarySidebarStrings
    let symbols: LibrarySidebarSymbols

    /// Whether the sidebar belongs to a compact layout that slides it over
    /// its tabs and lists the destinations in one of them: the section of
    /// destinations is left out, and the list starts below the navigation
    /// bar. Set before the view loads.
    public var isCompactSidebarMode = false

    /// Whether the columns beside the sidebar show what is selected in it,
    /// so that the selected collection or source is highlighted. After a
    /// change call `setNeedsUpdateAllCells()`.
    public var isBrowsing = true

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
    private let events = LibrarySidebarEvents()
    private(set) var rows: UICollectionViewDiffableDataSource<LibrarySidebarSection, LibrarySidebarItem>!

    // MARK: - Init

    /// - Parameters:
    ///   - dataSource: The library. The sidebar holds it strongly.
    ///   - strings: The sidebar's wording.
    ///   - symbols: The symbols of sources and collections.
    public init(
        dataSource: any LibrarySidebarDataSource,
        strings: LibrarySidebarStrings = .english,
        symbols: LibrarySidebarSymbols
    ) {
        self.dataSource = dataSource
        self.strings = strings
        self.symbols = symbols
        super.init(nibName: nil, bundle: nil)
        events.sidebar = self
    }

    /// Not supported: a sidebar is created in code.
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    // MARK: - Lifecycle

    /// Lists the library, follows its changes, and selects the collection
    /// set before the view was loaded.
    open override func viewDidLoad() {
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

    open override func setEditing(_ editing: Bool, animated: Bool) {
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

    func source(_ id: String) -> SourceSummary? {
        dataSource.source(id)
    }

    // MARK: - Views

    private(set) lazy var collectionView: UICollectionView = {
        var configuration = UICollectionLayoutListConfiguration(appearance: .sidebar)
        configuration.headerMode = .none
        configuration.trailingSwipeActionsConfigurationProvider = { [weak self] indexPath in
            self?.swipeActions(at: indexPath)
        }
        let layout = UICollectionViewCompositionalLayout.list(using: configuration)

        let collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.delegate = events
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
    public func reloadData() {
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
    public func expand(_ section: LibrarySidebarSection, animated: Bool) {
        guard isViewLoaded else { return }
        var snapshot = rows.snapshot(for: section)
        guard let root = snapshot.rootItems.first else { return }
        snapshot.expand([root])
        rows.apply(snapshot, to: section, animatingDifferences: animated)
    }

    // MARK: - Redrawing

    /// Tells every row on screen that what it shows may have changed. Each
    /// reads it again when it updates.
    public func setNeedsUpdateAllCells() {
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
    public func frames(in view: UIView, where matches: (LibrarySidebarItem) -> Bool) -> [CGRect] {
        collectionView.visibleCells.compactMap { cell in
            guard let item = (cell as? LibrarySidebarCell)?.item, matches(item) else { return nil }
            return cell.convert(cell.bounds, to: view)
        }
    }

    // MARK: - Selecting from outside

    /// Selects the collection or source of `scope` without calling back,
    /// also before the view loads.
    public func setActive(_ scope: LookupScope) {
        if let id = scope.collectionID {
            setActiveCollection(id)
        } else if let id = scope.sourceID {
            setActiveSource(id)
        }
    }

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
    public func selectDestination(_ id: String) {
        guard isViewLoaded, let indexPath = rows.indexPath(for: .destination(id, in: .destinations)) else { return }
        deselectRows(except: indexPath, animated: false)
        collectionView.selectItem(at: indexPath, animated: false, scrollPosition: [])
        clearActive()
        setNeedsUpdateAllCells()
    }

    /// Takes the selection off `items`, where they show.
    public func deselect(_ items: [LibrarySidebarItem]) {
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
            guard collection(item.id) != nil else { return }
            activeCollectionID = item.id
            activeSourceID = nil
            setNeedsUpdateAllCells()
            onCollectionSelected?(item.id)

        case .source:
            guard source(item.id) != nil else { return }
            activeCollectionID = nil
            activeSourceID = item.id
            setNeedsUpdateAllCells()
            onSourceSelected?(item.id)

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
            onDestinationSelected?(destination)
        }
    }

    /// The details of a source need its content, so nothing happens before
    /// it is ready, although the button shows as soon as its description is
    /// known. Editing ends before the app is told.
    func infoButtonTapped(on item: LibrarySidebarItem) {
        switch item.kind {
        case .collection:
            setEditing(false, animated: true)
            onCollectionInfoSelected?(item.id)
        case .source:
            guard source(item.id)?.phase == .ready else {
                unavailableSourceTapped(item.id, details: true)
                return
            }
            setEditing(false, animated: true)
            onSourceInfoSelected?(item.id)
        case .header, .destination:
            break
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
                self?.onCollectionInfoSelected?(item.id)
            } else {
                self?.onSourceInfoSelected?(item.id)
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
}
#endif
