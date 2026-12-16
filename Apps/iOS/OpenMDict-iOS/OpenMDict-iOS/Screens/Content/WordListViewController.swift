//
//  WordListViewController.swift
//  OpenMDict-iOS
//
//  Three-state word list (enhanced search UX):
//  - Idle: search bar not active — shows date-grouped lookup history
//  - Active + empty query: search bar focused — shows clipboard + history
//  - Active + query: search bar has text — shows search results (+ suggestions if few)
//
//  All search logic is in the lookup sessions, which give the list sections of rows.
//  History comes from a QueryHistoryProvider over the lookup history. QueryListEvents
//  receives what UIKit reports.
//

import UIKit
import Combine
import OpenMDictKit
import PadReaderCore
import PadReaderUI

class WordListViewController: UIViewController {

    /// Whether the field is active, and the query in it without the space
    /// around it; always empty while the field is not active.
    private struct Activity: Equatable {
        var isActive = false
        var query = ""
    }

    // MARK: - Section Model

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

    // MARK: - State

    /// Whether the list only demonstrates looking up: its field counts as
    /// active, as it cannot be activated inside the tutorial, and its rows
    /// are never covered by an empty state.
    private let isTutorialMode: Bool

    private let historyProvider: any QueryHistoryProvider
    private let strings = QueryListStrings.openMDict
    private let clipboard: QueryClipboardPolicy

    /// - Parameter isTutorialMode: Whether the Lookup Basics tutorial shows
    ///   the list.
    init(isTutorialMode: Bool = false) {
        self.isTutorialMode = isTutorialMode
        historyProvider = isTutorialMode
            ? TutorialLookupHistory()
            : StoreBackedHistoryListProvider(
                history: LookupHistoryService.shared,
                sources: DictMetadataService.shared
            )
        clipboard = QueryClipboardPolicy(
            maxCharacters: 50,
            maxWords: 10,
            fixedText: isTutorialMode ? "ephemeral" : nil
        )
        super.init(nibName: nil, bundle: nil)
        events.list = self
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// The id of the clipboard's section, for `frame(ofSection:in:)`.
    static let clipboardSectionID = "clipboard"

    /// Where the section with the id lies in `coordinateSpace`; nil while
    /// the list does not show it.
    func frame(ofSection id: String, in coordinateSpace: UIView) -> CGRect? {
        guard let index = sections.firstIndex(where: { $0.id == id }) else { return nil }
        return tableView.convert(tableView.rect(forSection: index), to: coordinateSpace)
    }

    /// Returns the frame of the search bar in the specified coordinate space.
    func searchBarFrame(in coordinateSpace: UIView) -> CGRect? {
        guard let searchBar = navigationItem.searchController?.searchBar else { return nil }
        return searchBar.convert(searchBar.bounds, to: coordinateSpace)
    }

    var onWordSelected: ((WordDisplayItem) -> Void)? {
        didSet {
            onOpen = onWordSelected.map { select in { select(WordDisplayItem(opening: $0)) } }
        }
    }

    /// Called with the entry a tap on a found or history row opens.
    private var onOpen: ((QueryOpening) -> Void)?
    var onViewAllHistory: (() -> Void)?
    var onSearchActivated: (() -> Void)?
    var onSearchDeactivated: (() -> Void)?

    /// The session of the current scope, which is the one to read; nil on
    /// the article scope while indexing is incomplete.
    ///
    /// Setting it sets the spelling scope's session. On another scope it
    /// takes over when the user returns to spelling.
    var searchSession: (any LookupSessionProtocol)? {
        get { session as? any LookupSessionProtocol }
        set {
            spellingSession = newValue
            if currentScope == .spelling {
                session = newValue
            }
        }
    }

    /// The session of the spelling scope, set by the shells.
    private var spellingSession: (any LookupSessionProtocol)?

    /// Made when the semantic scope is first selected, then kept, so the
    /// scope keeps its query and rows.
    private var semanticSession: SemanticLookupSession?

    /// Made when the article scope is first selected, or stays selected,
    /// with every enabled dictionary indexed. Then kept like
    /// `semanticSession`.
    private var articleSession: ArticleLookupSession?

    /// The session the list shows now. Setting another one shows its state
    /// at once, when the view is loaded, and follows its changes.
    var session: (any QuerySession)? {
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
    private(set) var currentScopeID: String?

    private var currentScope: SearchScope {
        currentScopeID.flatMap(SearchScope.init) ?? .spelling
    }

    /// The scopes the bar shows.
    private(set) var shownScopes: [QueryScopeDescriptor] = []

    /// What the sidebar picked, set only by `loadWords(for:)`, which every
    /// change of group or dictionary goes through.
    ///
    /// Not read from the session: there is none on the article scope while
    /// indexing is incomplete, and one just made has no context until
    /// `loadWords(for:)` gives it one. The scopes depend on the context, so
    /// reading it there would change the scope bar under the user.
    private var resolvedContext: SearchContext = .none

    /// What is searched now; nil while nothing is chosen. Read at each use,
    /// so a renamed group or dictionary never shows an old name.
    private var context: QueryListContext? {
        QueryListContext(resolvedContext)
    }

    private var cancellables = Set<AnyCancellable>()
    private var sessionSubscriptions = Set<AnyCancellable>()
    private var historySubscription: AnyCancellable?
    private let events = QueryListEvents()

    private var activity = Activity()
    private var sections: [ListSection] = []

    /// The sections last read from the session, which changes to it reach
    /// one by one.
    private var found: [QuerySection] = []

    private var isSettled = true
    private var statusMessage: String?

    private var history: [DateGroup<EntryRow>] = []
    /// The moment and the calendar the date headings are counted from,
    /// read each time the history is.
    var now: () -> Date = { Date() }
    var calendar: () -> Calendar = { Calendar.current }

    /// The clipboard's text, read when the field became active; always nil
    /// where the system asks the user first.
    private var clipboardText: String?

    // MARK: - UI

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

    /// The scopes of the search bar, by the ids of their descriptors. The
    /// list starts on spelling at every launch: the first context is set
    /// before the view loads, when only the spelling session exists.
    enum SearchScope: String {
        case spelling
        case semantic
        case article
    }

    /// Spelling and Semantic, then Article while article search is on and
    /// the context has a dictionary the user has not disabled for it.
    /// Without one the scope could never find anything.
    var scopes: [QueryScopeDescriptor] {
        var scopes = [
            QueryScopeDescriptor(id: SearchScope.spelling.rawValue, title: L10n.WordList.searchScopeSpelling),
            QueryScopeDescriptor(id: SearchScope.semantic.rawValue, title: L10n.WordList.searchScopeSemantic),
        ]
        if articleScopeAvailable() {
            scopes.append(QueryScopeDescriptor(id: SearchScope.article.rawValue, title: L10n.WordList.searchScopeArticle))
        }
        return scopes
    }

    /// Whether article search is on and the context has at least one
    /// dictionary the user has not disabled for it.
    private func articleScopeAvailable() -> Bool {
        guard UserDefaults.standard.articleSearchEnabled else { return false }
        let service = ArticleIndexService.shared
        return contextDictIds().contains { !service.snapshot(for: $0).userExcluded }
    }

    /// Whether article search can run: it is on, and every dictionary of
    /// the context the user has not disabled for it is indexed, at least
    /// one. A disabled one may be left half indexed.
    private func articleScopeFullyIndexed() -> Bool {
        guard UserDefaults.standard.articleSearchEnabled else { return false }
        let service = ArticleIndexService.shared
        let enabled = contextDictIds().filter { !service.snapshot(for: $0).userExcluded }
        guard !enabled.isEmpty else { return false }
        return enabled.allSatisfy { service.snapshot(for: $0).state == .indexed }
    }

    private func contextDictIds() -> [String] {
        switch resolvedContext {
        case .group(let g): return g.dictionaryIds
        case .dictionary(let d): return [d.id]
        case .none: return []
        }
    }

    /// Nonisolated, with a hop to the main actor: the notification center
    /// calls it on whatever thread posts, and a main-actor selector called
    /// off the main thread traps.
    @objc nonisolated private func articleSearchToggleDidChange() {
        Task { @MainActor [weak self] in
            self?.refreshScopes()
        }
    }

    private func articleIndexDidChange() {
        refreshScopes()
        guard currentScope == .article else { return }
        // The last dictionary was indexed while the user was on the scope,
        // so no change of scope brings its session.
        if articleScopeFullyIndexed(), articleSession == nil {
            session = makeArticleSession(query: navigationItem.searchController?.searchBar.text ?? "")
        }
        rebuildSections()
    }

    private func refreshScopes() {
        let offered = scopes
        if offered != shownScopes {
            debugLog("WordListVC.applyScopeBarRefresh: \(shownScopes.count)→\(offered.count) scopes (ctxDicts=\(contextDictIds().count), master=\(UserDefaults.standard.articleSearchEnabled), scope=\(currentScope))")
        }
        reloadScopes()
    }

    /// Reads `scopes` again and shows them, when the view is loaded. The
    /// current scope stays selected wherever it is among them; when it is
    /// gone, the first one is selected. Does nothing when they are the ones
    /// shown: setting a bar's titles again lays it out again, which the user
    /// would see flicker.
    func reloadScopes() {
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
        guard let current else { return }
        currentScopeID = current
        if let index = scopes.firstIndex(where: { $0.id == current }) {
            if searchBar.selectedScopeButtonIndex != index {
                searchBar.selectedScopeButtonIndex = index
            }
        } else if let first = scopes.first {
            selectScope(first.id)
        }
    }

    private(set) lazy var tableView: UITableView = {
        let tableView = UITableView(frame: .zero, style: .plain)
        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.delegate = events
        tableView.dataSource = events
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: Self.cellID)
        tableView.keyboardDismissMode = .onDrag
        return tableView
    }()

    // MARK: Empty State View

    private(set) lazy var emptyStateView: EmptyStateView = {
        let emptyStateView = EmptyStateView()
        emptyStateView.translatesAutoresizingMaskIntoConstraints = false
        emptyStateView.isHidden = true
        return emptyStateView
    }()

    private static let cellID = "Cell"

    // MARK: - Lifecycle

    override func viewDidLoad() {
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

        followSession()
        // A change may be reported before it can be read, so the rows are
        // read a turn later.
        historySubscription = historyProvider.changes
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.loadHistory()
            }
        loadHistory()
        if isTutorialMode { updateActivity() }
        rebuildSections()
        refreshTitle()

        // The master toggle's own notification, not
        // `UserDefaults.didChangeNotification`: the system writes a flurry
        // of unrelated defaults whenever a search field becomes first
        // responder.
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(articleSearchToggleDidChange),
            name: .articleSearchMasterToggleDidChange,
            object: nil
        )
        // Ticks when a dictionary is enabled or disabled for article
        // search, and with every step of indexing.
        ArticleIndexService.shared.$revision
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.articleIndexDidChange()
            }
            .store(in: &cancellables)
        // A group or dictionary was renamed here or on another device.
        DictionaryService.shared.$displayNameRevision
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.refreshTitle()
            }
            .store(in: &cancellables)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)

        // The user may have copied something on a screen pushed over the
        // list. Where the row reads the clipboard when tapped, there is
        // nothing to refresh.
        if #unavailable(iOS 16.0), activity.isActive, activity.query.isEmpty {
            refreshClipboard()
            rebuildSections()
        }
    }

    // MARK: - Display State Management

    private func updateActivity() {
        var newActivity = Activity()
        if isTutorialMode || searchController.isActive {
            newActivity.isActive = true
            newActivity.query = (searchController.searchBar.text ?? "").trimmingCharacters(in: .whitespaces)
        }
        guard newActivity != activity else { return }
        activity = newActivity
        rebuildSections()
    }

    // MARK: - Section Assembly

    /// Rebuild `sections` from backing stores and reload the table view.
    /// This is the terminal convergence point for all reactive signals.
    private func rebuildSections() {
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
                        row: QueryRow(title: record.title ?? record.entry.key, sourceTitle: record.sourceTitle,
                                      symbol: "clock", action: .open(record.entry, fragment: nil)),
                        record: record)
            })
        }
    }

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

    /// The sections to show while there is a query: those of `found`, the
    /// sections last read from the session, that have rows.
    ///
    /// The article scope can be without a session after indexing has
    /// finished: the list then still holds what another scope found. It
    /// shows the first section of that as search results.
    private func visibleSections(of found: [QuerySection]) -> [QuerySection] {
        guard currentScope == .article, session == nil else { return found.filter { !$0.rows.isEmpty } }
        guard let rows = found.first?.rows, !rows.isEmpty else { return [] }
        return [.searchResults(rows.map(WordDisplayItem.init(row:)))]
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

    // MARK: - History Data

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

    // MARK: - Clipboard

    private func refreshClipboard() {
        if #available(iOS 16.0, *) {
            // Reading here would ask the user before they touched the row.
            clipboardText = nil
        } else {
            clipboardText = clipboard.offered(UIPasteboard.general.string)
        }
    }

    /// Reads the field and the session and draws them at once, for a caller
    /// that measures the rows right after.
    func syncWithSession() {
        guard session != nil else { return }
        readSession()
        updateActivity()
        rebuildSections()
    }

    /// Puts `text` in the field, which searches for it.
    func setSearchText(_ text: String) {
        searchController.searchBar.text = text
    }

    // MARK: - Context Setting (called by MainSplitVC)

    func loadWords(for group: MDicts) {
        load(.group(group))
    }

    func loadWords(for dict: MDict) {
        load(.dictionary(dict))
    }

    /// Hands the context to every session, not only the current one: each
    /// scope has to search the new context when the user returns to it.
    private func load(_ context: SearchContext) {
        spellingSession?.setContext(context)
        semanticSession?.setContext(context)
        articleSession?.setContext(context)
        resolvedContext = context
        contextDidChange()
        // The new context may have no dictionary enabled for article
        // search, or the first one.
        if isViewLoaded { refreshScopes() }
    }

    /// Reads the history of the new context and shows its title. Can be
    /// called before the view loads.
    func contextDidChange() {
        loadHistory()
        refreshTitle()
    }

    /// Activates the field and shows the keyboard.
    func focusSearchBar() {
        searchController.isActive = true
        searchController.searchBar.becomeFirstResponder()
    }

    /// Activates the field, shows the keyboard, and puts `text` in the
    /// field a main-queue turn later, when it is ready to take it.
    func focusSearchBar(withInitialText text: String) {
        focusSearchBar()
        DispatchQueue.main.async { [weak self] in
            self?.setSearchText(text)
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

    // MARK: - UI Updates

    /// What to show in place of the rows, or nil to show the rows.
    private func emptyState() -> EmptyStateView.Configuration? {
        // In tutorial mode, never show empty state — the mock session drives content
        if isTutorialMode { return nil }
        // Until every enabled dictionary is indexed there is nothing to
        // search, whatever is in the field.
        if currentScope == .article && !articleScopeFullyIndexed() {
            return .compact(
                icon: "text.magnifyingglass",
                title: L10n.WordList.articleScopeComingSoonTitle,
                message: L10n.WordList.articleScopeComingSoonMessage
            )
        }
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

    private var noContextState: EmptyStateView.Configuration {
        .compact(icon: "text.book.closed", title: strings.noContext, message: nil)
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

    /// Shows the context's symbol and title in the navigation bar.
    func refreshTitle() {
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
            if let text = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines),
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

    /// A word without a dictionary that is sent to the spelling scope
    /// belongs there in a group only: in a dictionary it opens there, and
    /// without a context it goes into the field.
    func rowToSelect(_ row: QueryRow) -> QueryRow {
        guard let search = row.action.searched, search.scopeID != nil else { return row }
        guard let context else {
            return QueryRow(title: row.title, symbol: row.symbol, action: .search(search.text))
        }
        guard let dictID = context.scope.sourceID else { return row }
        return QueryRow(title: row.title, sourceTitle: context.title, symbol: row.symbol,
                        action: .open(EntryReference(sourceID: dictID, key: search.text), fragment: nil))
    }

    /// The actions of the context menu of a row that opens `opening`, asked
    /// for when the menu opens.
    func contextMenuActions(for opening: QueryOpening) -> [UIAction] {
        let word = WordDisplayItem(opening: opening)

        // Create article - try to load if dictionary is ready
        var article = ArticleDisplayItem(
            word: word.word,
            dictId: word.dictId,
            dictName: word.dictName,
            contentState: .pending
        )
        if let dict = DictionaryService.shared.dict(id: word.dictId), let entry = dict.lookup(word.word) {
            article.contentState = .loaded(html: entry.article.html, css: nil)
        }

        var actions: [UIAction] = [
            UIAction(title: L10n.Articles.open, image: UIImage(systemName: "doc.text")) { _ in
                self.onWordSelected?(word)
            },
        ]
        if UIApplication.shared.supportsMultipleScenes {
            actions.append(UIAction(title: L10n.Articles.openInNewWindow, image: UIImage(systemName: "square.split.2x1")) { [weak self] _ in
                let session = self?.view.window?.windowScene?.session
                SceneDelegate.openNewWindow(for: article, sourceSession: session)
            })
        }
        return actions
    }

    // MARK: - Choosing a scope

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

    /// The session that searches in the scope `scopeID`, asked for each
    /// time the scope is selected. A new one takes its query from `current`,
    /// the session of the scope that was selected.
    func session(for scopeID: String, replacing current: (any QuerySession)?) -> (any QuerySession)? {
        switch SearchScope(rawValue: scopeID) {
        case .spelling, nil:
            return spellingSession
        case .semantic:
            if semanticSession == nil {
                let new = SemanticLookupSession()
                if let current = current as? any LookupSessionProtocol {
                    new.setContext(current.currentContext)
                    new.updateQuery(current.currentQuery)
                }
                semanticSession = new
            }
            return semanticSession
        case .article:
            // Nothing to search until then; `emptyState()` says so.
            guard articleScopeFullyIndexed() else { return nil }
            return articleSession ?? makeArticleSession(query: current?.currentQuery ?? "")
        }
    }

    private func makeArticleSession(query: String) -> ArticleLookupSession {
        let new = ArticleLookupSession()
        new.setContext(resolvedContext)
        new.updateQuery(query)
        articleSession = new
        return new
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

nonisolated extension QueryClipboardPolicy {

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
