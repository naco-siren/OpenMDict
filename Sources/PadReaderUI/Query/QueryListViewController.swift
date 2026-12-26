//
//  QueryListViewController.swift
//  PadReaderUI
//
//  The list under a query field, in three states:
//  - field not active: the entries opened from here, under date headings
//  - active and empty: the clipboard, then the same history
//  - with a query: the sections the session found, or what it is doing
//
//  Why: typing, scopes, history and the empty states work the same
//  whatever is searched. The list reads a QuerySession, a
//  QueryHistoryProvider and a few values; the app subclasses it and says
//  what is searched (`context`), which scopes there are (`scopes`) and
//  which session searches in each (`session(for:replacing:)`). It asks for
//  the context each time it needs it and keeps no copy, so a renamed source
//  or collection never shows an old name.
//

#if os(iOS)
import Combine
import PadReaderCore
import UIKit

/// A query field, its scopes, and the rows for what is typed.
@MainActor
open class QueryListViewController: UIViewController {

    // MARK: - Callbacks

    /// Called with the entry a tap on a found or history row opens.
    public var onOpen: ((QueryOpening) -> Void)?
    /// Called when the user asks for the whole history.
    var onViewAllHistory: (() -> Void)?
    /// Called when the query field becomes active.
    var onSearchActivated: (() -> Void)?
    /// Called when the query field stops being active.
    var onSearchDeactivated: (() -> Void)?

    // MARK: - For subclasses

    /// What is searched now; nil while nothing is chosen. Read at each use.
    /// Call `contextDidChange()` when it stands for something else, and
    /// `refreshTitle()` when only its title or symbol changed.
    open var context: QueryListContext? { nil }

    /// Searches in `selection` from now on: gives it to the app's sessions
    /// and calls `contextDidChange()`. A shell calls it for every scope the
    /// user picks, also before the view loads. The default does nothing.
    open func load(_ selection: any ScopeSelection) {}

    /// Where an entry opened from this list now counts as found, for the
    /// app's records; nil for nowhere in particular. The default is the
    /// scope of `context`.
    open var recordedScope: LookupScope? { context?.scope }

    /// The scopes the bar under the field offers, the first one selected at
    /// the start. With fewer than two there is no bar; a list without any
    /// shows the session `session` is set to. Read when the field is made
    /// and at `reloadScopes()`.
    open var scopes: [QueryScopeDescriptor] { [] }

    /// The session that searches in the scope `scopeID`, asked for each
    /// time the scope is selected, and for the first scope when the view
    /// loads, or the first scopes come, without a `session`. An app that
    /// wants a scope to keep its query and rows returns the same session
    /// again.
    ///
    /// Without a session the field searches nothing, and the list stays as
    /// the last session left it: its sections, its status line, and whether
    /// it was still searching. An app that returns nil says in
    /// `emptyState()` what to show meanwhile.
    ///
    /// - Parameter current: The session of the scope that was selected, for
    ///   a new one to take its query from.
    open func session(for scopeID: String, replacing current: (any QuerySession)?) -> (any QuerySession)? {
        current
    }

    /// The sections to show while there is a query: those of `found`, the
    /// sections last read from the session, that have rows.
    ///
    /// A section left out here still counts as found. An override that can
    /// hide everything overrides `emptyState()` too, or the list is blank.
    open func visibleSections(of found: [QuerySection]) -> [QuerySection] {
        found.filter { !$0.rows.isEmpty }
    }

    /// The SF Symbol `emptyState()` shows while there is no context. An app
    /// names one that stands for its kind of source.
    open var noContextSymbol: String { "magnifyingglass" }

    /// What to show in place of the rows, or nil to show the rows. Asked
    /// after every change to what the list shows.
    open func emptyState() -> EmptyStateView.Configuration? {
        if !activity.isActive {
            if context == nil { return noContextState }
            return history.isEmpty ? noHistoryState : nil
        }
        if activity.query.isEmpty {
            return sections.isEmpty ? noHistoryState : nil
        }
        if context == nil { return noContextState }
        guard found.allSatisfy(\.rows.isEmpty) else { return nil }
        if !isSettled {
            return .loading(
                icon: "rectangle.and.text.magnifyingglass",
                title: strings.searching,
                message: statusMessage
            )
        }
        let icon: String
        if #available(iOS 16.0, *) {
            icon = "info.bubble"
        } else {
            icon = "info.circle"
        }
        return .compact(
            icon: icon,
            title: strings.noResults(searchController.searchBar.text ?? ""),
            message: nil
        )
    }

    /// The actions of the context menu of a row that opens `opening`, asked
    /// for when the menu opens. Without any there is no menu.
    open func contextMenuActions(for opening: QueryOpening) -> [UIAction] { [] }

    /// The row whose action a tap on `row` does, asked for at the tap: for
    /// rows whose action depends on what the list shows by then, which the
    /// session that made them does not know.
    open func rowToSelect(_ row: QueryRow) -> QueryRow { row }

    // MARK: - Session and scope

    /// The session the list shows now. Setting another one shows its state
    /// at once, when the view is loaded, and follows its changes.
    ///
    /// It takes the place of the current scope's session, whichever scope
    /// that is. An app that is handed the session of another scope keeps it
    /// for `session(for:replacing:)` to return.
    public var session: (any QuerySession)? {
        didSet {
            guard session !== oldValue, isViewLoaded else { return }
            followSession()
            if session != nil {
                readSession()
                rebuildSections()
            }
        }
    }

    /// The scope last selected. Nil stands for the first one: before any
    /// was selected, and until `reloadScopes()` brings other scopes.
    public private(set) var currentScopeID: String?

    /// The scopes the bar shows.
    public private(set) var shownScopes: [QueryScopeDescriptor] = []

    /// Treats the field as active at all times, for a demonstration that
    /// types into it without the user. Set it before the view loads.
    public var isAlwaysActive = false

    // MARK: - State

    /// Whether the field is active, and the query in it without the space
    /// around it; always empty while the field is not active.
    private struct Activity: Equatable {
        var isActive = false
        var query = ""
    }

    /// A section as the table shows it.
    private struct ListSection {
        /// The session's id of the section, or the clipboard's; nil for
        /// history, which has no one section.
        var id: String?
        var title: String
        var rows: [ListRow]
    }

    private enum RowKind {
        case clipboardText
        case pasteButton
        case history
        case found
    }

    private struct ListRow {
        let kind: RowKind
        let row: QueryRow
        /// The history row it was made from, to remove it.
        var record: EntryRow?
    }

    let historyProvider: any QueryHistoryProvider
    let strings: QueryListStrings
    private let clipboard: QueryClipboardPolicy
    /// The moment and the calendar the date headings are counted from,
    /// read each time the history is.
    var now: () -> Date = { Date() }
    var calendar: () -> Calendar = { Calendar.current }
    /// The clipboard's text. From iOS 16 on the system asks the user at each
    /// read.
    var clipboardString: () -> String? = { UIPasteboard.general.string }

    private var activity = Activity()
    private var sections: [ListSection] = []
    private var history: [DateGroup<EntryRow>] = []
    /// The sections last read from the session, which changes to it reach
    /// one by one.
    private var found: [QuerySection] = []
    private var isSettled = true
    private var statusMessage: String?
    /// The clipboard's text, read when the field became active; always nil
    /// where the system asks the user first.
    private var clipboardText: String?
    /// Activating the field, asked for while the list was off screen.
    private var focusOnAppearance: (() -> Void)?

    private var sessionSubscriptions = Set<AnyCancellable>()
    private var historySubscription: AnyCancellable?
    private let events = QueryListEvents()

    // MARK: - Init

    /// - Parameters:
    ///   - history: What was opened from here, and where removals go. The
    ///     list holds it strongly.
    ///   - strings: The list's wording.
    ///   - clipboard: What the list offers of the clipboard.
    public init(
        history: any QueryHistoryProvider,
        strings: QueryListStrings = .english,
        clipboard: QueryClipboardPolicy = QueryClipboardPolicy()
    ) {
        self.historyProvider = history
        self.strings = strings
        self.clipboard = clipboard
        super.init(nibName: nil, bundle: nil)
        events.list = self
    }

    /// Not supported: a list is created in code.
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    // MARK: - Views

    /// Made at its first use, which can come before the view loads.
    private(set) lazy var searchController: UISearchController = {
        let searchController = UISearchController(searchResultsController: nil)
        searchController.searchResultsUpdater = events
        searchController.delegate = events
        searchController.obscuresBackgroundDuringPresentation = false
        let searchBar = searchController.searchBar
        searchBar.placeholder = strings.searchPlaceholder
        // Keys are written with straight quotes and hyphens, which Smart
        // Punctuation would replace while the user types.
        searchBar.searchTextField.smartQuotesType = .no
        searchBar.searchTextField.smartDashesType = .no
        // For the scope bar only; the text arrives through
        // `searchResultsUpdater`.
        searchBar.delegate = events
        shownScopes = scopes
        searchBar.scopeButtonTitles = shownScopes.map(\.title)
        searchBar.selectedScopeButtonIndex = 0
        // The scopes stay in sight while the field is not active, so that
        // they are found: iOS 15 hides the bar by default, and from iOS 16
        // on it would show with the search only.
        searchBar.showsScopeBar = shownScopes.count > 1
        if #available(iOS 16.0, *) {
            searchController.scopeBarActivation = .manual
        }
        return searchController
    }()

    private(set) lazy var tableView: UITableView = {
        let tableView = UITableView(frame: .zero, style: .plain)
        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.delegate = events
        tableView.dataSource = events
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: Self.cellID)
        tableView.keyboardDismissMode = .onDrag
        return tableView
    }()

    private(set) lazy var emptyStateView: EmptyStateView = {
        let emptyStateView = EmptyStateView()
        emptyStateView.translatesAutoresizingMaskIntoConstraints = false
        emptyStateView.isHidden = true
        return emptyStateView
    }()

    private static let cellID = "Cell"

    // MARK: - Lifecycle

    open override func viewDidLoad() {
        super.viewDidLoad()

        navigationItem.largeTitleDisplayMode = .never
        navigationController?.navigationBar.prefersLargeTitles = false
        navigationItem.backButtonDisplayMode = .default
        navigationItem.backButtonTitle = strings.backButton
        navigationItem.searchController = searchController
        navigationItem.hidesSearchBarWhenScrolling = false
        definesPresentationContext = true

        view.backgroundColor = .systemBackground
        view.addSubview(tableView)
        view.addSubview(emptyStateView)
        view.addInteraction(UIDropInteraction(delegate: events))
        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            emptyStateView.topAnchor.constraint(equalTo: view.topAnchor),
            emptyStateView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            emptyStateView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            emptyStateView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        if session == nil, let first = shownScopes.first {
            session = session(for: first.id, replacing: nil)
        } else {
            followSession()
        }
        // A change may be reported before it can be read, so the rows are
        // read a turn later.
        historySubscription = historyProvider.changes
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.loadHistory()
            }
        loadHistory()
        if isAlwaysActive { updateActivity() }
        rebuildSections()
        refreshTitle()
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)

        // The user may have copied something on a screen pushed over the
        // list. Where the row reads the clipboard when tapped, there is
        // nothing to refresh.
        if #unavailable(iOS 16.0), activity.isActive, activity.query.isEmpty {
            refreshClipboard()
            rebuildSections()
        }
    }

    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        let focus = focusOnAppearance
        focusOnAppearance = nil
        focus?()
    }

    // MARK: - Context and scopes

    /// Reads the history of the new context and shows its title. Can be
    /// called before the view loads. The app gives its sessions what they
    /// search itself.
    public func contextDidChange() {
        loadHistory()
        refreshTitle()
    }

    /// Shows the context's symbol and title in the navigation bar.
    public func refreshTitle() {
        guard let context else {
            // The bar button items are the app's, so they stay.
            title = nil
            navigationItem.title = nil
            navigationItem.titleView = nil
            return
        }

        let imageView = UIImageView(image: UIImage(systemName: context.symbol))
        imageView.tintColor = .label
        imageView.contentMode = .scaleAspectFit

        let label = UILabel()
        label.text = context.title
        label.font = .systemFont(ofSize: 17, weight: .semibold)

        let stack = UIStackView(arrangedSubviews: [imageView, label])
        stack.axis = .horizontal
        stack.spacing = 6
        stack.alignment = .center

        navigationItem.title = nil
        navigationItem.titleView = stack
        navigationItem.backButtonTitle = context.title
    }

    /// Reads `scopes` again and shows them, when the view is loaded. The
    /// current scope stays selected wherever it is among them; when it is
    /// gone, the first one is selected. Does nothing when they are the ones
    /// shown: setting a bar's titles again lays it out again, which the user
    /// would see flicker.
    public func reloadScopes() {
        guard isViewLoaded else { return }
        let searchBar = searchController.searchBar
        let scopes = scopes
        guard scopes != shownScopes else { return }
        let current = currentScopeID ?? shownScopes.first?.id
        shownScopes = scopes
        searchBar.scopeButtonTitles = scopes.map(\.title)
        let showsBar = scopes.count > 1
        if searchBar.showsScopeBar != showsBar {
            searchBar.showsScopeBar = showsBar
        }
        guard let current else {
            // When the view loaded there was no scope to ask a session for.
            if session == nil, let first = scopes.first {
                session = session(for: first.id, replacing: nil)
                session?.updateQuery(searchBar.text ?? "")
            }
            return
        }
        currentScopeID = current
        if let index = scopes.firstIndex(where: { $0.id == current }) {
            if searchBar.selectedScopeButtonIndex != index {
                searchBar.selectedScopeButtonIndex = index
            }
        } else if let first = scopes.first {
            selectScope(first.id)
        }
    }

    /// Selects the scope and shows its session.
    ///
    /// The field follows the session, not the other way round: it takes the
    /// query the session holds, so each scope keeps its own.
    ///
    /// - Parameter query: When given, the session searches for it, and the
    ///   rows it had go at once.
    func selectScope(_ id: String, query: String? = nil) {
        guard id != currentScopeID ?? shownScopes.first?.id || query != nil else { return }
        let replaced = session
        currentScopeID = id
        // Selecting a button in code does not call the bar's delegate.
        searchController.searchBar.selectedScopeButtonIndex = shownScopes.firstIndex { $0.id == id } ?? 0
        session = session(for: id, replacing: replaced)

        if let query {
            session?.updateQuery(query)
            dropFound()
            isSettled = false
        }

        // This calls the results updater, which hands the session the query
        // it already holds.
        searchController.searchBar.text = session?.currentQuery

        updateActivity()
        rebuildSections()
    }

    // MARK: - Following the session

    /// Subscribes to the session in place of the one before. Each change is
    /// drawn in a main-queue turn of its own, in the order the session made
    /// them.
    private func followSession() {
        sessionSubscriptions.removeAll()
        guard let session else { return }

        session.sectionUpdates
            .receive(on: DispatchQueue.main)
            .sink { [weak self] section in
                guard let self else { return }
                take(section)
                rebuildSections()
            }
            .store(in: &sessionSubscriptions)
        // The flag and the status line show in the empty state only, so the
        // table stays as it is.
        session.isSettledPublisher
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] isSettled in
                guard let self else { return }
                self.isSettled = isSettled
                updateEmptyState()
            }
            .store(in: &sessionSubscriptions)
        session.statusMessagePublisher
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] message in
                guard let self else { return }
                statusMessage = message
                updateEmptyState()
            }
            .store(in: &sessionSubscriptions)
    }

    /// Reads the session's state as it is now. The subscriptions bring it
    /// only a main-queue turn later, and until then the list would show the
    /// rows of another session.
    private func readSession() {
        guard let session else { return }
        found = session.sections
        isSettled = session.isSettled
        statusMessage = session.statusMessage
    }

    /// Puts one section's new rows in its place. Before the session was
    /// read there are no places yet, and its sections come in order.
    private func take(_ section: QuerySection) {
        if let index = found.firstIndex(where: { $0.id == section.id }) {
            found[index] = section
        } else {
            found.append(section)
        }
    }

    private func dropFound() {
        for index in found.indices {
            found[index].rows = []
        }
    }

    /// Reads the field and the session and draws them at once, for a caller
    /// that measures the rows right after.
    public func syncWithSession() {
        guard session != nil else { return }
        readSession()
        updateActivity()
        rebuildSections()
    }

    // MARK: - Sections

    /// Makes the table's sections from what the list holds and redraws it.
    /// Every change to the rows ends here; the settled flag and the status
    /// line redraw the empty state only.
    public func rebuildSections() {
        if !activity.isActive {
            sections = historySections
        } else if activity.query.isEmpty {
            sections = (clipboardSection.map { [$0] } ?? []) + historySections
        } else {
            sections = visibleSections(of: found).map { section in
                ListSection(id: section.id, title: section.title,
                            rows: section.rows.map { ListRow(kind: .found, row: $0) })
            }
        }
        tableView.reloadData()
        updateEmptyState()
    }

    private var historySections: [ListSection] {
        history.map { group in
            ListSection(title: group.title, rows: group.items.map { record in
                ListRow(kind: .history,
                        row: QueryRow(title: record.listTitle, sourceTitle: record.sourceTitle,
                                      symbol: "clock", action: .open(record.entry, fragment: nil)),
                        record: record)
            })
        }
    }

    /// The id of the clipboard's section, for `frame(ofSection:in:)`.
    public static let clipboardSectionID = "clipboard"

    /// The clipboard row: its text where the list could read it, otherwise
    /// a button that reads it, which is when the system asks the user.
    private var clipboardSection: ListSection? {
        let row: ListRow
        if let text = clipboard.fixedText ?? clipboardText {
            let shown = text.count > 60 ? String(text.prefix(60)) + "\u{2026}" : text
            row = ListRow(kind: .clipboardText,
                          row: QueryRow(title: shown, symbol: "doc.on.clipboard", action: .search(text)))
        } else if #available(iOS 16.0, *) {
            row = ListRow(kind: .pasteButton,
                          row: QueryRow(title: strings.pasteFromClipboard, symbol: "doc.on.clipboard",
                                        action: .search("")))
        } else {
            return nil
        }
        return ListSection(id: Self.clipboardSectionID, title: strings.clipboardHeader, rows: [row])
    }

    private func refreshClipboard() {
        if #available(iOS 16.0, *) {
            // Reading here would ask the user before they touched the row.
            clipboardText = nil
        } else {
            clipboardText = clipboard.offered(clipboardString())
        }
    }

    // MARK: - History

    private func loadHistory() {
        // A source that is not on this device has nothing to open here; its
        // rows show in the whole history only.
        history = DateBucket.groupByDate(
            historyProvider.entries(openedIn: context?.scope).filter(\.isSourceAvailable),
            date: { $0.date },
            title: strings.dateTitle,
            undatedTitle: nil,
            now: now(),
            calendar: calendar()
        )
        rebuildSections()
    }

    // MARK: - Field

    /// Follows the field: whether it is active and what is in it.
    private func updateActivity() {
        var newActivity = Activity()
        if isAlwaysActive || searchController.isActive {
            newActivity.isActive = true
            newActivity.query = (searchController.searchBar.text ?? "").trimmingCharacters(in: .whitespaces)
        }
        guard newActivity != activity else { return }
        activity = newActivity
        rebuildSections()
    }

    /// Puts `text` in the field, which searches for it.
    public func setSearchText(_ text: String) {
        searchController.searchBar.text = text
    }

    /// Activates the field and shows the keyboard, or does so when the list
    /// next appears.
    func focusSearchBar() {
        whenOnScreen { [weak self] in self?.activateField() }
    }

    /// Activates the field, shows the keyboard, and puts `text` in the
    /// field a main-queue turn later, when it is ready to take it. All of
    /// it waits for the list to appear when it is off screen.
    func focusSearchBar(withInitialText text: String) {
        whenOnScreen { [weak self] in
            self?.activateField()
            DispatchQueue.main.async {
                self?.setSearchText(text)
            }
        }
    }

    private func activateField() {
        searchController.isActive = true
        searchController.searchBar.becomeFirstResponder()
    }

    /// A search controller cannot be activated while its bar is in no
    /// window, as right after the list is put back into its column. `focus`
    /// then waits for `viewDidAppear`; of several the last one counts.
    private func whenOnScreen(_ focus: @escaping () -> Void) {
        if viewIfLoaded?.window != nil {
            focusOnAppearance = nil
            focus()
        } else {
            focusOnAppearance = focus
        }
    }

    /// Whether the field has the keyboard.
    var isSearchBarFirstResponder: Bool {
        searchController.searchBar.isFirstResponder
    }

    /// Whether the field is active, with or without the keyboard.
    var isSearchBarActive: Bool {
        searchController.isActive
    }

    /// Whether there is more than space in the field.
    var hasSearchText: Bool {
        !(searchController.searchBar.text ?? "").trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// Deactivates the field.
    func dismissSearchBar() {
        searchController.isActive = false
    }

    /// Gives the keyboard back to a field that is still active, so
    /// `onSearchActivated` is not called again. For a field that is not
    /// active use `focusSearchBar()`.
    func refocusSearchBar() {
        searchController.searchBar.becomeFirstResponder()
    }

    /// Empties the field, deactivates it and clears the session. Used when
    /// another list takes over: an active search cannot move between two
    /// search controllers.
    func resetSearchState() {
        searchController.searchBar.text = nil
        if searchController.isActive {
            searchController.isActive = false
        }
        session?.clearSearch()
        dropFound()
        isSettled = true
        activity = Activity()
        rebuildSections()
    }

    // MARK: - Empty state

    private var noContextState: EmptyStateView.Configuration {
        .compact(icon: noContextSymbol, title: strings.noContext, message: nil)
    }

    private var noHistoryState: EmptyStateView.Configuration {
        .compact(
            icon: "clock",
            title: strings.noHistory(context?.title ?? ""),
            message: strings.noHistoryMessage,
            actionTitle: strings.viewAllHistory,
            actionHandler: { [weak self] in self?.onViewAllHistory?() }
        )
    }

    private func updateEmptyState() {
        let state = emptyState()
        if let state {
            emptyStateView.configure(state)
        }
        emptyStateView.isHidden = state == nil
        tableView.isHidden = state != nil
    }

    // MARK: - Frames

    /// Where the section with the id lies in `coordinateSpace`; nil while
    /// the list does not show it.
    public func frame(ofSection id: String, in coordinateSpace: UIView) -> CGRect? {
        guard let index = sections.firstIndex(where: { $0.id == id }) else { return nil }
        return tableView.convert(tableView.rect(forSection: index), to: coordinateSpace)
    }

    // MARK: - Rows

    /// The row at the place, or nil for one the table still knows from
    /// before a change.
    private func row(at indexPath: IndexPath) -> ListRow? {
        guard indexPath.section < sections.count,
              indexPath.row < sections[indexPath.section].rows.count else { return nil }
        return sections[indexPath.section].rows[indexPath.row]
    }

    /// What a tap on the row opens whatever the list shows.
    private func opening(of row: QueryRow) -> QueryOpening? {
        guard let opened = row.action.opened else { return nil }
        return QueryOpening(entry: opened.entry, title: row.title, sourceTitle: row.sourceTitle ?? "",
                            fragment: opened.fragment)
    }

    private func content(of listRow: ListRow, base: UIListContentConfiguration) -> UIListContentConfiguration {
        var content = base
        let row = listRow.row
        content.text = row.title
        content.image = UIImage(systemName: row.symbol)
        content.imageProperties.tintColor = .secondaryLabel
        content.secondaryTextProperties.color = .secondaryLabel
        switch listRow.kind {
        case .clipboardText:
            content.secondaryText = strings.pasteToSearch
        case .pasteButton:
            content.imageProperties.tintColor = .tintColor
            content.textProperties.color = .tintColor
        case .history:
            // In one source every row would name the same one.
            if context?.scope.sourceID == nil {
                content.secondaryText = row.sourceTitle
            }
        case .found:
            if context?.scope.collectionID != nil {
                content.secondaryText = row.sourceTitle
            }
        }
        return content
    }

    private func select(_ listRow: ListRow) {
        if listRow.kind == .pasteButton {
            if let text = clipboardString()?.trimmingCharacters(in: .whitespacesAndNewlines),
               !text.isEmpty {
                setSearchText(text)
            }
            return
        }
        let row = rowToSelect(listRow.row)
        if let opening = opening(of: row) {
            onOpen?(opening)
        } else if let search = row.action.searched {
            if let scopeID = search.scopeID, shownScopes.contains(where: { $0.id == scopeID }) {
                selectScope(scopeID, query: search.text)
            } else {
                setSearchText(search.text)
            }
        }
    }

    // MARK: - Events

    func numberOfSections() -> Int { sections.count }

    func numberOfRows(inSection section: Int) -> Int {
        section < sections.count ? sections[section].rows.count : 0
    }

    func heading(ofSection section: Int) -> String? {
        section < sections.count ? sections[section].title : nil
    }

    func cell(at indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: Self.cellID, for: indexPath)
        let base = cell.defaultContentConfiguration()
        cell.contentConfiguration = row(at: indexPath).map { content(of: $0, base: base) } ?? base
        return cell
    }

    /// Only history rows can be removed.
    func canRemoveRow(at indexPath: IndexPath) -> Bool {
        row(at: indexPath)?.record != nil
    }

    /// Asks the provider to remove the row; the list follows when the
    /// provider reports the change.
    func removeRow(at indexPath: IndexPath) {
        guard let record = row(at: indexPath)?.record else { return }
        historyProvider.remove(record)
    }

    func selectRow(at indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard let row = row(at: indexPath) else { return }
        select(row)
    }

    func contextMenu(at indexPath: IndexPath) -> UIContextMenuConfiguration? {
        guard let row = row(at: indexPath), let opening = opening(of: row.row) else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            guard let self else { return nil }
            let actions = contextMenuActions(for: opening)
            return actions.isEmpty ? nil : UIMenu(children: actions)
        }
    }

    func fieldDidChange() {
        session?.updateQuery(searchController.searchBar.text ?? "")
        updateActivity()
    }

    func fieldWillActivate() {
        refreshClipboard()
        updateActivity()
        onSearchActivated?()
    }

    func fieldWillDeactivate() {
        clipboardText = nil
        updateActivity()
        onSearchDeactivated?()
    }

    func scopeButtonTapped(at index: Int) {
        guard shownScopes.indices.contains(index) else { return }
        selectScope(shownScopes[index].id)
    }

    func textDropped(_ dropped: String?) {
        guard let text = dropped?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return }
        focusSearchBar(withInitialText: text)
    }
}

extension QueryClipboardPolicy {

    /// `text` without the space around it, or nil when the row is not to
    /// offer it.
    func offered(_ text: String?) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty,
              text.count <= maxCharacters,
              text.components(separatedBy: .whitespaces).filter({ !$0.isEmpty }).count <= maxWords
        else { return nil }
        return text
    }
}
#endif
