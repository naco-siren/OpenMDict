//
//  LibrarySidebarCells.swift
//  PadReaderUI
//
//  The rows of the library sidebar. A row keeps its item and reads what it
//  shows from the sidebar each time it updates, so the sidebar only has to
//  tell rows to update, never which of them changed or how.
//

#if os(iOS)
import PadReaderCore
import UIKit

// MARK: - Base

/// A row of the sidebar.
class LibrarySidebarCell: UICollectionViewListCell {

    /// What the row stands for. Nil until the row is first used.
    private(set) var item: LibrarySidebarItem?
    private(set) weak var sidebar: LibrarySidebarViewController?

    func show(_ item: LibrarySidebarItem, in sidebar: LibrarySidebarViewController) {
        self.item = item
        self.sidebar = sidebar
    }

    /// Whether the library still has the source or collection the row
    /// stands for; false for other rows.
    var isInLibrary: Bool {
        guard let item, let sidebar else { return false }
        switch item.kind {
        case .collection: return sidebar.collection(item.id) != nil
        case .source: return sidebar.source(item.id) != nil
        case .header, .destination: return false
        }
    }

    /// Whether selections are highlighted: they are not while the sidebar
    /// is edited or the app does not browse the library.
    fileprivate var showsSelection: Bool {
        guard let sidebar else { return false }
        return sidebar.isBrowsing && !sidebar.isEditing
    }

    // MARK: Trailing buttons

    fileprivate static func style(_ button: UIButton, symbol: String, color: UIColor) {
        button.setImage(UIImage(systemName: symbol), for: .normal)
        button.tintColor = color
    }

    fileprivate func makeSyncButton(symbol: String, color: UIColor) -> UIButton {
        let button = UIButton(type: .system)
        Self.style(button, symbol: symbol, color: color)
        button.addTarget(self, action: #selector(syncButtonTapped), for: .touchUpInside)
        return button
    }

    fileprivate func makeInfoButton() -> UIButton {
        let button = UIButton(type: .system)
        Self.style(button, symbol: "info.circle", color: .systemBlue)
        button.addTarget(self, action: #selector(infoButtonTapped), for: .touchUpInside)
        return button
    }

    fileprivate static func trailingAccessory(_ view: UIView) -> UICellAccessory {
        .customView(configuration: .init(customView: view, placement: .trailing(displayed: .always)))
    }

    @objc private func syncButtonTapped() {
        guard let item else { return }
        sidebar?.syncStatusTapped(on: item)
    }

    @objc private func infoButtonTapped() {
        guard let item else { return }
        sidebar?.infoButtonTapped(on: item)
    }
}

// MARK: - Sync signs

private extension SyncHealth {
    var sign: (symbol: String, color: UIColor) {
        switch self {
        case .healthy: ("checkmark.icloud", .secondaryLabel)
        case .syncing: ("arrow.trianglehead.clockwise.icloud", .secondaryLabel)
        case .interrupted: ("bolt.horizontal.icloud", .systemOrange)
        case .failed: ("exclamationmark.icloud", .systemRed)
        }
    }
}

private extension SourceSyncState {
    var sign: (symbol: String, color: UIColor) {
        switch self {
        case .synced: ("checkmark.icloud", .secondaryLabel)
        case .pending: ("arrow.clockwise.icloud", .secondaryLabel)
        case .tooLarge: ("xmark.icloud", .systemOrange)
        case .failed: ("exclamationmark.icloud", .systemRed)
        }
    }
}

// MARK: - Default collection

/// The row of the default collection.
final class DefaultCollectionCell: LibrarySidebarCell {

    /// As last read.
    var collection: SourceCollection?

    // UIKit can drop `accessories` of a row with a disclosure control after
    // `setNeedsUpdateConfiguration()`. These buttons are made once and are
    // subviews of the content view, which it leaves alone.
    private lazy var syncButton = makeSyncButton(symbol: "checkmark.icloud", color: .secondaryLabel)
    private lazy var trailingButtons: UIStackView = {
        let stack = UIStackView(arrangedSubviews: [syncButton, makeInfoButton()])
        stack.axis = .horizontal
        stack.spacing = 2
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            stack.trailingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.trailingAnchor),
        ])
        hasTrailingButtons = true
        return stack
    }()
    private var hasTrailingButtons = false

    override func updateConfiguration(using state: UICellConfigurationState) {
        super.updateConfiguration(using: state)
        guard let sidebar, var collection else { return }
        collection = sidebar.collection(collection.id) ?? collection
        self.collection = collection

        var content = UIListContentConfiguration.sidebarCell()
        content.text = collection.name
        content.image = UIImage(systemName: sidebar.symbols.defaultCollection)
        var background = UIBackgroundConfiguration.listSidebarCell()

        if showsSelection && (state.isSelected || state.isHighlighted) {
            content.textProperties.font = .systemFont(ofSize: 20, weight: .bold)
            content.textProperties.color = .white
            content.imageProperties.tintColor = .white
            background.backgroundColor = .systemBlue
            accessories = [.outlineDisclosure(options: .init(style: .cell, tintColor: .white))]
        } else {
            content.textProperties.font = .systemFont(ofSize: 20, weight: .medium)
            content.textProperties.color = .label
            content.imageProperties.tintColor = sidebar.isEditing ? .label : .systemBlue
            background.backgroundColor = .clear
            accessories = [.outlineDisclosure(options: .init(style: .cell))]
        }

        if sidebar.isEditing {
            trailingButtons.isHidden = false
            let sign = sidebar.dataSource.syncHealth(of: .sources)?.sign
            syncButton.isHidden = sign == nil
            if let sign {
                Self.style(syncButton, symbol: sign.symbol, color: sign.color)
            }
        } else if hasTrailingButtons {
            trailingButtons.isHidden = true
        }

        contentConfiguration = content
        backgroundConfiguration = background
    }
}

// MARK: - Collection

/// The row of a collection the user made.
final class UserCollectionCell: LibrarySidebarCell {

    /// As last read.
    var collection: SourceCollection?

    override func updateConfiguration(using state: UICellConfigurationState) {
        super.updateConfiguration(using: state)
        guard let sidebar, var collection else { return }
        collection = sidebar.collection(collection.id) ?? collection
        self.collection = collection

        let isSelected = showsSelection && (state.isSelected || state.isHighlighted)

        var content = UIListContentConfiguration.sidebarCell()
        content.text = collection.name
        content.image = UIImage(
            systemName: isSelected ? sidebar.symbols.selectedCollection : sidebar.symbols.collection
        )
        var background = UIBackgroundConfiguration.listSidebarCell()

        if isSelected {
            content.textProperties.font = .systemFont(ofSize: 18, weight: .semibold)
            content.textProperties.color = .white
            content.imageProperties.tintColor = .white
            background.backgroundColor = .systemBlue
            accessories = [.outlineDisclosure(options: .init(style: .cell, tintColor: .white))]
        } else {
            content.textProperties.font = .systemFont(ofSize: 18, weight: .regular)
            content.textProperties.color = .label
            content.imageProperties.tintColor = sidebar.isEditing ? .label : .systemBlue
            background.backgroundColor = .clear

            var accessories: [UICellAccessory] = [.outlineDisclosure(options: .init(style: .cell))]
            if sidebar.isEditing {
                if let sign = sidebar.dataSource.syncHealth(ofCollection: collection.id)?.sign {
                    accessories.append(Self.trailingAccessory(makeSyncButton(symbol: sign.symbol, color: sign.color)))
                }
                accessories.append(Self.trailingAccessory(makeInfoButton()))
            }
            self.accessories = accessories
        }

        contentConfiguration = content
        backgroundConfiguration = background
    }
}

// MARK: - Source

/// The row of a source in either kind of collection.
class AnySourceCell: LibrarySidebarCell {

    /// As last read.
    var source: SidebarSource?

    /// Reads the source again.
    fileprivate func readSource(from sidebar: LibrarySidebarViewController, id: String) -> SidebarSource? {
        guard let source else { return nil }
        let latest = sidebar.source(id) ?? source
        self.source = latest
        return latest
    }

    /// Whether the source is selected, here or in another collection.
    fileprivate func isShown(_ id: String, _ state: UICellConfigurationState) -> Bool {
        showsSelection && (state.isSelected || state.isHighlighted || sidebar?.activeSourceID == id)
    }

    /// Whether the collection the row is in is selected.
    fileprivate func isCollectionShown(_ collectionID: String?) -> Bool {
        showsSelection && sidebar?.activeCollectionID == collectionID
    }

    fileprivate static func makeSpinner() -> UICellAccessory {
        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.startAnimating()
        return .customView(configuration: .init(customView: spinner, placement: .trailing()))
    }
}

/// The row of a source in the default collection.
final class SourceCell: AnySourceCell {

    override func updateConfiguration(using state: UICellConfigurationState) {
        super.updateConfiguration(using: state)
        guard let sidebar, let item, let source = readSource(from: sidebar, id: item.id) else { return }
        let symbols = sidebar.symbols
        let phase = source.phase

        var content = UIListContentConfiguration.sidebarCell()
        content.text = source.title
        var background = UIBackgroundConfiguration.listSidebarCell()
        background.backgroundColorTransformer = nil
        background.backgroundColor = .clear
        var accessories: [UICellAccessory] = []

        switch phase {
        case .unloaded, .loading:
            content.image = UIImage(systemName: symbols.source)
            content.textProperties.color = .secondaryLabel
            content.imageProperties.tintColor = .secondaryLabel
            if phase == .loading {
                accessories.append(Self.makeSpinner())
            }

        case .failed:
            content.image = UIImage(systemName: "exclamationmark.triangle.fill")
            content.textProperties.color = .systemRed
            content.imageProperties.tintColor = .systemRed

        case .described, .ready:
            if isShown(item.id, state) {
                content.image = UIImage(systemName: symbols.openSource)
                content.textProperties.color = .white
                content.imageProperties.tintColor = .white
                background.backgroundColor = .systemBlue
            } else {
                let isOpen = isCollectionShown(item.collectionID)
                content.image = UIImage(systemName: isOpen ? symbols.openSource : symbols.source)
                content.textProperties.color = phase == .ready ? .label : .secondaryLabel
                content.imageProperties.tintColor = phase == .ready
                    ? (sidebar.isEditing ? .label : .systemBlue)
                    : .secondaryLabel
            }
            if sidebar.isEditing {
                if let sign = sidebar.dataSource.syncState(ofSource: item.id)?.sign {
                    accessories.append(Self.trailingAccessory(makeSyncButton(symbol: sign.symbol, color: sign.color)))
                }
                accessories.append(Self.trailingAccessory(makeInfoButton()))
            }
        }

        self.accessories = accessories
        contentConfiguration = content
        backgroundConfiguration = background
    }
}

/// The row of a source in a collection the user made: the same source once
/// more, with lighter symbols and highlight and without buttons.
final class MemberCell: AnySourceCell {

    override func updateConfiguration(using state: UICellConfigurationState) {
        super.updateConfiguration(using: state)
        guard let sidebar, let item, let source = readSource(from: sidebar, id: item.id) else { return }
        let symbols = sidebar.symbols
        let phase = source.phase

        var content = UIListContentConfiguration.sidebarCell()
        content.text = source.title
        var background = UIBackgroundConfiguration.listSidebarCell()
        background.backgroundColorTransformer = nil
        var accessories: [UICellAccessory] = []

        switch phase {
        case .unloaded, .loading:
            content.image = UIImage(systemName: symbols.member)
            content.textProperties.color = .secondaryLabel
            content.imageProperties.tintColor = .secondaryLabel
            if phase == .loading {
                accessories.append(Self.makeSpinner())
            }

        case .failed:
            content.image = UIImage(systemName: "exclamationmark.triangle")
            content.textProperties.color = .systemRed
            content.imageProperties.tintColor = .systemRed

        case .described, .ready:
            let isShown = isShown(item.id, state)
            let isOpen = isShown || isCollectionShown(item.collectionID)
            content.image = UIImage(systemName: isOpen ? symbols.openMember : symbols.member)
            if phase == .described {
                content.textProperties.color = .secondaryLabel
                content.imageProperties.tintColor = .secondaryLabel
            } else {
                if isShown {
                    content.textProperties.color = .systemBlue
                }
                content.imageProperties.tintColor = sidebar.isEditing ? .label : .systemBlue
            }
            if isShown {
                background.backgroundColor = .tertiarySystemFill
            }
        }

        self.accessories = accessories
        contentConfiguration = content
        backgroundConfiguration = background
    }
}

// MARK: - Heading

/// The heading of the collections or of the destinations.
final class SidebarHeaderCell: LibrarySidebarCell {

    var title: String?

    override func updateConfiguration(using state: UICellConfigurationState) {
        super.updateConfiguration(using: state)
        guard let sidebar, let title else { return }

        var content = UIListContentConfiguration.sidebarHeader()
        content.text = title
        contentConfiguration = content

        var accessories: [UICellAccessory] = [.outlineDisclosure(options: .init(style: .header))]
        if sidebar.isEditing, item?.section == .collections,
           let sign = sidebar.dataSource.syncHealth(of: .collections)?.sign {
            accessories.append(Self.trailingAccessory(makeSyncButton(symbol: sign.symbol, color: sign.color)))
        }
        self.accessories = accessories
    }
}

// MARK: - Destination

/// The row of a destination. In the section of destinations it is dimmed
/// while the sidebar is edited; below the rows of another section it is
/// there for that.
final class DestinationCell: LibrarySidebarCell {

    /// As last read.
    var destination: SidebarDestination?

    override func updateConfiguration(using state: UICellConfigurationState) {
        super.updateConfiguration(using: state)
        guard let sidebar, let item, var destination else { return }
        destination = sidebar.shownDestinations[item.id] ?? destination
        self.destination = destination

        var content = UIListContentConfiguration.sidebarCell()
        content.text = destination.title
        content.image = UIImage(systemName: destination.symbol)
        var background = UIBackgroundConfiguration.listSidebarCell()

        if sidebar.isEditing && !item.isInlineDestination {
            content.textProperties.color = .tertiaryLabel
            content.imageProperties.tintColor = .tertiaryLabel
            background.backgroundColor = .clear
        } else if state.isSelected || state.isHighlighted {
            content.textProperties.color = .white
            content.imageProperties.tintColor = .white
            background.backgroundColor = .systemBlue
        }

        contentConfiguration = content
        backgroundConfiguration = background
        accessories = []
    }
}
#endif
