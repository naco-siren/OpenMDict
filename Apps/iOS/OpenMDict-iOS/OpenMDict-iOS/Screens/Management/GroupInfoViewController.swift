//
//  GroupInfoViewController.swift
//  OpenMDict-iOS
//
//  Group configuration view controller (second column in Management mode).
//  Symmetric to DictInfoViewController but much simpler — no file I/O.
//
//  Modes:
//  - Creating: New group with editable name, no delete
//  - Managing (viewing): Read-only name, stats, "Manage Dictionaries" (compact)
//  - Managing (editing): Editable name, delete button
//  - ViewingDefault: Read-only view for "All Dictionaries" — no edit, no delete
//
//  Navigation:
//  - Regular mode: Cancel/Done/Edit buttons
//  - Compact mode: System back + "Manage Dictionaries" row to push third column
//

import UIKit
import Combine
import OpenMDictKit
import PadReaderCore
import PadReaderUI

// MARK: - View Controller

class GroupInfoViewController: UIViewController {
    
    // MARK: - Data Source

    /// What the screen shows and edits.
    private let serviceDataSource: any CollectionManagementDataSource

    /// The screen's text.
    private let strings: CollectionManagementStrings

    /// The screen's symbols.
    private let symbols: CollectionManagementSymbols

    // MARK: - Management Flow

    /// Receives this screen's outcomes: `.dismissed` when it is closed,
    /// `.showSecondary` with the members slot of the shown group when its
    /// members row is tapped in compact, `.collectionCreated`,
    /// `.collectionChanged` and `.collectionDeleted` after a save or delete.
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

    /// What the screen shows: the mode and the group it is about. A group
    /// being created has no identifier yet and is shown as "pending".
    private struct Shown: Equatable {
        enum Mode {
            case creating        // New group, always actively editing
            case managing        // Existing group, view/edit toggle
            case viewingDefault  // Default group, read-only
        }
        let mode: Mode
        let groupId: String
    }

    private var currentMode: Shown? {
        didSet {
            if isViewLoaded {
                updateUI()
            }
        }
    }
    
    /// Whether the user is in editing mode (vs viewing mode)
    /// - Creating mode: always true
    /// - Managing mode: toggleable via Edit/Done buttons
    /// - ViewingDefault: always false
    private var isEditingMode: Bool = false {
        didSet {
            if isViewLoaded {
                updateNavigationBar()
                applyCurrentSnapshot()
            }
        }
    }
    
    /// Tracks if user has made changes that need saving
    private var hasUnsavedChanges: Bool = false {
        didSet { updateDoneButtonState() }
    }
    
    /// Whether the current name conflicts with an existing group
    private var hasNameConflict: Bool = false {
        didSet { updateDoneButtonState() }
    }
    
    private var hasEmptyName: Bool = false {
        didSet { updateDoneButtonState() }
    }
    
    /// True when creating a group with zero dictionaries selected.
    /// Only gates the Done button in creating mode.
    private var hasNoDictionaries: Bool = true {
        didSet { updateDoneButtonState() }
    }
    
    /// Edited display name (tracks changes)
    private var editedName: String?
    
    /// Subscription for member changes (of the draft or of the shown group)
    private var dictCountCancellable: AnyCancellable?
    
    /// Computed header style for the displayName section.
    /// Kept in `Section.headerStyle` so the diffable data source sees a
    /// change and reconfigures the header.
    private var displayNameHeaderStyle: Section.HeaderStyle {
        guard let mode = currentMode?.mode else { return .plain }
        let isActivelyEditing: Bool = switch mode {
        case .creating: true
        case .managing: isEditingMode
        case .viewingDefault: false
        }
        guard isActivelyEditing else { return .plain }
        if hasEmptyName { return .empty }
        return hasNameConflict ? .conflict : .active
    }
    
    /// Whether current mode is viewingDefault
    private var isViewingDefaultMode: Bool {
        currentMode?.mode == .viewingDefault
    }
    
    // MARK: - UI
    
    private nonisolated struct Section: Hashable {
        enum Kind {
            case displayName     // Group name with contextual header
            case containedItems  // Dict count cell
            case stats           // Created/modified dates
            case dangerZone      // Delete button (editing mode only)
        }

        let kind: Kind
        /// The header of `displayName`.
        var headerStyle: HeaderStyle = .plain
        /// Whether `displayName` names the default group.
        var isDefault = false
        /// Whether `containedItems` is drawn collapsed; encoded so the
        /// section rebuilds on a layout change.
        var compact = false

        static func displayName(_ style: HeaderStyle, isDefault: Bool) -> Section {
            Section(kind: .displayName, headerStyle: style, isDefault: isDefault)
        }

        static func containedItems(compact: Bool) -> Section {
            Section(kind: .containedItems, compact: compact)
        }

        static var stats: Section { Section(kind: .stats) }

        static var dangerZone: Section { Section(kind: .dangerZone) }

        /// Header style for displayName section, encoded so diffable data source
        /// naturally detects changes and reconfigures the supplementary view.
        enum HeaderStyle: Hashable {
            case plain      // viewing mode: default gray header
            case active     // editing: pencil icon + tintColor
            case empty      // editing + name empty: warning icon + red
            case conflict   // editing + name conflict: warning icon + red
        }
        
        func title(_ strings: CollectionManagementStrings) -> String? {
            switch kind {
            case .displayName: return isDefault ? strings.defaultNameHeader : strings.nameHeader
            case .containedItems: return strings.membersHeader
            case .stats: return strings.detailsHeader
            case .dangerZone: return nil
            }
        }
    }
    
    private nonisolated struct Item: Hashable {
        enum Kind {
            // Display Name
            case nameLabel       // Viewing mode: read-only
            case nameField       // Editing mode: text view

            // Contained Items
            case containedItems  // Dict count (tappable in compact)

            // Stats
            case createdDate
            case modifiedDate
            case count

            // Danger Zone
            case deleteButton
        }

        let kind: Kind
        /// The name, the formatted date or the count's title.
        var text = ""
        /// The number of members or the count's value.
        var number = 0
        /// The count's symbol.
        var symbol = ""
        /// The count's place among the counts, which keeps equal counts
        /// apart.
        var position = 0

        static func nameLabel(current: String) -> Item { Item(kind: .nameLabel, text: current) }
        static func nameField(current: String) -> Item { Item(kind: .nameField, text: current) }
        static func containedItems(_ count: Int) -> Item { Item(kind: .containedItems, number: count) }
        static func createdDate(_ date: String) -> Item { Item(kind: .createdDate, text: date) }
        static func modifiedDate(_ date: String) -> Item { Item(kind: .modifiedDate, text: date) }
        static func count(_ count: CollectionCount, at position: Int) -> Item {
            Item(kind: .count, text: count.title, number: count.value, symbol: count.symbol, position: position)
        }
        static var deleteButton: Item { Item(kind: .deleteButton) }
    }
    
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    
    private lazy var collectionView: UICollectionView = {
        var config = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
        config.headerMode = .supplementary
        let layout = UICollectionViewCompositionalLayout.list(using: config)
        
        let cv = UICollectionView(frame: .zero, collectionViewLayout: layout)
        cv.translatesAutoresizingMaskIntoConstraints = false
        cv.delegate = self
        cv.backgroundColor = .systemGroupedBackground
        return cv
    }()
    
    // MARK: - Navigation Items
    
    private lazy var editButton: UIBarButtonItem = {
        UIBarButtonItem(barButtonSystemItem: .edit, target: self, action: #selector(editTapped))
    }()
    
    private lazy var doneButton: UIBarButtonItem = {
        let button = UIBarButtonItem(barButtonSystemItem: .done, target: self, action: #selector(doneTapped))
        button.isEnabled = false
        return button
    }()
    
    private lazy var cancelButton: UIBarButtonItem = {
        UIBarButtonItem(barButtonSystemItem: .cancel, target: self, action: #selector(cancelTapped))
    }()

    /// Explicit close button for iOS 26 compact mode where the system back button
    /// may not appear due to UISplitViewController column-swap behavior.
    private lazy var closeButton: UIBarButtonItem = {
        UIBarButtonItem(barButtonSystemItem: .close, target: self, action: #selector(closeTapped))
    }()
    
    /// Reference to the name text view (for reading edited value)
    private weak var nameTextView: UITextView?
    
    private func updateDoneButtonState() {
        var canSave = hasUnsavedChanges && !hasNameConflict && !hasEmptyName
        if currentMode?.mode == .creating {
            canSave = canSave && !hasNoDictionaries
        }
        doneButton.isEnabled = canSave
    }
    
    /// Check if split view is collapsed (compact mode)
    private var isSplitViewCollapsed: Bool {
        var vc: UIViewController? = self
        while let current = vc {
            if let splitVC = current as? UISplitViewController {
                return splitVC.isCollapsed
            }
            vc = current.parent
        }
        return traitCollection.horizontalSizeClass == .compact
    }
    
    // MARK: - Lifecycle
    
    override func viewDidLoad() {
        super.viewDidLoad()

        view.backgroundColor = .systemGroupedBackground

        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        configureDataSource()
        updateUI()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // Re-apply navigation bar configuration.
        // On iOS 26 compact mode, UISplitViewController column swaps may cause
        // the wrapper UINavigationController to lose bar button item state.
        updateNavigationBar()
    }
    
    /// Track previous collapsed state to detect changes
    private var previousIsCollapsed: Bool?
    
    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        
        let isCollapsed = isSplitViewCollapsed
        if previousIsCollapsed != isCollapsed {
            previousIsCollapsed = isCollapsed
            applyCurrentSnapshot()
        }
    }
    
    // MARK: - Data Source
    
    private func configureDataSource() {
        let strings = strings
        let symbols = symbols

        // MARK: Contained Items Cell (dual mode: info in regular, button in compact)
        let containedItemsReg = UICollectionView.CellRegistration<UICollectionViewListCell, Int> {
            [weak self] cell, indexPath, count in
            guard let self else { return }
            
            let isCollapsed = self.isSplitViewCollapsed
            let isDefault = self.isViewingDefaultMode
            let isEmpty = count == 0
            let countStr = strings.memberCount(count)
            
            if isCollapsed && !isDefault {
                // COMPACT (user groups): button-like cell with disclosure chevron
                var content = UIListContentConfiguration.cell()
                content.textProperties.font = .preferredFont(forTextStyle: .headline)
                content.textProperties.color = .white
                
                if isEmpty {
                    content.image = UIImage(systemName: "exclamationmark.triangle")
                    content.text = strings.addMembersPrompt
                } else {
                    content.image = UIImage(systemName: symbols.members)
                    content.text = countStr
                }
                content.imageProperties.tintColor = .white
                cell.contentConfiguration = content
                
                cell.accessories = [.disclosureIndicator(options: .init(tintColor: .white.withAlphaComponent(0.7)))]
                
                var bg = UIBackgroundConfiguration.listGroupedCell()
                bg.backgroundColor = isEmpty ? .systemOrange : .systemBlue
                bg.cornerRadius = 10
                cell.backgroundConfiguration = bg
            } else if isCollapsed && isDefault {
                // COMPACT (default group): button-like cell to navigate to reorder editor
                var content = UIListContentConfiguration.cell()
                content.textProperties.font = .preferredFont(forTextStyle: .headline)
                content.textProperties.color = .white
                content.image = UIImage(systemName: "arrow.up.arrow.down")
                content.text = strings.reorderMembers
                content.imageProperties.tintColor = .white
                cell.contentConfiguration = content
                
                cell.accessories = [.disclosureIndicator(options: .init(tintColor: .white.withAlphaComponent(0.7)))]
                
                var bg = UIBackgroundConfiguration.listGroupedCell()
                bg.backgroundColor = .systemBlue
                bg.cornerRadius = 10
                cell.backgroundConfiguration = bg
            } else {
                // REGULAR: info-style cell (not tappable)
                var content = UIListContentConfiguration.cell()
                
                if isEmpty && !isDefault {
                    content.image = UIImage(systemName: "exclamationmark.triangle")
                    content.imageProperties.tintColor = .systemOrange
                    content.text = strings.needsMembers
                    content.textProperties.color = .systemOrange
                } else {
                    content.image = UIImage(systemName: symbols.members)
                    content.imageProperties.tintColor = .secondaryLabel
                    content.text = countStr
                    content.textProperties.color = .secondaryLabel
                }
                cell.contentConfiguration = content
                cell.accessories = []
                cell.backgroundConfiguration = .listGroupedCell()
            }
        }
        
        // MARK: Name Label (viewing mode)
        let nameLabelReg = UICollectionView.CellRegistration<UICollectionViewListCell, String> { cell, indexPath, value in
            var content = UIListContentConfiguration.cell()
            content.text = value.isEmpty ? strings.untitled : value
            content.textProperties.color = value.isEmpty ? .tertiaryLabel : .label
            content.textProperties.numberOfLines = 0
            cell.contentConfiguration = content
            cell.accessories = []
        }
        
        // MARK: Name Field (editing mode - UITextView)
        let nameFieldReg = UICollectionView.CellRegistration<UICollectionViewListCell, String> { [weak self] cell, indexPath, value in
            cell.contentView.subviews.forEach { $0.removeFromSuperview() }
            cell.contentConfiguration = nil
            
            let textView = UITextView()
            textView.text = value
            textView.font = .preferredFont(forTextStyle: .body)
            textView.textContainerInset = .zero
            textView.textContainer.lineFragmentPadding = 0
            textView.isScrollEnabled = false
            textView.backgroundColor = .clear
            textView.delegate = self
            textView.translatesAutoresizingMaskIntoConstraints = false
            
            self?.nameTextView = textView
            
            cell.contentView.addSubview(textView)
            NSLayoutConstraint.activate([
                textView.leadingAnchor.constraint(equalTo: cell.contentView.layoutMarginsGuide.leadingAnchor),
                textView.trailingAnchor.constraint(equalTo: cell.contentView.layoutMarginsGuide.trailingAnchor),
                textView.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: 12),
                textView.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -12),
                textView.heightAnchor.constraint(greaterThanOrEqualToConstant: 24),
            ])
            
            cell.accessories = []
        }
        
        // MARK: Info Cell (icon + title + value)
        let infoReg = UICollectionView.CellRegistration<UICollectionViewListCell, (icon: String, title: String, value: String)> {
            cell, indexPath, data in
            var content = UIListContentConfiguration.subtitleCell()
            content.text = data.title
            content.secondaryText = data.value.isEmpty ? "—" : data.value
            content.secondaryTextProperties.color = data.value.isEmpty ? .tertiaryLabel : .secondaryLabel
            content.image = UIImage(systemName: data.icon)
            content.imageProperties.tintColor = .secondaryLabel
            cell.contentConfiguration = content
            cell.accessories = []
        }
        
        // MARK: Delete Button
        let deleteReg = UICollectionView.CellRegistration<UICollectionViewListCell, Void> { cell, indexPath, _ in
            var content = UIListContentConfiguration.cell()
            content.text = strings.deleteCollection
            content.textProperties.color = .systemRed
            content.textProperties.alignment = .center
            cell.contentConfiguration = content
            cell.accessories = []
        }
        
        // MARK: Header (style read from the section's `headerStyle`)
        let headerReg = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(
            elementKind: UICollectionView.elementKindSectionHeader
        ) { [weak self] headerView, elementKind, indexPath in
            guard let self,
                  let section = self.dataSource.sectionIdentifier(for: indexPath.section) else { return }
            var content = headerView.defaultContentConfiguration()
            
            switch section.kind {
            case .displayName:
                content.text = section.title(strings)
                switch section.headerStyle {
                case .plain:
                    break  // default gray header
                case .active:
                    content.image = .init(systemName: "pencil")
                    content.imageProperties.tintColor = .tintColor
                    content.imageProperties.preferredSymbolConfiguration = .init(scale: .medium)
                    content.textProperties.color = .tintColor
                case .empty:
                    content.image = .init(systemName: "exclamationmark.triangle")
                    content.imageProperties.tintColor = .systemRed
                    content.imageProperties.preferredSymbolConfiguration = .init(scale: .medium)
                    content.text = strings.emptyName
                    content.textProperties.color = .systemRed
                case .conflict:
                    content.image = .init(systemName: "exclamationmark.triangle")
                    content.imageProperties.tintColor = .systemRed
                    content.imageProperties.preferredSymbolConfiguration = .init(scale: .medium)
                    content.text = strings.nameTaken
                    content.textProperties.color = .systemRed
                }
            default:
                content.text = section.title(strings)
            }
            
            headerView.contentConfiguration = content
        }
        
        // MARK: Data Source Provider
        dataSource = UICollectionViewDiffableDataSource<Section, Item>(collectionView: collectionView) {
            collectionView, indexPath, item in
            
            switch item.kind {
            case .nameLabel:
                return collectionView.dequeueConfiguredReusableCell(using: nameLabelReg, for: indexPath, item: item.text)
            case .nameField:
                return collectionView.dequeueConfiguredReusableCell(using: nameFieldReg, for: indexPath, item: item.text)
                
            case .containedItems:
                return collectionView.dequeueConfiguredReusableCell(using: containedItemsReg, for: indexPath, item: item.number)
            case .createdDate:
                return collectionView.dequeueConfiguredReusableCell(using: infoReg, for: indexPath, item: ("calendar", strings.created, item.text))
            case .modifiedDate:
                return collectionView.dequeueConfiguredReusableCell(using: infoReg, for: indexPath, item: ("clock", strings.modified, item.text))
            case .count:
                let formatted = NumberFormatter.localizedString(from: NSNumber(value: item.number), number: .decimal)
                return collectionView.dequeueConfiguredReusableCell(using: infoReg, for: indexPath, item: (item.symbol, item.text, formatted))

            case .deleteButton:
                return collectionView.dequeueConfiguredReusableCell(using: deleteReg, for: indexPath, item: ())
            }
        }
        
        dataSource.supplementaryViewProvider = { collectionView, kind, indexPath in
            collectionView.dequeueConfiguredReusableSupplementary(using: headerReg, for: indexPath)
        }
    }
    
    // MARK: - UI Updates
    
    private func updateUI() {
        guard let shown = currentMode else {
            title = strings.title
            return
        }
        let groupId = shown.groupId
        
        switch shown.mode {
        case .creating:
            title = strings.newCollection
            isEditingMode = true
            hasUnsavedChanges = true  // New group always has "changes" to save
            
        case .managing:
            let group = serviceDataSource.collection(groupId)
            title = group?.name ?? strings.title
            if !isEditingMode {
                hasUnsavedChanges = false
            }
            
        case .viewingDefault:
            let group = serviceDataSource.collection(groupId)
            title = group?.name ?? strings.defaultCollectionTitle
            isEditingMode = false
            hasUnsavedChanges = false
        }
        
        updateNavigationBar()
        applyCurrentSnapshot()
    }
    
    private func updateNavigationBar() {
        guard let mode = currentMode?.mode else { return }
        
        switch mode {
        case .creating:
            // Creating: Cancel / Done
            navigationItem.leftBarButtonItem = cancelButton
            navigationItem.rightBarButtonItem = doneButton
            
        case .managing:
            if isEditingMode {
                // Editing mode: Cancel / Done
                navigationItem.leftBarButtonItem = cancelButton
                navigationItem.rightBarButtonItem = doneButton
            } else {
                // Viewing mode: (back) / Edit
                // On iOS 26 compact, the system back button may not appear after
                // UISplitViewController column swaps. Provide an explicit close button.
                if #available(iOS 26, *), isSplitViewCollapsed {
                    navigationItem.leftBarButtonItem = closeButton
                } else {
                    navigationItem.leftBarButtonItem = nil
                }
                navigationItem.rightBarButtonItem = editButton
            }

        case .viewingDefault:
            // Read-only: no edit buttons
            if #available(iOS 26, *), isSplitViewCollapsed {
                navigationItem.leftBarButtonItem = closeButton
            } else {
                navigationItem.leftBarButtonItem = nil
            }
            navigationItem.rightBarButtonItem = nil
        }
    }
    
    private func applyCurrentSnapshot() {
        guard let shown = currentMode else { return }
        
        switch shown.mode {
        case .creating:
            applyCreatingSnapshot(groupId: shown.groupId)
        case .managing:
            applyManagingSnapshot(groupId: shown.groupId)
        case .viewingDefault:
            applyViewingDefaultSnapshot(groupId: shown.groupId)
        }
    }
    
    private func applyCreatingSnapshot(groupId: String) {
        let group = serviceDataSource.collection(groupId)
        let name = editedName ?? group?.name ?? strings.newCollection
        let isCollapsed = isSplitViewCollapsed
        
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        
        // SECTION: Name (always editable in creating mode)
        let nameSection = Section.displayName(displayNameHeaderStyle, isDefault: false)
        snapshot.appendSections([nameSection])
        snapshot.appendItems([.nameField(current: name)], toSection: nameSection)
        
        // SECTION: Contained Items (compact state encoded → section rebuilds on layout change)
        let itemsSection = Section.containedItems(compact: isCollapsed)
        snapshot.appendSections([itemsSection])
        let count = serviceDataSource.draftMemberIDs.count
        snapshot.appendItems([.containedItems(count)], toSection: itemsSection)
        
        dataSource.apply(snapshot, animatingDifferences: true)
    }
    
    private func applyManagingSnapshot(groupId: String) {
        guard let group = serviceDataSource.collection(groupId) else {
            debugLog("⚠️ applyManagingSnapshot: group not found for \(groupId.prefix(8))...")
            return
        }
        
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        let name = editedName ?? group.name
        let nameSection = Section.displayName(displayNameHeaderStyle, isDefault: false)
        
        if isEditingMode {
            // EDITING MODE: editable name + delete
            snapshot.appendSections([nameSection])
            snapshot.appendItems([.nameField(current: name)], toSection: nameSection)
            
            snapshot.appendSections([.dangerZone])
            snapshot.appendItems([.deleteButton], toSection: .dangerZone)
            
        } else {
            // VIEWING MODE: read-only name + contained items + stats
            let isCollapsed = isSplitViewCollapsed
            
            snapshot.appendSections([nameSection])
            snapshot.appendItems([.nameLabel(current: name)], toSection: nameSection)
            
            // Contained Items (own section, tappable in compact)
            let itemsSection = Section.containedItems(compact: isCollapsed)
            snapshot.appendSections([itemsSection])
            let count = group.sourceIDs.count
            snapshot.appendItems([.containedItems(count)], toSection: itemsSection)
            
            // Stats (dates only)
            var statsItems: [Item] = []
            if let created = group.createdAt {
                statsItems.append(.createdDate(strings.date(created)))
            }
            if let modified = group.modifiedAt {
                statsItems.append(.modifiedDate(strings.date(modified)))
            }

            // Counters of the group, such as its lookups and bookmarks
            statsItems += serviceDataSource.counts(ofCollection: group.id).enumerated().map { .count($1, at: $0) }

            if !statsItems.isEmpty {
                snapshot.appendSections([.stats])
                snapshot.appendItems(statsItems, toSection: .stats)
            }
        }

        dataSource.apply(snapshot, animatingDifferences: true)
    }

    private func applyViewingDefaultSnapshot(groupId: String) {
        guard let group = serviceDataSource.collection(groupId) else {
            debugLog("⚠️ applyViewingDefaultSnapshot: group not found for \(groupId.prefix(8))...")
            return
        }
        
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        let nameSection = Section.displayName(.plain, isDefault: true)
        let isCollapsed = isSplitViewCollapsed
        
        // SECTION: Name (read-only)
        snapshot.appendSections([nameSection])
        snapshot.appendItems([.nameLabel(current: group.name)], toSection: nameSection)
        
        // SECTION: Contained Items (tappable in compact for reorder navigation)
        let itemsSection = Section.containedItems(compact: isCollapsed)
        snapshot.appendSections([itemsSection])
        let count = group.sourceIDs.count
        snapshot.appendItems([.containedItems(count)], toSection: itemsSection)
        
        // Stats: created date, modified date, counters
        var statsItems: [Item] = []
        if let created = group.createdAt {
            statsItems.append(.createdDate(strings.date(created)))
        }
        if let modified = group.modifiedAt {
            statsItems.append(.modifiedDate(strings.date(modified)))
        }
        statsItems += serviceDataSource.counts(ofCollection: groupId).enumerated().map { .count($1, at: $0) }

        snapshot.appendSections([.stats])
        snapshot.appendItems(statsItems, toSection: .stats)

        dataSource.apply(snapshot, animatingDifferences: true)
    }
    
    // MARK: - Navigation Actions
    
    @objc private func editTapped() {
        guard currentMode?.mode == .managing else { return }
        isEditingMode = true
    }
    
    /// Close button action (iOS 26 compact fallback for missing system back button).
    /// Exits management mode and navigates back to the sidebar.
    @objc private func closeTapped() {
        onFinished?(.dismissed)
        if isSplitViewCollapsed, let splitVC = findSplitViewController() {
            splitVC.show(.primary)
        }
    }

    @objc private func cancelTapped() {
        guard let mode = currentMode?.mode else { return }
        
        switch mode {
        case .creating:
            if hasUnsavedChanges {
                showAbandonCreateAlert()
            } else {
                performCancelCreate()
            }
            
        case .managing:
            if hasUnsavedChanges {
                showAbandonEditingAlert()
            } else {
                exitEditingMode()
            }
            
        case .viewingDefault:
            break  // No cancel in read-only mode
        }
    }
    
    @objc private func doneTapped() {
        // Sync text view value before saving
        if let text = nameTextView?.text {
            editedName = text
        }
        
        guard let shown = currentMode else { return }
        
        switch shown.mode {
        case .creating:
            performSaveCreate(groupId: shown.groupId)
        case .managing:
            performSaveEdit(groupId: shown.groupId)
        case .viewingDefault:
            break  // No done in read-only mode
        }
    }
    
    private func exitEditingMode() {
        editedName = nil
        hasUnsavedChanges = false
        hasNameConflict = false
        hasEmptyName = false
        hasNoDictionaries = true
        isEditingMode = false
        nameTextView = nil
    }
    
    // MARK: - Alerts
    
    private func showAbandonCreateAlert() {
        let alert = UIAlertController(
            title: strings.discardNewTitle,
            message: strings.discardNewMessage,
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: strings.keepEditing, style: .cancel))
        alert.addAction(UIAlertAction(title: strings.discard, style: .destructive) { [weak self] _ in
            self?.performCancelCreate()
        })
        present(alert, animated: true)
    }
    
    private func showAbandonEditingAlert() {
        let alert = UIAlertController(
            title: strings.discardChangesTitle,
            message: strings.discardChangesMessage,
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: strings.keepEditing, style: .cancel))
        alert.addAction(UIAlertAction(title: strings.discard, style: .destructive) { [weak self] _ in
            self?.exitEditingMode()
        })
        present(alert, animated: true)
    }
    
    private func showDeleteConfirmation() {
        guard let shown = currentMode, shown.mode == .managing else { return }
        let groupId = shown.groupId
        let group = serviceDataSource.collection(groupId)
        
        let alert = UIAlertController(
            title: strings.deleteCollection,
            message: strings.deleteCollectionMessage(group?.name),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: strings.cancel, style: .cancel))
        alert.addAction(UIAlertAction(title: strings.delete, style: .destructive) { [weak self] _ in
            self?.performDelete(groupId: groupId)
        })
        present(alert, animated: true)
    }
    
    // MARK: - Perform Actions
    
    /// Cancel creating - just discard session state (groups was never modified)
    private func performCancelCreate() {
        serviceDataSource.discardDraft()
        
        dictCountCancellable = nil
        editedName = nil
        hasUnsavedChanges = false
        hasNameConflict = false
        hasEmptyName = false
        hasNoDictionaries = true
        nameTextView = nil
        currentMode = nil
        
        onFinished?(.dismissed)
        
        if isSplitViewCollapsed, let splitVC = findSplitViewController() {
            splitVC.show(.primary)
        }
    }
    
    private func performSaveCreate(groupId: String) {
        let name = (editedName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = name.isEmpty ? strings.newCollection : name
        let pendingDicts = serviceDataSource.draftMemberIDs
        
        // Create the group and set its dictionaries in one go
        let groupId = serviceDataSource.createCollection(named: finalName)

        if !pendingDicts.isEmpty {
            serviceDataSource.setMembers(pendingDicts, ofCollection: groupId)
        }

        serviceDataSource.discardDraft()

        dictCountCancellable = nil
        editedName = nil
        hasUnsavedChanges = false
        hasNameConflict = false
        hasEmptyName = false
        hasNoDictionaries = true
        nameTextView = nil

        onFinished?(.collectionCreated(id: groupId))
    }
    
    private func performSaveEdit(groupId: String) {
        let name = (editedName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        
        if !name.isEmpty {
            do {
                try serviceDataSource.renameCollection(groupId, to: name)
                title = name
            } catch {
                debugLog("⚠️ Failed to rename group: \(error)")
            }
        }
        
        editedName = nil
        hasUnsavedChanges = false
        hasNameConflict = false
        hasEmptyName = false
        hasNoDictionaries = true
        isEditingMode = false
        nameTextView = nil
        
        onFinished?(.collectionChanged(id: groupId))
    }
    
    private func performDelete(groupId: String) {
        serviceDataSource.deleteCollection(groupId)

        editedName = nil
        hasUnsavedChanges = false
        currentMode = nil

        onFinished?(.collectionDeleted(id: groupId))
    }
    
    private func findSplitViewController() -> UISplitViewController? {
        var vc: UIViewController? = self
        while let current = vc {
            if let splitVC = current as? UISplitViewController {
                return splitVC
            }
            vc = current.parent
        }
        return nil
    }
    
    // MARK: - Modes
    
    /// Show in creating mode (new group)
    private func showCreatingMode(pendingName: String) {
        editedName = pendingName
        hasUnsavedChanges = true
        hasNameConflict = false
        hasEmptyName = false
        hasNoDictionaries = serviceDataSource.draftMemberIDs.isEmpty
        isEditingMode = true
        nameTextView = nil
        
        // Subscribe to the draft's member changes for stats + Done button
        dictCountCancellable = serviceDataSource.draftMemberChanges
            .sink { [weak self] ids in
                guard let self else { return }
                self.hasNoDictionaries = ids.isEmpty
                self.applyCurrentSnapshot()
            }
        
        currentMode = Shown(mode: .creating, groupId: "pending")  // placeholder, real ID assigned on save
    }
    
    /// Show in managing mode (existing group)
    private func showManagingMode(for groupId: String) {
        editedName = nil
        hasUnsavedChanges = false
        hasNameConflict = false
        hasEmptyName = false
        hasNoDictionaries = true
        isEditingMode = false
        nameTextView = nil
        
        // Subscribe to the group's member changes for stats update
        if let memberChanges = serviceDataSource.memberChanges(ofCollection: groupId) {
            dictCountCancellable = memberChanges
                .sink { [weak self] _ in
                    self?.applyCurrentSnapshot()
                }
        }
        
        currentMode = Shown(mode: .managing, groupId: groupId)
    }
    
    /// Show in read-only mode for the default group
    private func showViewingDefaultMode(for groupId: String) {
        editedName = nil
        hasUnsavedChanges = false
        hasNameConflict = false
        hasEmptyName = false
        hasNoDictionaries = false
        isEditingMode = false
        nameTextView = nil
        dictCountCancellable = nil
        
        currentMode = Shown(mode: .viewingDefault, groupId: groupId)
    }
    
    /// Reset to idle state (no group selected). Called when exiting management mode.
    private func resetToEmptyState() {
        dictCountCancellable = nil
        editedName = nil
        hasUnsavedChanges = false
        hasNameConflict = false
        hasEmptyName = false
        hasNoDictionaries = true
        isEditingMode = false
        nameTextView = nil
        currentMode = nil
    }
}

// MARK: - ManagementFlow

extension GroupInfoViewController: ManagementFlow {
    var role: FlowRole { .collectionInfo }

    func present(_ slot: FlowSlot) {
        switch slot.kind {
        case .newCollection:
            showCreatingMode(pendingName: slot.pendingName ?? strings.newCollection)
        case .collectionDetail:
            guard let groupId = slot.targetID else {
                debugLog("GroupInfo: collectionDetail slot without an id, ignored")
                return
            }
            showManagingMode(for: groupId)
        case .defaultCollectionDetail:
            guard let groupId = slot.targetID else {
                debugLog("GroupInfo: defaultCollectionDetail slot without an id, ignored")
                return
            }
            showViewingDefaultMode(for: groupId)
        case .empty:
            resetToEmptyState()
        default:
            debugLog("GroupInfo: unsupported slot kind \(slot.kind.rawValue), ignored")
        }
    }

    @discardableResult
    func handleIncomingFile(_ url: URL) -> Bool { false }

    /// The members slot that matches the shown mode. A group being created
    /// has no id yet, so its slot carries none.
    private func membersSlot(of shown: Shown) -> FlowSlot {
        switch shown.mode {
        case .creating:
            return .newCollectionMembers
        case .managing:
            return .collectionMembers(shown.groupId)
        case .viewingDefault:
            return .collectionMemberOrder(shown.groupId)
        }
    }
}

// MARK: - UICollectionViewDelegate

extension GroupInfoViewController: UICollectionViewDelegate {
    
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return }
        
        switch item.kind {
        case .containedItems:
            // In compact mode, this cell acts as navigation to the dictionary editor
            guard isSplitViewCollapsed else { return }
            guard let shown = currentMode else { return }
            onFinished?(.showSecondary(membersSlot(of: shown)))
            
        case .deleteButton:
            showDeleteConfirmation()
            
        default:
            break
        }
    }
}

// MARK: - UITextViewDelegate

private let maxNameLength = 50

extension GroupInfoViewController: UITextViewDelegate {
    
    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        // Block newlines (including pasted text with newlines)
        if text.rangeOfCharacter(from: .newlines) != nil { return false }
        // Enforce character limit
        let current = textView.text ?? ""
        let updated = (current as NSString).replacingCharacters(in: range, with: text)
        return updated.count <= maxNameLength
    }
    
    func textViewDidChange(_ textView: UITextView) {
        editedName = textView.text
        hasUnsavedChanges = true
        
        // Inline name conflict validation
        validateNameConflict()
        
        // Animate cell height change
        collectionView.collectionViewLayout.invalidateLayout()
    }
}

// MARK: - Name Validation

private extension GroupInfoViewController {
    
    func validateNameConflict() {
        let trimmed = (editedName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        // The collection whose name is edited; the default one never is.
        let editedID = currentMode?.mode == .viewingDefault ? nil : currentMode?.groupId
        
        // Check empty
        let empty = trimmed.isEmpty
        if empty != hasEmptyName {
            hasEmptyName = empty
            patchDisplayNameHeader()
        }
        
        // Check if any OTHER user group has this exact name
        let conflict = !trimmed.isEmpty && serviceDataSource.collections
            .filter { !$0.isDefault && $0.id != editedID }
            .contains { $0.name == trimmed }
        
        if conflict != hasNameConflict {
            hasNameConflict = conflict
            // Patch header directly to avoid snapshot rebuild (which kills first responder)
            patchDisplayNameHeader()
        }
    }
    
    /// Directly update the visible displayName header without re-applying the snapshot.
    /// Used during text editing to preserve first responder.
    private func patchDisplayNameHeader() {
        let style = displayNameHeaderStyle
        let snapshot = dataSource.snapshot()
        // Find the displayName section regardless of its current HeaderStyle
        guard let sectionIndex = snapshot.sectionIdentifiers.firstIndex(where: {
            $0.kind == .displayName
        }) else { return }
        
        let headerIndexPath = IndexPath(item: 0, section: sectionIndex)
        guard let headerView = collectionView.supplementaryView(
            forElementKind: UICollectionView.elementKindSectionHeader,
            at: headerIndexPath
        ) as? UICollectionViewListCell else { return }
        
        var content = headerView.defaultContentConfiguration()
        content.text = Section.displayName(style, isDefault: false).title(strings)
        switch style {
        case .plain:
            break
        case .active:
            content.image = .init(systemName: "pencil")
            content.imageProperties.tintColor = .tintColor
            content.imageProperties.preferredSymbolConfiguration = .init(scale: .medium)
            content.textProperties.color = .tintColor
        case .empty:
            content.image = .init(systemName: "exclamationmark.triangle")
            content.imageProperties.tintColor = .systemRed
            content.imageProperties.preferredSymbolConfiguration = .init(scale: .medium)
            content.text = strings.emptyName
            content.textProperties.color = .systemRed
        case .conflict:
            content.image = .init(systemName: "exclamationmark.triangle")
            content.imageProperties.tintColor = .systemRed
            content.imageProperties.preferredSymbolConfiguration = .init(scale: .medium)
            content.text = strings.nameTaken
            content.textProperties.color = .systemRed
        }
        headerView.contentConfiguration = content
    }
}
