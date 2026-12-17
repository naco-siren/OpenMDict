//
//  SidebarCells.swift
//  OpenMDict-iOS
//
//  Custom UICollectionViewListCell subclasses using updateConfiguration(using:)
//  This is the Apple-recommended approach from WWDC 2020 "Modern cell configuration"
//
//  Key principle: Cells query state from a provider and update themselves.
//  The VC just calls setNeedsUpdateConfiguration() when state changes.
//

import UIKit
import PadReaderCore
import PadReaderUI

// MARK: - State Provider Protocol

/// Protocol for cells to query the current selection state from the view controller.
/// This decouples cells from the specific VC implementation.
protocol SidebarStateProvider: AnyObject {
    var appMode: AppMode { get }
    var isEditingMode: Bool { get }

    var activeGroupId: String? { get }
    var activeDict: (id: String, mirrored: Bool)? { get }

    /// Called when info button is tapped on a dictionary cell
    func didTapInfoButton(forDictId dictId: String)

    /// Called when info button is tapped on a group cell
    func didTapInfoButton(forGroupId groupId: String)

    // MARK: - Library, read each time a cell updates

    func collection(_ id: String) -> SourceCollection?
    func source(_ id: String) -> SidebarSource?

    // MARK: - iCloud Sync Status, nil if cloud sync is disabled

    func syncState(ofSource id: String) -> SourceSyncState?
    func syncHealth(ofCollection id: String) -> SyncHealth?
    func syncHealth(of section: LibrarySidebarSection) -> SyncHealth?

    /// Called when sync status button is tapped on a dictionary cell
    func didTapSyncStatus(forDictId dictId: String)

    /// Called when iCloud status icon is tapped on the "All Dictionaries" section header
    func didTapSectionSyncStatus()

    /// Called when iCloud status icon is tapped on the "My Groups" section header
    func didTapMyGroupsSyncStatus()

    /// Called when iCloud status icon is tapped on a user group cell
    func didTapGroupSyncStatus(forGroupId groupId: String)
}

/// A cell for a group or dictionary.
protocol SidebarLibraryCell: UICollectionViewCell {
    /// Whether the library still has what the cell shows. The cell keeps
    /// its last look when it does not.
    var isInLibrary: Bool { get }
}

// MARK: - Default Group Cell (All Dictionaries)

/// Cell for the "All Dictionaries" group.
/// - Always shows filled icon (books.vertical.fill)
/// - Blue background + white text when selected (only in lookup mode, not editing)
/// - Edit mode: info button for viewing group info
final class DefaultGroupCell: UICollectionViewListCell, SidebarLibraryCell {

    /// As last read.
    var group: SourceCollection?
    weak var stateProvider: SidebarStateProvider?

    var isInLibrary: Bool { group.flatMap { stateProvider?.collection($0.id) } != nil }

    // MARK: - Persistent trailing buttons
    //
    // Added as direct subviews of the cell instead of using `UICellAccessory`.
    // UIKit's outline-disclosure parent machinery resets `accessories` after
    // `setNeedsUpdateConfiguration()`, which makes custom accessory views
    // disappear. Direct subviews are immune to this.

    private lazy var syncButton: UIButton = {
        let btn = UIButton(type: .system)
        btn.translatesAutoresizingMaskIntoConstraints = false
        btn.addTarget(self, action: #selector(sectionSyncTapped), for: .touchUpInside)
        return btn
    }()

    private lazy var infoButton: UIButton = {
        let btn = UIButton(type: .system)
        btn.translatesAutoresizingMaskIntoConstraints = false
        btn.setImage(UIImage(systemName: "info.circle"), for: .normal)
        btn.tintColor = .systemBlue
        btn.addTarget(self, action: #selector(infoButtonTapped(_:)), for: .touchUpInside)
        return btn
    }()

    private lazy var trailingStack: UIStackView = {
        let stack = UIStackView(arrangedSubviews: [syncButton, infoButton])
        stack.axis = .horizontal
        stack.spacing = 2
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }()

    private var trailingStackInstalled = false

    private func installTrailingStackIfNeeded() {
        guard !trailingStackInstalled else { return }
        trailingStackInstalled = true
        contentView.addSubview(trailingStack)
        NSLayoutConstraint.activate([
            trailingStack.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            trailingStack.trailingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.trailingAnchor),
        ])
    }

    // MARK: - Configuration

    override func updateConfiguration(using state: UICellConfigurationState) {
        super.updateConfiguration(using: state)
        guard var group else { return }
        group = stateProvider?.collection(group.id) ?? group
        self.group = group

        let isLookupMode = stateProvider?.appMode == .lookup
        let isEditing = stateProvider?.isEditingMode ?? false

        var content = UIListContentConfiguration.sidebarCell()
        content.text = group.name
        content.image = UIImage(systemName: "books.vertical.fill")

        var bg = UIBackgroundConfiguration.listSidebarCell()

        // Only show selection highlight when NOT in edit mode
        let isActive = isLookupMode && !isEditing && (state.isSelected || state.isHighlighted)

        if isActive {
            content.textProperties.font = .systemFont(ofSize: 20, weight: .bold)
            content.textProperties.color = .white
            content.imageProperties.tintColor = .white
            bg.backgroundColor = .systemBlue
            accessories = [.outlineDisclosure(options: .init(style: .cell, tintColor: .white))]

            // Hide trailing buttons in active/selected state
            if trailingStackInstalled { trailingStack.isHidden = true }
        } else {
            content.textProperties.font = .systemFont(ofSize: 20, weight: .medium)
            content.textProperties.color = .label
            content.imageProperties.tintColor = isEditing ? .label : .systemBlue
            bg.backgroundColor = .clear
            accessories = [.outlineDisclosure(options: .init(style: .cell))]

            if isEditing {
                installTrailingStackIfNeeded()
                trailingStack.isHidden = false

                // Update sync button icon/color
                if let status = stateProvider?.syncHealth(of: .sources) {
                    syncButton.isHidden = false
                    let (iconName, tintColor) = Self.syncIconAndColor(for: status)
                    syncButton.setImage(UIImage(systemName: iconName), for: .normal)
                    syncButton.tintColor = tintColor
                } else {
                    syncButton.isHidden = true
                }

                // Update info button group id
                infoButton.accessibilityIdentifier = group.id
            } else {
                if trailingStackInstalled { trailingStack.isHidden = true }
            }
        }

        contentConfiguration = content
        backgroundConfiguration = bg
    }

    /// Returns (SF Symbol name, tint color) for a given iCloud section status.
    static func syncIconAndColor(for status: SyncHealth) -> (String, UIColor) {
        switch status {
        case .healthy:      return ("checkmark.icloud", .secondaryLabel)
        case .syncing:      return ("arrow.trianglehead.clockwise.icloud", .secondaryLabel)
        case .interrupted: return ("bolt.horizontal.icloud", .systemOrange)
        case .failed:       return ("exclamationmark.icloud", .systemRed)
        }
    }

    static func createSectionSyncButton(status: SyncHealth, target: Any, action: Selector) -> UIButton {
        let button = UIButton(type: .system)
        let (iconName, tintColor) = syncIconAndColor(for: status)
        button.setImage(UIImage(systemName: iconName), for: .normal)
        button.tintColor = tintColor
        button.addTarget(target, action: action, for: .touchUpInside)
        return button
    }

    @objc private func sectionSyncTapped() {
        stateProvider?.didTapSectionSyncStatus()
    }

    @objc private func infoButtonTapped(_ sender: UIButton) {
        guard let groupId = sender.accessibilityIdentifier else { return }
        stateProvider?.didTapInfoButton(forGroupId: groupId)
    }
}

// MARK: - User Group Cell

/// Cell for user-created dictionary groups.
/// - Shows outlined icon normally, filled when this group is active
/// - Blue background + white text when selected (only in lookup mode, not editing)
final class UserGroupCell: UICollectionViewListCell, SidebarLibraryCell {
    
    /// As last read.
    var group: SourceCollection?
    weak var stateProvider: SidebarStateProvider?

    var isInLibrary: Bool { group.flatMap { stateProvider?.collection($0.id) } != nil }
    
    override func updateConfiguration(using state: UICellConfigurationState) {
        super.updateConfiguration(using: state)
        guard var group else { return }
        group = stateProvider?.collection(group.id) ?? group
        self.group = group
        
        // Check if this group is the active one (for icon state)
        let isLookupMode = stateProvider?.appMode == .lookup
        let isEditing = stateProvider?.isEditingMode ?? false
        // let isGroupActive = stateProvider?.activeGroupId == group.id
        
        // Only show selection highlight when NOT in edit mode
        let isSelected = isLookupMode && !isEditing && (state.isSelected || state.isHighlighted)
        
        var content = UIListContentConfiguration.sidebarCell()
        content.text = group.name
        content.image = UIImage(systemName: isSelected ? "folder.fill" : "folder")
        
        var bg = UIBackgroundConfiguration.listSidebarCell()
        
        if isSelected {
            content.textProperties.font = .systemFont(ofSize: 18, weight: .semibold)
            content.textProperties.color = .white
            content.imageProperties.tintColor = .white
            
            bg.backgroundColor = .systemBlue
            
            accessories = [.outlineDisclosure(options: .init(style: .cell, tintColor: .white))]
        } else {
            content.textProperties.font = .systemFont(ofSize: 18, weight: .regular)
            content.textProperties.color = .label
            content.imageProperties.tintColor = isEditing ? .label : .systemBlue
            
            bg.backgroundColor = .clear
            
            var cellAccessories: [UICellAccessory] = [.outlineDisclosure(options: .init(style: .cell))]

            // Sync status + info button in edit mode
            if isEditing {
                // Group-level sync status (considers child dict issues)
                if let status = stateProvider?.syncHealth(ofCollection: group.id) {
                    let syncButton = DefaultGroupCell.createSectionSyncButton(
                        status: status, target: self, action: #selector(groupSyncTapped)
                    )
                    syncButton.accessibilityIdentifier = group.id
                    let syncConfig = UICellAccessory.CustomViewConfiguration(
                        customView: syncButton,
                        placement: .trailing(displayed: .always)
                    )
                    cellAccessories.append(.customView(configuration: syncConfig))
                }

                let infoButton = createInfoButton(for: group.id)
                let infoConfig = UICellAccessory.CustomViewConfiguration(
                    customView: infoButton,
                    placement: .trailing(displayed: .always)
                )
                cellAccessories.append(.customView(configuration: infoConfig))
            }

            accessories = cellAccessories
        }

        contentConfiguration = content
        backgroundConfiguration = bg
    }

    @objc private func groupSyncTapped(_ sender: UIButton) {
        guard let groupId = sender.accessibilityIdentifier else { return }
        stateProvider?.didTapGroupSyncStatus(forGroupId: groupId)
    }

    private func createInfoButton(for groupId: String) -> UIButton {
        let button = UIButton(type: .system)
        button.setImage(UIImage(systemName: "info.circle"), for: .normal)
        button.tintColor = .systemBlue
        button.accessibilityIdentifier = groupId
        button.addTarget(self, action: #selector(infoButtonTapped(_:)), for: .touchUpInside)
        return button
    }

    @objc private func infoButtonTapped(_ sender: UIButton) {
        guard let groupId = sender.accessibilityIdentifier else { return }
        stateProvider?.didTapInfoButton(forGroupId: groupId)
    }
}

// MARK: - Default Group Dictionary Cell

/// Cell for dictionaries inside "All Dictionaries".
/// - Always shows filled icon (book.closed.fill or book.fill)
/// - When parent group is active: open book with blue tint
/// - When directly selected: blue background + white (only in lookup mode)
/// - When highlighted by mirror selection: blue background + white (only in lookup mode)
/// - Loading state: spinner accessory, gray text
/// - Error state: exclamationmark.triangle icon
/// - Edit mode: info button accessory, NO selection highlight
final class DefaultGroupDictCell: UICollectionViewListCell, SidebarLibraryCell {
    
    var dictId: String?
    /// As last read.
    var source: SidebarSource?
    var groupId: String?
    weak var stateProvider: SidebarStateProvider?

    var isInLibrary: Bool { dictId.flatMap { stateProvider?.source($0) } != nil }
    
    override func updateConfiguration(using state: UICellConfigurationState) {
        super.updateConfiguration(using: state)
        guard let dictId, let groupId, var source else { return }
        source = stateProvider?.source(dictId) ?? source
        self.source = source
        
        let isLookupMode = stateProvider?.appMode == .lookup
        let isEditing = stateProvider?.isEditingMode ?? false
        
        let isParentActive = stateProvider?.activeGroupId == groupId
        let isHighlightedBySelection = stateProvider?.activeDict?.id == dictId
        
        let phase = source.phase
        
        // In edit mode: NEVER show selection highlight (blue background)
        // In lookup mode: show highlight if selected or if this dict is the active one
        let shouldHighlight =
            if !isLookupMode || isEditing {
                false
            } else {
                state.isSelected || state.isHighlighted || isHighlightedBySelection
            }
        
        var content = UIListContentConfiguration.sidebarCell()
        content.text = source.title
        
        var bg = UIBackgroundConfiguration.listSidebarCell()
        bg.backgroundColorTransformer = nil
        
        // Build accessories based on state
        var cellAccessories: [UICellAccessory] = []
        
        // Handle loading states first
        switch phase {
        case .unloaded, .loading:
            // Gray text, spinner accessory
            content.image = UIImage(systemName: "book.closed.fill")
            content.textProperties.color = .secondaryLabel
            content.imageProperties.tintColor = .secondaryLabel
            
            bg.backgroundColor = .clear
            
            if phase == .loading {
                // Show spinner
                let spinnerConfig = UICellAccessory.CustomViewConfiguration(
                    customView: {
                        let spinner = UIActivityIndicatorView(style: .medium)
                        spinner.startAnimating()
                        return spinner
                    }(),
                    placement: .trailing()
                )
                cellAccessories.append(.customView(configuration: spinnerConfig))
            }
            
        case .failed:
            // Error state - show warning icon
            content.image = UIImage(systemName: "exclamationmark.triangle.fill")
            content.imageProperties.tintColor = .systemRed
            content.textProperties.color = .systemRed
            
            bg.backgroundColor = .clear
            
        case .described:
            // Metadata loaded state - not yet available for lookup or management
            
            if shouldHighlight {
                // Selected state - blue background + white
                content.image = UIImage(systemName: "book.fill")
                content.imageProperties.tintColor = .white
                content.textProperties.color = .white
                
                bg.backgroundColor = .systemBlue
            } else if isLookupMode && !isEditing && isParentActive {
                // Parent group is active (but this dict not directly selected) - show open book with gray tint
                content.image = UIImage(systemName: "book.fill")
                content.imageProperties.tintColor = .secondaryLabel
                content.textProperties.color = .secondaryLabel
                
                bg.backgroundColor = .clear
            } else {
                // Normal unselected state (including edit mode)
                content.image = UIImage(systemName: "book.closed.fill")
                content.imageProperties.tintColor = .secondaryLabel
                content.textProperties.color = .secondaryLabel
                
                bg.backgroundColor = .clear
            }
            
        case .ready:
            // Normal loaded state
            
            if shouldHighlight {
                // Selected state - blue background + white
                content.image = UIImage(systemName: "book.fill")
                content.imageProperties.tintColor = .white
                content.textProperties.color = .white
                
                bg.backgroundColor = .systemBlue
            } else if isLookupMode && !isEditing && isParentActive {
                // Parent group is active (but this dict not directly selected) - show open book with blue tint
                content.image = UIImage(systemName: "book.fill")
                content.imageProperties.tintColor = isEditing ? .label : .systemBlue
                content.textProperties.color = .label
                
                bg.backgroundColor = .clear
            } else {
                // Normal unselected state (including edit mode)
                content.image = UIImage(systemName: "book.closed.fill")
                content.imageProperties.tintColor = isEditing ? .label : .systemBlue
                content.textProperties.color = .label
                
                bg.backgroundColor = .clear
            }
        }
        
        backgroundConfiguration = bg
        
        // Add sync status + info button in edit mode (for loaded dictionaries)
        if isEditing && (phase == .described || phase == .ready) {
            // Per-dict cloud sync status button
            if let syncStatus = stateProvider?.syncState(ofSource: dictId) {
                let syncButton = createSyncStatusButton(for: dictId, status: syncStatus)
                let syncConfig = UICellAccessory.CustomViewConfiguration(
                    customView: syncButton,
                    placement: .trailing(displayed: .always)
                )
                cellAccessories.append(.customView(configuration: syncConfig))
            }

            let infoButton = createInfoButton(for: dictId)
            let infoConfig = UICellAccessory.CustomViewConfiguration(
                customView: infoButton,
                placement: .trailing(displayed: .always)
            )
            cellAccessories.append(.customView(configuration: infoConfig))
        }

        accessories = cellAccessories
        contentConfiguration = content
    }

    private func createSyncStatusButton(for dictId: String, status: SourceSyncState) -> UIButton {
        let button = UIButton(type: .system)
        let iconName: String
        let tintColor: UIColor
        switch status {
        case .synced:
            iconName = "checkmark.icloud"
            tintColor = .secondaryLabel
        case .pending:
            iconName = "arrow.clockwise.icloud"
            tintColor = .secondaryLabel
        case .tooLarge:
            iconName = "xmark.icloud"
            tintColor = .systemOrange
        case .failed:
            iconName = "exclamationmark.icloud"
            tintColor = .systemRed
        }
        button.setImage(UIImage(systemName: iconName), for: .normal)
        button.tintColor = tintColor
        button.accessibilityIdentifier = dictId
        button.addTarget(self, action: #selector(syncStatusTapped(_:)), for: .touchUpInside)
        return button
    }

    @objc private func syncStatusTapped(_ sender: UIButton) {
        guard let dictId = sender.accessibilityIdentifier else { return }
        stateProvider?.didTapSyncStatus(forDictId: dictId)
    }

    private func createInfoButton(for dictId: String) -> UIButton {
        let button = UIButton(type: .system)
        button.setImage(UIImage(systemName: "info.circle"), for: .normal)
        button.tintColor = .systemBlue
        button.accessibilityIdentifier = dictId
        button.addTarget(self, action: #selector(infoButtonTapped(_:)), for: .touchUpInside)
        return button
    }

    @objc private func infoButtonTapped(_ sender: UIButton) {
        guard let dictId = sender.accessibilityIdentifier else { return }
        stateProvider?.didTapInfoButton(forDictId: dictId)
    }
}

// MARK: - User Group Dictionary Cell (Mirror)

/// Cell for dictionaries inside user groups (mirrors/symbolic links).
/// - Shows outlined icon (book.closed or book)
/// - Light selection style (system default, not deep blue) - only in lookup mode
/// - Loading state: spinner accessory, gray text
/// - Error state: exclamationmark.triangle icon
final class UserGroupDictCell: UICollectionViewListCell, SidebarLibraryCell {
    
    var dictId: String?
    /// As last read.
    var source: SidebarSource?
    var groupId: String?
    weak var stateProvider: SidebarStateProvider?

    var isInLibrary: Bool { dictId.flatMap { stateProvider?.source($0) } != nil }
    
    override func updateConfiguration(using state: UICellConfigurationState) {
        super.updateConfiguration(using: state)
        guard let dictId, var source else { return }
        source = stateProvider?.source(dictId) ?? source
        self.source = source
        
        let isLookupMode = stateProvider?.appMode == .lookup
        let isEditing = stateProvider?.isEditingMode ?? false
        
        let isParentActive = stateProvider?.activeGroupId == groupId
        let phase = source.phase
        
        // Only show selection highlight when NOT in edit mode
        let isSelected = isLookupMode && !isEditing && (state.isSelected || state.isHighlighted)
        let isRelatedDictSelected = isLookupMode && !isEditing && (stateProvider?.activeDict?.id == dictId)

        var content = UIListContentConfiguration.sidebarCell()
        content.text = source.title
        
        var bg = UIBackgroundConfiguration.listSidebarCell()
        bg.backgroundColorTransformer = nil
        
        var cellAccessories: [UICellAccessory] = []
        
        // Handle loading states first
        switch phase {
        case .unloaded, .loading:
            // Gray text, spinner accessory
            content.image = UIImage(systemName: "book.closed")
            content.textProperties.color = .secondaryLabel
            content.imageProperties.tintColor = .secondaryLabel
            
            if phase == .loading {
                let spinnerConfig = UICellAccessory.CustomViewConfiguration(
                    customView: {
                        let spinner = UIActivityIndicatorView(style: .medium)
                        spinner.startAnimating()
                        return spinner
                    }(),
                    placement: .trailing()
                )
                cellAccessories.append(.customView(configuration: spinnerConfig))
            }
            
        case .failed:
            content.image = UIImage(systemName: "exclamationmark.triangle")
            content.textProperties.color = .systemRed
            content.imageProperties.tintColor = .systemRed
            
        case .described:
            // Metadata loaded state - not yet available for lookup or management
            if isSelected || isRelatedDictSelected {
                content.image = UIImage(systemName: "book")
                content.imageProperties.tintColor = .secondaryLabel
                content.textProperties.color = .secondaryLabel
                
                bg.backgroundColor = .tertiarySystemFill
                
            } else if isLookupMode && !isEditing && isParentActive {
                content.image = UIImage(systemName: "book")
                content.imageProperties.tintColor = .secondaryLabel
                content.textProperties.color = .secondaryLabel

            } else {
                content.image = UIImage(systemName: "book.closed")
                content.imageProperties.tintColor = .secondaryLabel
                content.textProperties.color = .secondaryLabel
            }
            
        case .ready:
            // Normal loaded state
            if isSelected || isRelatedDictSelected {
                content.image = UIImage(systemName: "book")
                content.imageProperties.tintColor = .systemBlue
                content.textProperties.color = .systemBlue
                
                bg.backgroundColor = .tertiarySystemFill
                
            } else if isLookupMode && !isEditing && isParentActive {
                content.image = UIImage(systemName: "book")
                content.imageProperties.tintColor = .systemBlue

            } else {
                content.image = UIImage(systemName: "book.closed")
                content.imageProperties.tintColor = isEditing ? .label : .systemBlue
            }
        }
        
        accessories = cellAccessories
        contentConfiguration = content
        backgroundConfiguration = bg
    }
}

// MARK: - Section Header Cell

/// Cell for section headers ("My Groups", "Management").
final class SidebarHeaderCell: UICollectionViewListCell {

    var title: String?
    var isBold: Bool = false
    /// When true, this header shows an iCloud status trailing icon in edit mode.
    var showsSyncStatus: Bool = false
    weak var stateProvider: SidebarStateProvider?

    override func updateConfiguration(using state: UICellConfigurationState) {
        super.updateConfiguration(using: state)
        guard let title = title else { return }

        var content = UIListContentConfiguration.sidebarHeader()
        content.text = title
        if isBold {
            content.textProperties.font = .systemFont(ofSize: 13, weight: .bold)
        }

        contentConfiguration = content

        var cellAccessories: [UICellAccessory] = [.outlineDisclosure(options: .init(style: .header))]

        // iCloud status icon in edit mode (only for "My Groups" header)
        let isEditing = stateProvider?.isEditingMode ?? false
        if isEditing && showsSyncStatus, let status = stateProvider?.syncHealth(of: .collections) {
            let button = DefaultGroupCell.createSectionSyncButton(
                status: status, target: self, action: #selector(syncStatusTapped)
            )
            let config = UICellAccessory.CustomViewConfiguration(
                customView: button,
                placement: .trailing(displayed: .always)
            )
            cellAccessories.append(.customView(configuration: config))
        }

        accessories = cellAccessories
    }

    @objc private func syncStatusTapped() {
        stateProvider?.didTapMyGroupsSyncStatus()
    }
}

// MARK: - Destination Cell

/// Cell for a destination: a row of the management section, disabled
/// (grayed out) while the sidebar is in edit mode, or an action inside
/// another section, which is there for edit mode.
final class SidebarDestinationCell: UICollectionViewListCell {
    
    var destination: SidebarDestination?
    /// Whether this is an action inside another section.
    var isInline = false
    weak var stateProvider: SidebarStateProvider?
    
    override func updateConfiguration(using state: UICellConfigurationState) {
        super.updateConfiguration(using: state)
        guard let destination = destination else { return }
        
        let isActive = state.isSelected || state.isHighlighted
        let isEditing = stateProvider?.isEditingMode ?? false
        let isDisabled = isEditing && !isInline
        
        var content = UIListContentConfiguration.sidebarCell()
        content.text = destination.title
        content.image = UIImage(systemName: destination.symbol)
        var bg = UIBackgroundConfiguration.listSidebarCell()
        
        // Apply styling based on state
        if isDisabled {
            // Disabled state - gray text/icon
            content.textProperties.color = .tertiaryLabel
            content.imageProperties.tintColor = .tertiaryLabel

            bg.backgroundColor = .clear
        } else if isActive {
            // Selected state - blue background + white text/icon
            content.textProperties.color = .white
            content.imageProperties.tintColor = .white

            bg.backgroundColor = .systemBlue
        }
        
        contentConfiguration = content
        backgroundConfiguration = bg
        
        accessories = []
    }
}
