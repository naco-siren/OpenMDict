//
//  SavedEntryListViewController.swift
//  PadReaderUI
//
//  The entries the user saved, in one of three orders: by when each was
//  saved or last opened, both under date headings, or by how often each
//  was opened, in one list with the count beside each row; each order in
//  either direction. Rows of sources that are not available stay, dimmed.
//  A row can be removed after a confirmation, or every row at once.
//
//  Why: an app lists what its user saved the same way whatever its
//  content. It supplies the rows and removals through a
//  SavedEntryListProvider, its wording through SavedEntryListStrings, and
//  what a tap opens through `onSelect`. The order lasts as long as the
//  list; choosing an order starts it newest or most opened first.
//

#if os(iOS)
import Combine
import PadReaderCore
import UIKit

/// The list of saved entries (the bookmarks a page's bookmark control
/// makes), ordered by date saved, date last opened or times opened, in
/// either direction. An app subclasses it to supply its provider and
/// wording.
@MainActor
open class SavedEntryListViewController: UIViewController {

    /// The orders the sort menu offers, in menu order.
    enum SortMode: Int, CaseIterable {
        case bySavedDate = 0
        case byLastOpened = 1
        case byOpenCount = 2

        func title(in strings: SavedEntryListStrings) -> String {
            switch self {
            case .bySavedDate: return strings.bySavedDate
            case .byLastOpened: return strings.byLastOpened
            case .byOpenCount: return strings.byOpenCount
            }
        }

        var symbol: String {
            switch self {
            case .bySavedDate: return "calendar"
            case .byLastOpened: return "clock"
            case .byOpenCount: return "sum"
            }
        }
    }

    // MARK: - Callbacks

    /// Called after a tap on a row, with the row, whether or not its source
    /// is available; the app decides what to open.
    public var onSelect: ((EntryRow) -> Void)?

    // MARK: - State

    let provider: any SavedEntryListProvider
    let strings: SavedEntryListStrings
    /// The moment and the calendar the date headings are counted from,
    /// read at every reload, so a list follows the clock and the time zone.
    var now: () -> Date = { Date() }
    var calendar: () -> Calendar = { Calendar.current }

    private(set) var sortMode: SortMode = .bySavedDate
    private(set) var isAscending = false
    /// When and how often each listed entry was opened. It is not part of a
    /// row's identity, so every reload redraws every row.
    private(set) var usage: [EntryReference: EntryUsage] = [:]

    private var changesSubscription: AnyCancellable?
    private let selection = EntryListSelection()
    private(set) var dataSource: UICollectionViewDiffableDataSource<EntryListSection, EntryRow>!

    // MARK: - Init

    /// - Parameters:
    ///   - provider: Where the rows come from and where removals go. The
    ///     list holds it strongly.
    ///   - strings: The list's wording.
    public init(provider: any SavedEntryListProvider, strings: SavedEntryListStrings = .english) {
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

        title = strings.title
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

        let rows = provider.savedEntries()
        usage = provider.usage(of: rows.map(\.entry))

        applySnapshot(rows: rows, animated: true)
        updateEmptyState(isEmpty: rows.isEmpty)
        rebuildMenus()
    }

    // MARK: - Data Source

    private func configureDataSource() {
        let cellRegistration = UICollectionView.CellRegistration<UICollectionViewListCell, EntryRow> {
            [weak self] cell, _, row in
            guard let self else { return }
            cell.contentConfiguration = EntryListRows.content(
                of: row,
                symbol: "bookmark",
                sourceUnavailable: self.strings.sourceUnavailable,
                base: cell.defaultContentConfiguration()
            )

            // The open-count order shows each row's count at its end.
            if self.sortMode == .byOpenCount {
                let countLabel = UILabel()
                countLabel.text = "\(self.usage[row.entry]?.openCount ?? 0)"
                countLabel.font = .monospacedDigitSystemFont(ofSize: 15, weight: .regular)
                countLabel.textColor = .secondaryLabel
                cell.accessories = [
                    .customView(configuration: .init(
                        customView: countLabel,
                        placement: .trailing(displayed: .always)
                    ))
                ]
            } else {
                cell.accessories = []
            }
        }

        let headerRegistration = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(
            elementKind: UICollectionView.elementKindSectionHeader
        ) { [weak self] headerView, _, indexPath in
            guard let self,
                  let section = self.dataSource.sectionIdentifier(for: indexPath.section) else { return }
            // The open-count order's one section has no heading.
            if let title = EntryListSection.title(of: section) {
                var configuration = UIListContentConfiguration.groupedHeader()
                configuration.text = title
                headerView.contentConfiguration = configuration
                headerView.isHidden = false
            } else {
                headerView.contentConfiguration = nil
                headerView.isHidden = true
            }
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

    private func applySnapshot(rows: [EntryRow], animated: Bool) {
        var snapshot = NSDiffableDataSourceSnapshot<EntryListSection, EntryRow>()

        switch sortMode {
        case .bySavedDate:
            appendSavedDateSections(to: &snapshot, rows: rows)
        case .byLastOpened:
            appendLastOpenedSections(to: &snapshot, rows: rows)
        case .byOpenCount:
            appendOpenCountSection(to: &snapshot, rows: rows)
        }

        // Titles, source names, availability, counts and last-opened dates
        // lie outside a row's identity: redraw every row.
        snapshot.reconfigureItems(snapshot.itemIdentifiers)
        dataSource.apply(snapshot, animatingDifferences: animated)
    }

    /// Groups by the date each entry was saved; rows without one are left
    /// out.
    private func appendSavedDateSections(
        to snapshot: inout NSDiffableDataSourceSnapshot<EntryListSection, EntryRow>,
        rows: [EntryRow]
    ) {
        let groups = DateBucket.groupByDate(
            rows,
            date: { $0.date },
            title: strings.dateTitle,
            undatedTitle: nil,
            now: now(),
            calendar: calendar()
        )
        appendDateSections(groups, to: &snapshot)
    }

    /// Sorts by the date each entry was last opened, then groups by it;
    /// rows never opened form a last group.
    private func appendLastOpenedSections(
        to snapshot: inout NSDiffableDataSourceSnapshot<EntryListSection, EntryRow>,
        rows: [EntryRow]
    ) {
        let usage = usage
        let sorted = rows.sorted { a, b in
            let dateA = usage[a.entry]?.lastOpenedAt ?? .distantPast
            let dateB = usage[b.entry]?.lastOpenedAt ?? .distantPast
            return isAscending ? dateA < dateB : dateA > dateB
        }
        let groups = DateBucket.groupByDate(
            sorted,
            date: { usage[$0.entry]?.lastOpenedAt },
            title: strings.dateTitle,
            undatedTitle: strings.undatedTitle,
            now: now(),
            calendar: calendar()
        )
        appendDateSections(groups, to: &snapshot)
    }

    /// Ascending turns the newest-first groups around, and each group's
    /// rows with them.
    private func appendDateSections(
        _ groups: [DateGroup<EntryRow>],
        to snapshot: inout NSDiffableDataSourceSnapshot<EntryListSection, EntryRow>
    ) {
        let ordered: [(title: String, rows: [EntryRow])] = isAscending
            ? groups.reversed().map { (title: $0.title, rows: Array($0.items.reversed())) }
            : groups.map { (title: $0.title, rows: $0.items) }
        for group in ordered {
            let section = EntryListSection.dateGroup(group.title)
            snapshot.appendSections([section])
            snapshot.appendItems(group.rows, toSection: section)
        }
    }

    /// One untitled section, by how often each entry was opened.
    private func appendOpenCountSection(
        to snapshot: inout NSDiffableDataSourceSnapshot<EntryListSection, EntryRow>,
        rows: [EntryRow]
    ) {
        let usage = usage
        let sorted = rows.sorted { a, b in
            let countA = usage[a.entry]?.openCount ?? 0
            let countB = usage[b.entry]?.openCount ?? 0
            return isAscending ? countA < countB : countA > countB
        }
        snapshot.appendSections([.all])
        snapshot.appendItems(sorted, toSection: .all)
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
        emptyView.configure(.entryList(icon: "bookmark.slash", title: strings.emptyTitle, message: strings.emptyMessage))
        return emptyView
    }()

    // MARK: - Removing

    /// The row's remove action, which asks before removing.
    func swipeActions(at indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        guard let row = dataSource.itemIdentifier(for: indexPath) else { return nil }
        let removeAction = UIContextualAction(style: .destructive, title: strings.remove) { [weak self] _, _, completion in
            guard let self else { completion(false); return }
            self.present(self.removalAlert(for: row, completion: completion), animated: true)
        }
        removeAction.image = UIImage(systemName: "bookmark.slash")
        return UISwipeActionsConfiguration(actions: [removeAction])
    }

    /// The confirmation before `row` is removed. Cancel keeps it and
    /// reports false; Delete removes it through the provider, reads the
    /// rows again and reports true.
    func removalAlert(for row: EntryRow, completion: @escaping (Bool) -> Void) -> UIAlertController {
        let alert = UIAlertController(
            title: strings.remove,
            message: strings.removeMessage(row.listTitle, row.sourceTitle),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: strings.cancel, style: .cancel) { _ in
            completion(false)
        })
        alert.addAction(UIAlertAction(title: strings.delete, style: .destructive) { [weak self, provider] _ in
            provider.remove(row)
            self?.reload()
            completion(true)
        })
        return alert
    }

    /// The confirmation before every row is removed. Delete asks the
    /// provider to remove them all and reads the rows again at once; a
    /// removal that completes later shows when `changes` emits.
    func clearAllAlert() -> UIAlertController {
        let alert = UIAlertController(
            title: strings.clearAll,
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

    /// One button for the whole sort menu: the order, then the direction.
    private(set) lazy var sortButton: UIBarButtonItem = {
        .init(
            title: strings.sortMenu,
            image: UIImage(systemName: "line.3.horizontal.decrease"),
            menu: sortMenu
        )
    }()

    /// Removes every row after a confirmation; disabled while the list is
    /// empty.
    private(set) lazy var clearAllButton: UIBarButtonItem = {
        .init(
            title: strings.clearAll,
            image: UIImage(systemName: "trash"),
            primaryAction: UIAction(attributes: .destructive) { [weak self] _ in
                self?.confirmClearAll()
            }
        )
    }()

    /// The orders, the current one checked, then the two directions.
    var sortMenu: UIMenu {
        let orderActions = SortMode.allCases.map { mode in
            UIAction(
                title: mode.title(in: strings),
                image: UIImage(systemName: mode.symbol),
                state: mode == sortMode ? .on : .off
            ) { [weak self] _ in
                self?.updateSorting(mode: mode, isAscending: false)
            }
        }
        let orderSection = UIMenu(options: .displayInline, children: orderActions)

        let ascendingAction = UIAction(
            title: strings.ascending,
            image: UIImage(systemName: "arrow.up"),
            state: isAscending ? .on : .off
        ) { [weak self] _ in
            self?.updateSorting(isAscending: true)
        }
        let descendingAction = UIAction(
            title: strings.descending,
            image: UIImage(systemName: "arrow.down"),
            state: !isAscending ? .on : .off
        ) { [weak self] _ in
            self?.updateSorting(isAscending: false)
        }
        let directionSection = UIMenu(options: .displayInline, children: [ascendingAction, descendingAction])

        return UIMenu(children: [orderSection, directionSection])
    }

    private func setUpNavigationBar() {
        if #available(iOS 16, *) {
            // The title at the leading edge; the clear-all button folds into
            // the overflow menu when the bar is short of room.
            navigationItem.style = .navigator
            navigationItem.leadingItemGroups = []
            navigationItem.centerItemGroups = []
            navigationItem.trailingItemGroups = [
                .fixedGroup(items: [sortButton]),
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
            navigationItem.rightBarButtonItems = [clearAllButton, sortButton]
        }
    }

    /// Rebuilds the sort menu, so its checkmarks follow the order, and the
    /// bar.
    private func rebuildMenus() {
        sortButton.menu = sortMenu
        setUpNavigationBar()
    }

    // MARK: - State Changes

    private func updateEmptyState(isEmpty: Bool) {
        emptyView.isHidden = !isEmpty
        collectionView.isHidden = isEmpty
        clearAllButton.isEnabled = !isEmpty
    }

    func updateSorting(mode: SortMode? = nil, isAscending: Bool? = nil) {
        if let mode {
            sortMode = mode
        }
        if let isAscending {
            self.isAscending = isAscending
        }
        reload()
    }

    private func select(at indexPath: IndexPath) {
        guard let row = dataSource.itemIdentifier(for: indexPath) else { return }
        onSelect?(row)
    }
}
#endif
