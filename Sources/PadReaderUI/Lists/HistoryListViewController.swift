//
//  HistoryListViewController.swift
//  PadReaderUI
//
//  The entries the user opened: one row per entry, for its latest
//  opening, under date headings, newest first. Rows of sources that are
//  not available stay, dimmed. A row is removed with a swipe, without a
//  confirmation; the whole history after one.
//
//  Why: an app lists what its user opened the same way whatever its
//  content. It supplies the rows and removals through a
//  HistoryListProvider, its wording through HistoryListStrings, and what a
//  tap opens through `onSelect`.
//

#if os(iOS)
import Combine
import PadReaderCore
import UIKit

/// The list of entries the user opened, newest first under date headings.
/// An app subclasses it to supply its provider and wording.
@MainActor
open class HistoryListViewController: UIViewController {

    // MARK: - Callbacks

    /// Called after a tap on a row, with the row, whether or not its source
    /// is available; the app decides what to open.
    public var onSelect: ((EntryRow) -> Void)?

    // MARK: - State

    let provider: any HistoryListProvider
    let strings: HistoryListStrings
    /// The moment and the calendar the date headings are counted from,
    /// read at every reload, so a list follows the clock and the time zone.
    var now: () -> Date = { Date() }
    var calendar: () -> Calendar = { Calendar.current }

    private var changesSubscription: AnyCancellable?
    private let selection = EntryListSelection()
    /// Sections are the date headings, which `DateBucket.groupByDate`
    /// keeps unique.
    private(set) var dataSource: UICollectionViewDiffableDataSource<String, EntryRow>!

    // MARK: - Init

    /// - Parameters:
    ///   - provider: Where the rows come from and where removals go. The
    ///     list holds it strongly.
    ///   - strings: The list's wording.
    public init(provider: any HistoryListProvider, strings: HistoryListStrings = .english) {
        self.provider = provider
        self.strings = strings
        super.init(nibName: nil, bundle: nil)
        selection.onSelectItem = { [weak self] indexPath in
            self?.select(at: indexPath)
        }
    }

    /// Not supported: a list is created in code.
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    // MARK: - Lifecycle

    /// Builds the navigation bar, the list and its empty state, reads the
    /// rows, and reads them again a main-queue turn after each change the
    /// provider reports.
    public override func viewDidLoad() {
        super.viewDidLoad()

        navigationItem.title = strings.title
        navigationItem.largeTitleDisplayMode = .automatic
        setUpNavigationBar()

        view.backgroundColor = .systemGroupedBackground
        view.addSubview(collectionView)
        view.addSubview(emptyView)

        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            emptyView.topAnchor.constraint(equalTo: view.topAnchor),
            emptyView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            emptyView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            emptyView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        configureDataSource()
        reload()

        // A change may be reported before it can be read, so the rows are
        // read a turn later.
        changesSubscription = provider.changes
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.reload()
            }
    }

    // MARK: - Reload

    /// Reads the rows again and redraws the list. Loads the view first, so
    /// a list can be refreshed before it is shown.
    public func reload() {
        // The data source is made when the view loads.
        loadViewIfNeeded()

        let groups = DateBucket.groupByDate(
            provider.historyEntries(),
            date: { $0.date },
            title: strings.dateTitle,
            undatedTitle: nil,
            now: now(),
            calendar: calendar()
        )
        applySnapshot(groups: groups, animated: true)
        updateEmptyState(isEmpty: groups.isEmpty)
        rebuildMenus()
    }

    // MARK: - Data Source

    private func configureDataSource() {
        let cellRegistration = UICollectionView.CellRegistration<UICollectionViewListCell, EntryRow> {
            [weak self] cell, _, row in
            guard let self else { return }
            cell.contentConfiguration = EntryListRows.content(
                of: row,
                symbol: "clock",
                sourceUnavailable: self.strings.sourceUnavailable,
                base: cell.defaultContentConfiguration()
            )
            cell.accessories = []
        }

        let headerRegistration = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(
            elementKind: UICollectionView.elementKindSectionHeader
        ) { [weak self] headerView, _, indexPath in
            guard let self,
                  let sectionTitle = self.dataSource.sectionIdentifier(for: indexPath.section) else { return }

            var configuration = UIListContentConfiguration.groupedHeader()
            configuration.text = sectionTitle
            headerView.contentConfiguration = configuration
        }

        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) {
            collectionView, indexPath, row in
            collectionView.dequeueConfiguredReusableCell(using: cellRegistration, for: indexPath, item: row)
        }

        dataSource.supplementaryViewProvider = { collectionView, _, indexPath in
            collectionView.dequeueConfiguredReusableSupplementary(using: headerRegistration, for: indexPath)
        }
    }

    // MARK: - Snapshot

    private func applySnapshot(groups: [DateGroup<EntryRow>], animated: Bool) {
        var snapshot = NSDiffableDataSourceSnapshot<String, EntryRow>()
        for group in groups {
            snapshot.appendSections([group.title])
            snapshot.appendItems(group.items, toSection: group.title)
        }
        // Titles, source names and availability lie outside a row's
        // identity: redraw every row.
        snapshot.reconfigureItems(snapshot.itemIdentifiers)
        dataSource.apply(snapshot, animatingDifferences: animated)
    }

    // MARK: - Views

    private(set) lazy var collectionView: UICollectionView = {
        var configuration = UICollectionLayoutListConfiguration(appearance: .plain)
        configuration.headerMode = .supplementary
        configuration.trailingSwipeActionsConfigurationProvider = { [weak self] indexPath in
            self?.swipeActions(at: indexPath)
        }
        let layout = UICollectionViewCompositionalLayout.list(using: configuration)

        let collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.delegate = selection
        return collectionView
    }()

    private(set) lazy var emptyView: EmptyStateView = {
        let emptyView = EmptyStateView(frame: .zero)
        emptyView.translatesAutoresizingMaskIntoConstraints = false
        emptyView.configure(.entryList(icon: "clock", title: strings.emptyTitle, message: strings.emptyMessage))
        return emptyView
    }()

    // MARK: - Removing

    /// The row's delete action, which removes it at once.
    func swipeActions(at indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        guard let row = dataSource.itemIdentifier(for: indexPath) else { return nil }
        let deleteAction = UIContextualAction(style: .destructive, title: strings.delete) { [weak self, provider] _, _, completion in
            provider.remove(row)
            self?.reload()
            completion(true)
        }
        deleteAction.image = UIImage(systemName: "trash")
        return UISwipeActionsConfiguration(actions: [deleteAction])
    }

    /// The confirmation before the whole history is removed. Delete asks
    /// the provider to remove it and reads the rows again at once.
    func clearAllAlert() -> UIAlertController {
        let alert = UIAlertController(
            title: strings.clearAllTitle,
            message: strings.clearAllMessage,
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: strings.cancel, style: .cancel))
        alert.addAction(UIAlertAction(title: strings.delete, style: .destructive) { [weak self, provider] _ in
            provider.removeAll()
            self?.reload()
        })
        return alert
    }

    private func confirmClearAll() {
        present(clearAllAlert(), animated: true)
        rebuildMenus()
    }

    // MARK: - Navigation Bar

    /// Removes the whole history after a confirmation; disabled while the
    /// list is empty.
    private(set) lazy var clearAllButton: UIBarButtonItem = {
        .init(
            title: strings.clearAll,
            image: UIImage(systemName: "trash"),
            primaryAction: UIAction(attributes: .destructive) { [weak self] _ in
                self?.confirmClearAll()
            }
        )
    }()

    /// Before iOS 16 the bar shows one menu button holding the clear-all
    /// action.
    var overflowMenu: UIMenu {
        let clearAction = UIAction(
            title: strings.clearAll,
            image: UIImage(systemName: "trash"),
            attributes: .destructive
        ) { [weak self] _ in
            self?.confirmClearAll()
        }
        return UIMenu(children: [clearAction])
    }

    private func setUpNavigationBar() {
        if #available(iOS 16, *) {
            navigationItem.style = .navigator
            navigationItem.leadingItemGroups = []
            navigationItem.centerItemGroups = []
            navigationItem.trailingItemGroups = [
                // The representative item must be another instance than the
                // group's item.
                .optionalGroup(
                    customizationIdentifier: "clearAll",
                    representativeItem: UIBarButtonItem(
                        title: strings.clearAll,
                        image: UIImage(systemName: "trash"),
                        primaryAction: UIAction(attributes: .destructive) { [weak self] _ in
                            self?.confirmClearAll()
                        }
                    ),
                    items: [clearAllButton]
                ),
            ]
        } else {
            navigationItem.leftBarButtonItems = []
            navigationItem.rightBarButtonItems = [
                UIBarButtonItem(
                    image: UIImage(systemName: "ellipsis.circle"),
                    menu: overflowMenu
                ),
            ]
        }
    }

    private func rebuildMenus() {
        setUpNavigationBar()
    }

    // MARK: - State Changes

    private func updateEmptyState(isEmpty: Bool) {
        emptyView.isHidden = !isEmpty
        collectionView.isHidden = isEmpty
        clearAllButton.isEnabled = !isEmpty
    }

    private func select(at indexPath: IndexPath) {
        guard let row = dataSource.itemIdentifier(for: indexPath) else { return }
        onSelect?(row)
    }
}
#endif
