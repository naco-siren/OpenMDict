//
//  GroupDictionaryEditorViewController.swift
//  OpenMDict-iOS
//
//  Third column in Group Management mode - add/remove dictionaries from a group.
//
//  Dual behavior:
//  - Creating mode: reads/writes the data source's draft members (in-memory only)
//  - Managing mode: calls the data source's add/remove directly (immediate persist)
//  - ReorderOnly mode: reorder-only list for the default group (no add/remove controls)
//
//  Layout:
//  - Section "In This Group": dictionaries currently in the group (tap ⊖ to remove)
//  - Section "Available": dictionaries not in the group (tap ⊕ to add)
//  - ReorderOnly: single section with reorder handles, no ⊖/⊕ controls
//

import UIKit
import OpenMDictKit
import PadReaderCore
import PadReaderUI

class GroupDictionaryEditorViewController: UIViewController {
    
    // MARK: - Types
    
    private nonisolated enum Section: Int, CaseIterable {
        case inGroup       // Dictionaries in this group
        case available     // Dictionaries not in this group
        
        func title(_ strings: CollectionManagementStrings) -> String {
            switch self {
            case .inGroup: return strings.inCollectionHeader
            case .available: return strings.availableHeader
            }
        }
    }
    
    /// Single section used for reorderOnly mode
    private nonisolated enum ReorderSection: Int, CaseIterable {
        case dictionaries
        
        func title(_ strings: CollectionManagementStrings) -> String { strings.orderHeader }
    }
    
    /// A row of either data source. The reorder-only list uses `inGroup`
    /// and `emptyInGroup` only.
    private nonisolated struct Item: Hashable {
        enum Kind {
            case inGroup         // A dictionary in the group
            case available       // A dictionary not in the group
            case emptyInGroup    // "No dictionaries" placeholder
            case emptyAvailable  // "All dictionaries added" placeholder
        }

        let kind: Kind
        /// The dictionary of `inGroup` and `available`.
        var id = ""

        static func dict(id: String, inGroup: Bool) -> Item {
            Item(kind: inGroup ? .inGroup : .available, id: id)
        }
        static var emptyInGroup: Item { Item(kind: .emptyInGroup) }
        static var emptyAvailable: Item { Item(kind: .emptyAvailable) }
    }
    
    /// What the editor shows: the mode and, but for `empty` and `creating`,
    /// the group it edits.
    private struct Shown: Equatable {
        enum Mode {
            case empty
            case creating     // New group — reads/writes the draft members
            case managing     // Existing group — immediate persist via service
            case reorderOnly  // Default group — reorder only, no add/remove
        }
        let mode: Mode
        var groupId: String?

        static var empty: Shown { Shown(mode: .empty) }
    }
    
    // MARK: - Data Source

    /// What the screen shows and edits.
    private let serviceDataSource: any CollectionManagementDataSource

    /// The screen's text.
    private let strings: CollectionManagementStrings

    /// The screen's symbols.
    private let symbols: CollectionManagementSymbols

    // MARK: - Management Flow

    /// Receives outcomes when a shell drives this screen as a
    /// `ManagementFlow`. The editor saves as it goes and reports nothing.
    var onFinished: ((FlowOutcome) -> Void)?

    /// Where the shell shows this screen.
    let presentation: ManagementPresentation

    init(management: CollectionManagement, presentation: ManagementPresentation) {
        serviceDataSource = management.dataSource
        strings = management.strings
        symbols = management.symbols
        self.presentation = presentation
        super.init(nibName: nil, bundle: nil)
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
    
    /// Data source for creating/managing modes (two sections: inGroup + available)
    private var fullDataSource: UICollectionViewDiffableDataSource<Section, Item>!
    
    /// Data source for reorderOnly mode (single section: dictionaries)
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
    
    override func viewDidLoad() {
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
        collectionView.delegate = self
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

        // MARK: Dictionary Cell
        let dictReg = UICollectionView.CellRegistration<UICollectionViewListCell, (String, Bool)> {
            [weak self] cell, indexPath, tuple in
            let (dictId, inGroup) = tuple
            let dict = self?.serviceDataSource.source(dictId)
            
            var content = cell.defaultContentConfiguration()
            content.text = dict?.title ?? dictId.prefix(8).description
            
            if inGroup {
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
            let loadState = dict?.phase ?? .unloaded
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
            case .inGroup, .available:
                return collectionView.dequeueConfiguredReusableCell(using: dictReg, for: indexPath, item: (item.id, item.kind == .inGroup))
            case .emptyInGroup:
                return collectionView.dequeueConfiguredReusableCell(using: emptyReg, for: indexPath, item: strings.noMembers)
            case .emptyAvailable:
                return collectionView.dequeueConfiguredReusableCell(using: emptyReg, for: indexPath, item: strings.allAdded)
            }
        }
        
        fullDataSource.supplementaryViewProvider = { collectionView, kind, indexPath in
            collectionView.dequeueConfiguredReusableSupplementary(using: headerReg, for: indexPath)
        }
        
        // MARK: Reordering (inGroup section only)
        fullDataSource.reorderingHandlers.canReorderItem = { item in
            item.kind == .inGroup
        }
        
        fullDataSource.reorderingHandlers.didReorder = { [weak self] transaction in
            self?.commitFullReorder(transaction)
        }
    }
    
    // MARK: - Reorder Data Source (reorderOnly mode)
    
    private func setupReorderDataSource() {
        let strings = strings
        let symbols = symbols

        // MARK: Dictionary Cell (reorder only — no ⊖/⊕, just book + reorder handle)
        let reorderDictReg = UICollectionView.CellRegistration<UICollectionViewListCell, String> {
            [weak self] cell, indexPath, dictId in
            let dict = self?.serviceDataSource.source(dictId)
            
            var content = cell.defaultContentConfiguration()
            content.text = dict?.title ?? dictId.prefix(8).description
            content.image = UIImage(systemName: symbols.member)
            content.imageProperties.tintColor = .systemBlue
            
            // Show load state
            let loadState = dict?.phase ?? .unloaded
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
            case .inGroup, .available:
                return collectionView.dequeueConfiguredReusableCell(using: reorderDictReg, for: indexPath, item: item.id)
            case .emptyInGroup, .emptyAvailable:
                return collectionView.dequeueConfiguredReusableCell(using: emptyReg, for: indexPath, item: strings.noSources)
            }
        }
        
        reorderDataSource.supplementaryViewProvider = { collectionView, kind, indexPath in
            collectionView.dequeueConfiguredReusableSupplementary(using: headerReg, for: indexPath)
        }
        
        // MARK: Reordering
        reorderDataSource.reorderingHandlers.canReorderItem = { item in
            item.kind == .inGroup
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
        let inGroupIds: [String]
        
        switch mode.mode {
        case .empty, .reorderOnly:
            return
        case .creating:
            inGroupIds = serviceDataSource.draftMemberIDs
        case .managing:
            guard let groupId = mode.groupId,
                  let group = serviceDataSource.collection(groupId) else { return }
            inGroupIds = group.sourceIDs
        }
        
        let inGroupSet = Set(inGroupIds)
        let allDicts = serviceDataSource.sourceIDs
        
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        snapshot.appendSections(Section.allCases)
        
        // In group section (ordered)
        let inGroupItems = inGroupIds.map { Item.dict(id: $0, inGroup: true) }
        if inGroupItems.isEmpty {
            snapshot.appendItems([.emptyInGroup], toSection: .inGroup)
        } else {
            snapshot.appendItems(inGroupItems, toSection: .inGroup)
        }
        
        // Available section - all dicts NOT in this group
        let availableItems = allDicts
            .filter { !inGroupSet.contains($0) }
            .map { Item.dict(id: $0, inGroup: false) }
        if availableItems.isEmpty {
            snapshot.appendItems([.emptyAvailable], toSection: .available)
        } else {
            snapshot.appendItems(availableItems, toSection: .available)
        }
        
        fullDataSource.apply(snapshot, animatingDifferences: animated)
    }
    
    private func applyReorderSnapshot(animated: Bool = true) {
        guard mode.mode == .reorderOnly, let groupId = mode.groupId,
              let group = serviceDataSource.collection(groupId) else { return }
        
        var snapshot = NSDiffableDataSourceSnapshot<ReorderSection, Item>()
        snapshot.appendSections(ReorderSection.allCases)
        
        let items = group.sourceIDs.map { Item.dict(id: $0, inGroup: true) }
        if items.isEmpty {
            snapshot.appendItems([.emptyInGroup], toSection: .dictionaries)
        } else {
            snapshot.appendItems(items, toSection: .dictionaries)
        }
        
        reorderDataSource.apply(snapshot, animatingDifferences: animated)
    }
    
    // MARK: - Actions
    
    /// Persist the new order after a drag-and-drop reorder in the full data source (inGroup section).
    private func commitFullReorder(_ transaction: NSDiffableDataSourceTransaction<Section, Item>) {
        let newOrder = transaction.finalSnapshot.itemIdentifiers(inSection: .inGroup).compactMap { item -> String? in
            item.kind == .inGroup ? item.id : nil
        }
        
        guard !newOrder.isEmpty else { return }
        
        switch mode.mode {
        case .creating:
            serviceDataSource.draftMemberIDs = newOrder
        case .managing:
            guard let groupId = mode.groupId else { return }
            serviceDataSource.setMembers(newOrder, ofCollection: groupId)
        default:
            break
        }
    }
    
    /// Persist the new order after a drag-and-drop reorder in the reorder-only data source.
    private func commitReorderOnly(_ transaction: NSDiffableDataSourceTransaction<ReorderSection, Item>) {
        let newOrder = transaction.finalSnapshot.itemIdentifiers(inSection: .dictionaries).compactMap { item -> String? in
            item.kind == .inGroup ? item.id : nil
        }
        
        guard !newOrder.isEmpty, mode.mode == .reorderOnly, let groupId = mode.groupId else { return }
        
        serviceDataSource.setMembers(newOrder, ofCollection: groupId)
    }
    
    private func addDictionary(_ dictId: String) {
        switch mode.mode {
        case .creating:
            serviceDataSource.draftMemberIDs.append(dictId)
            applyFullSnapshot()
        case .managing:
            guard let groupId = mode.groupId else { return }
            serviceDataSource.addMember(dictId, toCollection: groupId)
            applyFullSnapshot()
        default:
            break
        }
    }
    
    private func removeDictionary(_ dictId: String) {
        switch mode.mode {
        case .creating:
            serviceDataSource.draftMemberIDs.removeAll { $0 == dictId }
            applyFullSnapshot()
        case .managing:
            guard let groupId = mode.groupId else { return }
            serviceDataSource.removeMember(dictId, fromCollection: groupId)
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
    
    /// Show editor for an existing group (managing mode — immediate persist)
    private func showEditor(for groupId: String) {
        mode = Shown(mode: .managing, groupId: groupId)
        if isViewLoaded {
            switchDataSource()
            reloadData()
        }
    }
    
    /// Show editor for a new group (creating mode — writes to the draft only)
    private func showCreatingEditor() {
        mode = Shown(mode: .creating)
        if isViewLoaded {
            switchDataSource()
            reloadData()
        }
    }
    
    /// Show reorder-only editor for the default group
    private func showReorderEditor(for groupId: String) {
        mode = Shown(mode: .reorderOnly, groupId: groupId)
        if isViewLoaded {
            switchDataSource()
            reloadData()
        }
    }
}

// MARK: - UICollectionViewDelegate

extension GroupDictionaryEditorViewController: UICollectionViewDelegate {
    
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        
        // In reorderOnly mode, tapping does nothing (only drag-to-reorder)
        guard mode.mode == .reorderOnly else {
            // Full mode: toggle add/remove
            guard let item = fullDataSource.itemIdentifier(for: indexPath) else { return }
            switch item.kind {
            case .inGroup:
                removeDictionary(item.id)
            case .available:
                addDictionary(item.id)
            case .emptyInGroup, .emptyAvailable:
                break
            }
            return
        }
        // reorderOnly: no-op on tap
    }
}

// MARK: - ManagementFlow

extension GroupDictionaryEditorViewController: ManagementFlow {
    var role: FlowRole { .collectionMembers }

    func present(_ slot: FlowSlot) {
        switch slot.kind {
        case .newCollectionMembers:
            showCreatingEditor()
        case .collectionMembers:
            guard let groupId = slot.targetID else {
                debugLog("GroupDictEditor: collectionMembers slot without an id, ignored")
                return
            }
            showEditor(for: groupId)
        case .collectionMemberOrder:
            guard let groupId = slot.targetID else {
                debugLog("GroupDictEditor: collectionMemberOrder slot without an id, ignored")
                return
            }
            showReorderEditor(for: groupId)
        case .empty:
            showEmptyState()
        default:
            debugLog("GroupDictEditor: unsupported slot kind \(slot.kind.rawValue), ignored")
        }
    }

    @discardableResult
    func handleIncomingFile(_ url: URL) -> Bool { false }
}
