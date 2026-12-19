//
//  CollectionMembersViewController.swift
//  PadReaderUI
//
//  The members of one collection: which sources it holds, in which order.
//  It is the screen beside or after the collection info screen.
//
//  Modes:
//  - Creating: reads and writes the library's draft; nothing is saved
//    until the info screen saves the collection
//  - Managing: adds, removes and reorders through the library at once
//  - ReorderOnly: the default collection, whose members are only reordered
//
//  Layout:
//  - Members: the sources in the collection (tap ⊖ to remove, drag to reorder)
//  - Candidates: the sources not in the collection (tap ⊕ to add)
//  - ReorderOnly: one section with reorder handles, no ⊖/⊕ controls
//
//  The editor saves as it goes and reports no outcome.
//

#if os(iOS)
import UIKit
import PadReaderCore

/// Edits the members of a collection. Shells drive it as the
/// `.collectionMembers` flow.
@MainActor
public final class CollectionMembersViewController: UIViewController {
    
    // MARK: - Types
    
    private nonisolated enum Section: Int, CaseIterable {
        case members     // Sources in the collection
        case candidates  // Sources not in the collection
        
        func title(_ strings: CollectionManagementStrings) -> String {
            switch self {
            case .members: return strings.inCollectionHeader
            case .candidates: return strings.availableHeader
            }
        }
    }
    
    /// Single section used for reorderOnly mode
    private nonisolated enum ReorderSection: Int, CaseIterable {
        case members
        
        func title(_ strings: CollectionManagementStrings) -> String { strings.orderHeader }
    }
    
    /// A row of either data source. The reorder-only list uses `member`
    /// and `noMembers` only.
    private nonisolated struct Item: Hashable {
        enum Kind {
            case member        // A source in the collection
            case candidate     // A source not in the collection
            case noMembers     // Placeholder of an empty collection
            case noCandidates  // Placeholder when every source is a member
        }

        let kind: Kind
        /// The source of `member` and `candidate`.
        var id = ""

        static func source(_ id: String, isMember: Bool) -> Item {
            Item(kind: isMember ? .member : .candidate, id: id)
        }
        static var noMembers: Item { Item(kind: .noMembers) }
        static var noCandidates: Item { Item(kind: .noCandidates) }
    }
    
    /// What the editor shows: the mode and, but for `empty` and `creating`,
    /// the collection it edits.
    private struct Shown: Equatable {
        enum Mode {
            case empty
            case creating     // New collection — reads/writes the draft members
            case managing     // Existing collection — saved at once
            case reorderOnly  // Default collection — reorder only, no add/remove
        }
        let mode: Mode
        var collectionID: String?

        static var empty: Shown { Shown(mode: .empty) }
    }
    
    // MARK: - Library

    /// What the screen shows and edits.
    private let library: any CollectionManagementDataSource

    /// The screen's text.
    private let strings: CollectionManagementStrings

    /// The screen's symbols.
    private let symbols: CollectionManagementSymbols

    // MARK: - Management Flow

    /// Receives outcomes when a shell drives this screen as a
    /// `ManagementFlow`. The editor saves as it goes and reports nothing.
    public var onFinished: ((FlowOutcome) -> Void)?

    /// Where the shell shows this screen.
    public let presentation: ManagementPresentation

    /// Receives the editor's diagnostics.
    private let log: CollectionManagement.Log?

    /// The collection view's delegate, held here because the collection
    /// view holds it weakly.
    private let events = Events()

    /// An editor over `management.dataSource`, shown with `presentation`.
    /// It shows nothing until a slot is presented.
    public init(management: CollectionManagement, presentation: ManagementPresentation) {
        library = management.dataSource
        strings = management.strings
        symbols = management.symbols
        log = management.log
        self.presentation = presentation
        super.init(nibName: nil, bundle: nil)
        events.screen = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - State

    private var mode: Shown = .empty {
        didSet {
            if oldValue != mode && isViewLoaded {
                switchDataSource()
                reloadData()
            }
        }
    }
    
    // MARK: - UI
    
    private var collectionView: UICollectionView!
    
    /// Data source for creating/managing modes (two sections: members + candidates)
    private var fullDataSource: UICollectionViewDiffableDataSource<Section, Item>!
    
    /// Data source for reorderOnly mode (single section: members)
    private var reorderDataSource: UICollectionViewDiffableDataSource<ReorderSection, Item>!
    
    private lazy var emptyStateView: EmptyStateView = {
        let v = EmptyStateView()
        v.translatesAutoresizingMaskIntoConstraints = false
        v.configure(.placeholder(
            icon: symbols.members,
            title: strings.noSelectionTitle,
            message: strings.noSelectionMessage
        ))
        return v
    }()
    
    // MARK: - Lifecycle
    
    override public func viewDidLoad() {
        super.viewDidLoad()
        
        setupUI()
        setupCollectionView()
        setupFullDataSource()
        setupReorderDataSource()
        switchDataSource()
        reloadData()
    }
    
    // MARK: - Setup
    
    private func setupUI() {
        view.backgroundColor = .systemGroupedBackground
        navigationItem.title = strings.membersTitle
        
        view.addSubview(emptyStateView)
        NSLayoutConstraint.activate([
            emptyStateView.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            emptyStateView.centerYAnchor.constraint(equalTo: view.centerYAnchor, constant: -40),
            emptyStateView.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 32),
            emptyStateView.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -32),
        ])
    }
    
    private func setupCollectionView() {
        var config = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
        config.headerMode = .supplementary
        
        let layout = UICollectionViewCompositionalLayout.list(using: config)
        
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = .systemGroupedBackground
        collectionView.delegate = events
        collectionView.dragInteractionEnabled = true
        
        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }
    
    // MARK: - Full Data Source (creating / managing)
    
    private func setupFullDataSource() {
        let strings = strings
        let symbols = symbols

        // MARK: Source Cell
        let sourceReg = UICollectionView.CellRegistration<UICollectionViewListCell, (String, Bool)> {
            [weak self] cell, indexPath, tuple in
            let (sourceID, isMember) = tuple
            let source = self?.library.source(sourceID)
            
            var content = cell.defaultContentConfiguration()
            content.text = source?.title ?? sourceID.prefix(8).description
            
            if isMember {
                content.image = UIImage(systemName: symbols.member)
                content.imageProperties.tintColor = .systemBlue
                
                // ⊖ remove button (red minus circle) + reorder handle
                let minusImage = UIImageView(image: UIImage(systemName: "minus.circle.fill"))
                minusImage.tintColor = .systemRed
                cell.accessories = [
                    .customView(configuration: .init(customView: minusImage, placement: .leading())),
                    .reorder(displayed: .always),
                ]
            } else {
                content.image = UIImage(systemName: symbols.candidate)
                content.imageProperties.tintColor = .secondaryLabel
                
                // ⊕ add button (green plus circle)
                let plusImage = UIImageView(image: UIImage(systemName: "plus.circle.fill"))
                plusImage.tintColor = .systemGreen
                cell.accessories = [
                    .customView(configuration: .init(customView: plusImage, placement: .leading()))
                ]
            }
            
            // Show load state
            let loadState = source?.phase ?? .unloaded
            switch loadState {
            case .unloaded, .loading:
                content.textProperties.color = .secondaryLabel
            case .failed:
                content.textProperties.color = .systemRed
            case .described, .ready:
                content.textProperties.color = .label
            }
            
            cell.contentConfiguration = content
        }
        
        // MARK: Empty Placeholder
        let emptyReg = UICollectionView.CellRegistration<UICollectionViewListCell, String> {
            cell, indexPath, text in
            var content = cell.defaultContentConfiguration()
            content.text = text
            content.textProperties.color = .tertiaryLabel
            content.textProperties.alignment = .center
            cell.contentConfiguration = content
            cell.accessories = []
        }
        
        // MARK: Header
        let headerReg = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(
            elementKind: UICollectionView.elementKindSectionHeader
        ) { [weak self] headerView, _, indexPath in
            guard let section = self?.fullDataSource.sectionIdentifier(for: indexPath.section) else { return }
            var content = headerView.defaultContentConfiguration()
            content.text = section.title(strings)
            headerView.contentConfiguration = content
        }
        
        // MARK: Provider
        fullDataSource = UICollectionViewDiffableDataSource<Section, Item>(collectionView: collectionView) {
            collectionView, indexPath, item in
            
            switch item.kind {
            case .member, .candidate:
                return collectionView.dequeueConfiguredReusableCell(using: sourceReg, for: indexPath, item: (item.id, item.kind == .member))
            case .noMembers:
                return collectionView.dequeueConfiguredReusableCell(using: emptyReg, for: indexPath, item: strings.noMembers)
            case .noCandidates:
                return collectionView.dequeueConfiguredReusableCell(using: emptyReg, for: indexPath, item: strings.allAdded)
            }
        }
        
        fullDataSource.supplementaryViewProvider = { collectionView, kind, indexPath in
            collectionView.dequeueConfiguredReusableSupplementary(using: headerReg, for: indexPath)
        }
        
        // MARK: Reordering (members section only)
        fullDataSource.reorderingHandlers.canReorderItem = { item in
            item.kind == .member
        }
        
        fullDataSource.reorderingHandlers.didReorder = { [weak self] transaction in
            self?.commitFullReorder(transaction)
        }
    }
    
    // MARK: - Reorder Data Source (reorderOnly mode)
    
    private func setupReorderDataSource() {
        let strings = strings
        let symbols = symbols

        // MARK: Source Cell (reorder only — no ⊖/⊕, just symbol + reorder handle)
        let reorderSourceReg = UICollectionView.CellRegistration<UICollectionViewListCell, String> {
            [weak self] cell, indexPath, sourceID in
            let source = self?.library.source(sourceID)
            
            var content = cell.defaultContentConfiguration()
            content.text = source?.title ?? sourceID.prefix(8).description
            content.image = UIImage(systemName: symbols.member)
            content.imageProperties.tintColor = .systemBlue
            
            // Show load state
            let loadState = source?.phase ?? .unloaded
            switch loadState {
            case .unloaded, .loading:
                content.textProperties.color = .secondaryLabel
            case .failed:
                content.textProperties.color = .systemRed
            case .described, .ready:
                content.textProperties.color = .label
            }
            
            cell.contentConfiguration = content
            cell.accessories = [.reorder(displayed: .always)]
        }
        
        // MARK: Empty Placeholder
        let emptyReg = UICollectionView.CellRegistration<UICollectionViewListCell, String> {
            cell, indexPath, text in
            var content = cell.defaultContentConfiguration()
            content.text = text
            content.textProperties.color = .tertiaryLabel
            content.textProperties.alignment = .center
            cell.contentConfiguration = content
            cell.accessories = []
        }
        
        // MARK: Header
        let headerReg = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(
            elementKind: UICollectionView.elementKindSectionHeader
        ) { [weak self] headerView, _, indexPath in
            guard let section = self?.reorderDataSource.sectionIdentifier(for: indexPath.section) else { return }
            var content = headerView.defaultContentConfiguration()
            content.text = section.title(strings)
            headerView.contentConfiguration = content
        }
        
        // MARK: Provider
        reorderDataSource = UICollectionViewDiffableDataSource<ReorderSection, Item>(collectionView: collectionView) {
            collectionView, indexPath, item in
            
            switch item.kind {
            case .member, .candidate:
                return collectionView.dequeueConfiguredReusableCell(using: reorderSourceReg, for: indexPath, item: item.id)
            case .noMembers, .noCandidates:
                return collectionView.dequeueConfiguredReusableCell(using: emptyReg, for: indexPath, item: strings.noSources)
            }
        }
        
        reorderDataSource.supplementaryViewProvider = { collectionView, kind, indexPath in
            collectionView.dequeueConfiguredReusableSupplementary(using: headerReg, for: indexPath)
        }
        
        // MARK: Reordering
        reorderDataSource.reorderingHandlers.canReorderItem = { item in
            item.kind == .member
        }
        
        reorderDataSource.reorderingHandlers.didReorder = { [weak self] transaction in
            self?.commitReorderOnly(transaction)
        }
    }
    
    // MARK: - Data Source Switching
    
    /// Assign the correct data source to the collection view based on current mode.
    private func switchDataSource() {
        guard isViewLoaded else { return }
        
        switch mode.mode {
        case .reorderOnly:
            collectionView.dataSource = reorderDataSource
        default:
            collectionView.dataSource = fullDataSource
        }
    }
    
    // MARK: - Data
    
    private func reloadData() {
        switch mode.mode {
        case .empty:
            emptyStateView.isHidden = false
            collectionView.isHidden = true
            
        case .creating, .managing:
            emptyStateView.isHidden = true
            collectionView.isHidden = false
            applyFullSnapshot()
            
        case .reorderOnly:
            emptyStateView.isHidden = true
            collectionView.isHidden = false
            applyReorderSnapshot()
        }
    }
    
    private func applyFullSnapshot(animated: Bool = true) {
        let memberIDs: [String]
        
        switch mode.mode {
        case .empty, .reorderOnly:
            return
        case .creating:
            memberIDs = library.draftMemberIDs
        case .managing:
            guard let collectionID = mode.collectionID,
                  let collection = library.collection(collectionID) else { return }
            memberIDs = collection.sourceIDs
        }
        
        let memberSet = Set(memberIDs)
        let allSourceIDs = library.sourceIDs
        
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        snapshot.appendSections(Section.allCases)
        
        // Members section (ordered)
        let memberItems = memberIDs.map { Item.source($0, isMember: true) }
        if memberItems.isEmpty {
            snapshot.appendItems([.noMembers], toSection: .members)
        } else {
            snapshot.appendItems(memberItems, toSection: .members)
        }
        
        // Candidates section - all sources NOT in this collection
        let candidateItems = allSourceIDs
            .filter { !memberSet.contains($0) }
            .map { Item.source($0, isMember: false) }
        if candidateItems.isEmpty {
            snapshot.appendItems([.noCandidates], toSection: .candidates)
        } else {
            snapshot.appendItems(candidateItems, toSection: .candidates)
        }
        
        fullDataSource.apply(snapshot, animatingDifferences: animated)
    }
    
    private func applyReorderSnapshot(animated: Bool = true) {
        guard mode.mode == .reorderOnly, let collectionID = mode.collectionID,
              let collection = library.collection(collectionID) else { return }
        
        var snapshot = NSDiffableDataSourceSnapshot<ReorderSection, Item>()
        snapshot.appendSections(ReorderSection.allCases)
        
        let items = collection.sourceIDs.map { Item.source($0, isMember: true) }
        if items.isEmpty {
            snapshot.appendItems([.noMembers], toSection: .members)
        } else {
            snapshot.appendItems(items, toSection: .members)
        }
        
        reorderDataSource.apply(snapshot, animatingDifferences: animated)
    }
    
    // MARK: - Actions
    
    /// Persist the new order after a drag-and-drop reorder in the full data source (members section).
    private func commitFullReorder(_ transaction: NSDiffableDataSourceTransaction<Section, Item>) {
        let newOrder = transaction.finalSnapshot.itemIdentifiers(inSection: .members).compactMap { item -> String? in
            item.kind == .member ? item.id : nil
        }
        
        guard !newOrder.isEmpty else { return }
        
        switch mode.mode {
        case .creating:
            library.draftMemberIDs = newOrder
        case .managing:
            guard let collectionID = mode.collectionID else { return }
            library.setMembers(newOrder, ofCollection: collectionID)
        default:
            break
        }
    }
    
    /// Persist the new order after a drag-and-drop reorder in the reorder-only data source.
    private func commitReorderOnly(_ transaction: NSDiffableDataSourceTransaction<ReorderSection, Item>) {
        let newOrder = transaction.finalSnapshot.itemIdentifiers(inSection: .members).compactMap { item -> String? in
            item.kind == .member ? item.id : nil
        }
        
        guard !newOrder.isEmpty, mode.mode == .reorderOnly, let collectionID = mode.collectionID else { return }
        
        library.setMembers(newOrder, ofCollection: collectionID)
    }
    
    private func addMember(_ sourceID: String) {
        switch mode.mode {
        case .creating:
            library.draftMemberIDs.append(sourceID)
            applyFullSnapshot()
        case .managing:
            guard let collectionID = mode.collectionID else { return }
            library.addMember(sourceID, toCollection: collectionID)
            applyFullSnapshot()
        default:
            break
        }
    }
    
    private func removeMember(_ sourceID: String) {
        switch mode.mode {
        case .creating:
            library.draftMemberIDs.removeAll { $0 == sourceID }
            applyFullSnapshot()
        case .managing:
            guard let collectionID = mode.collectionID else { return }
            library.removeMember(sourceID, fromCollection: collectionID)
            applyFullSnapshot()
        default:
            break
        }
    }
    
    // MARK: - Modes
    
    private func showEmptyState() {
        mode = .empty
        if isViewLoaded { reloadData() }
    }
    
    /// Show editor for an existing collection (managing mode — saved at once)
    private func showEditor(for collectionID: String) {
        mode = Shown(mode: .managing, collectionID: collectionID)
        if isViewLoaded {
            switchDataSource()
            reloadData()
        }
    }
    
    /// Show editor for a new collection (creating mode — writes to the draft only)
    private func showCreatingEditor() {
        mode = Shown(mode: .creating)
        if isViewLoaded {
            switchDataSource()
            reloadData()
        }
    }
    
    /// Show reorder-only editor for the default collection
    private func showReorderEditor(for collectionID: String) {
        mode = Shown(mode: .reorderOnly, collectionID: collectionID)
        if isViewLoaded {
            switchDataSource()
            reloadData()
        }
    }
}

// MARK: - Selection

extension CollectionMembersViewController {

    /// The collection view's delegate. It is apart from the screen so that
    /// the delegate methods are not part of the screen's interface.
    @MainActor private final class Events: NSObject, UICollectionViewDelegate {
        weak var screen: CollectionMembersViewController?

        func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
            screen?.didSelectItem(at: indexPath, in: collectionView)
        }
    }

    fileprivate func didSelectItem(at indexPath: IndexPath, in collectionView: UICollectionView) {
        collectionView.deselectItem(at: indexPath, animated: true)
        
        // In reorderOnly mode, tapping does nothing (only drag-to-reorder)
        guard mode.mode == .reorderOnly else {
            // Full mode: toggle add/remove
            guard let item = fullDataSource.itemIdentifier(for: indexPath) else { return }
            switch item.kind {
            case .member:
                removeMember(item.id)
            case .candidate:
                addMember(item.id)
            case .noMembers, .noCandidates:
                break
            }
            return
        }
        // reorderOnly: no-op on tap
    }
}

// MARK: - ManagementFlow

extension CollectionMembersViewController: ManagementFlow {
    public var role: FlowRole { .collectionMembers }

    /// Shows `.newCollectionMembers`, `.collectionMembers`,
    /// `.collectionMemberOrder` and `.empty`; a slot without the identifier
    /// it needs, or of another kind, is logged and ignored.
    public func present(_ slot: FlowSlot) {
        switch slot.kind {
        case .newCollectionMembers:
            showCreatingEditor()
        case .collectionMembers:
            guard let collectionID = slot.targetID else {
                writeLog("Collection members: collectionMembers slot without an id, ignored")
                return
            }
            showEditor(for: collectionID)
        case .collectionMemberOrder:
            guard let collectionID = slot.targetID else {
                writeLog("Collection members: collectionMemberOrder slot without an id, ignored")
                return
            }
            showReorderEditor(for: collectionID)
        case .empty:
            showEmptyState()
        default:
            writeLog("Collection members: unsupported slot kind \(slot.kind.rawValue), ignored")
        }
    }

    /// Takes no files.
    @discardableResult
    public func handleIncomingFile(_ url: URL) -> Bool { false }

    /// Hands a diagnostic to `log`; the message is built only when `log` is set.
    private func writeLog(_ message: @autoclosure () -> String,
                          file: String = #fileID, line: Int = #line) {
        log?(message(), file, line)
    }
}
#endif
