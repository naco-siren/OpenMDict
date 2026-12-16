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
//  History comes from a QueryHistoryProvider over the lookup history.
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

    /// When true, search controller activation is not required for display state
    /// transitions. Used in tutorial mode where WordListVC is embedded as a child
    /// and UISearchController cannot be naturally activated.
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

    /// Per-scene active search session — the one currently driving table results.
    /// Externally (MainSplitVC / CompactTabBarController), this is the spelling
    /// session being injected. Internally, it's whichever scope is currently
    /// selected (SpellingLookupSession for `.spelling`, lazy SemanticLookupSession
    /// for `.semantic`).
    ///
    /// The setter treats external assignment as "this is the spelling session":
    /// it always updates `spellingSession`, and only re-routes the active session
    /// + subscriptions if the user is currently on the spelling scope. If they're
    /// on semantic, the new spelling session sits in the wings and takes over
    /// the next time scope flips back to spelling.
    var searchSession: (any LookupSessionProtocol)? {
        get { activeSession }
        set {
            spellingSession = newValue
            if currentScope == .spelling {
                setActiveSession(newValue)
            }
        }
    }

    /// Parent-injected spelling-scope session. Held strongly so we can swap
    /// back to it when the user flips out of semantic scope.
    private var spellingSession: (any LookupSessionProtocol)?

    /// Created lazily on first flip into `.semantic` scope. Reused across
    /// scope toggles so its query / context state survives.
    private var semanticSession: SemanticLookupSession?

    /// Created lazily on first flip into `.article` scope *when the enabled
    /// dicts are fully indexed* (a queryable sidecar exists). Drives real
    /// article-content search via `ArticleSearchService`. Stays nil while
    /// indexing is incomplete — the scope shows "coming soon" then. Reused
    /// across scope toggles so its query / context survives.
    private var articleSession: ArticleLookupSession?

    /// The session actually backing the publishers right now. Switches between
    /// `spellingSession` and `semanticSession` as the user toggles scope.
    private var activeSession: (any LookupSessionProtocol)?

    /// Currently selected scope. Always starts on `.spelling` per cold launch;
    /// see `SearchScope` doc for the rationale.
    private var currentScope: SearchScope = .spelling

    /// Stable snapshot of the current search context, updated *only* by
    /// `loadWords(for:)`. This is the single source of truth for
    /// `.article` scope eligibility — deliberately NOT read from
    /// `activeSession` / `searchSession`, because:
    ///
    ///   * `activeSession` becomes `nil` while on the `.article` scope
    ///     (see `setScope(.article)` → `setActiveSession(nil)`), which
    ///     would make the scope-eligibility check feed back on itself and
    ///     flip the scope bar out from under the user.
    ///   * at injection time the freshly-created session's context is
    ///     `.none` until `loadWords` lands, so reading it during lazy
    ///     `searchController` init / `viewDidLoad` gives a different
    ///     answer than reading it after `loadWords` — that mismatch was
    ///     the "3 buttons until you tap, then 2" flicker.
    ///
    /// `loadWords` always fires for both group and single-dict context
    /// changes (sidebar selection, setup completion, scene restore), so
    /// this stays in lock-step with what the user is actually browsing.
    private var resolvedContext: SearchContext = .none

    /// What is searched now; nil while nothing is chosen. Read at each use,
    /// so a renamed group or dictionary never shows an old name.
    private var context: QueryListContext? {
        QueryListContext(resolvedContext)
    }

    /// Swap the active session and rewire subscriptions. Idempotent if the
    /// session reference hasn't changed.
    private func setActiveSession(_ session: (any LookupSessionProtocol)?) {
        let old = activeSession
        activeSession = session
        guard session !== old, isViewLoaded else { return }
        resubscribeToSearchSession()
    }

    private var cancellables = Set<AnyCancellable>()
    /// Subscriptions tied to the current `searchSession`.  Separated from
    /// `cancellables` so they can be torn down when the session is replaced.
    private var searchCancellables = Set<AnyCancellable>()

    private var activity = Activity()
    private var sections: [ListSection] = []

    /// The sections last read from the session, which changes to it reach
    /// one by one.
    private var found: [QuerySection] = []

    /// Whether the full search pipeline has settled for the current query.
    /// When false + query non-empty + all results empty → show "Searching…" instead of "No results".
    private var isSettled: Bool = true

    /// Dynamic status line shown beneath the "查询中" title in the searching
    /// empty state. Set by SemanticLookupSession's progress callback as it
    /// transitions through preloading / computing / spelling-fallback phases.
    /// Nil in spelling scope (its pipeline is fast enough that phase detail
    /// isn't useful) and after the pipeline settles.
    private var statusMessage: String?

    /// The history of the context, grouped by date
    private var history: [DateGroup<EntryRow>] = []

    /// Clipboard text read once when search becomes active
    private var clipboardText: String?

    // MARK: - UI

    private lazy var searchController: UISearchController = {
        let sc = UISearchController(searchResultsController: nil)
        sc.searchResultsUpdater = self
        sc.delegate = self
        sc.obscuresBackgroundDuringPresentation = false
        sc.searchBar.placeholder = strings.searchPlaceholder
        // Dictionary keys use straight quotes and hyphens; Smart Punctuation
        // would turn "o'clock" into "o’clock" (the lookup also falls back to
        // the other apostrophe, but prefix search reads better without it).
        sc.searchBar.searchTextField.smartQuotesType = .no
        sc.searchBar.searchTextField.smartDashesType = .no
        // M15: scope bar swaps between spelling and semantic
        // (NLEmbedding) search. We own searchBar.delegate to receive scope
        // changes — UISearchController still handles text via searchResultsUpdater.
        sc.searchBar.delegate = self
        sc.searchBar.scopeButtonTitles = currentScopeTitles()
        sc.searchBar.selectedScopeButtonIndex = SearchScope.spelling.rawValue
        // Force scope bar visible at all times — on iOS 15 the default is
        // hidden (showsScopeBar = false); on iOS 16+ `automaticallyShowsScopeBar`
        // only reveals it once search is active. We want users to discover
        // the spelling↔semantic toggle without having to focus the field first,
        // so we set scopeBarActivation = .manual and pin showsScopeBar = true.
        sc.searchBar.showsScopeBar = true
        if #available(iOS 16.0, *) {
            sc.scopeBarActivation = .manual
        }
        return sc
    }()

    /// Search-bar scope segmented control. Index 0 = spelling (default),
    /// index 1 = semantic.
    ///
    /// **Not persisted across launches** — every cold start begins on `.spelling`
    /// scope. This is the canonical "neutral" state the rest of the app's
    /// initial-selection logic (default-group auto-pick, sidebar highlight,
    /// title view) is wired up against. Persisting scope across launches
    /// previously caused a subtle bug: on a launch where persisted scope was
    /// `.semantic`, the parent VC's initial `setContext(group: defaultGroup)`
    /// call would route through an `activeSession` that was nil until
    /// viewDidLoad finished lazily materializing the semantic session,
    /// silently dropping the context.
    ///
    /// Scope still survives within a session — toggling has effect — but the
    /// next cold start always lands back on spelling.
    fileprivate enum SearchScope: Int {
        case spelling = 0
        case semantic = 1
        /// Added by M15 article-search; only appears in the scope bar
        /// when the user has flipped on `articleSearchEnabled`. Tapping
        /// it today surfaces a "coming soon" empty state — the
        /// query-time consumer for the embedding sidecars is still on
        /// the Phase 3.5 follow-up list. Once that ships the scope's
        /// activeSession will be a real article-content session.
        case article = 2
    }

    /// The spelling scope, for a row that sends its text there.
    static let spellingScopeID = "spelling"

    /// Build the `scopeButtonTitles` array for the current toggle state +
    /// current search context. The `.article` scope is added iff:
    ///
    ///   1. the master toggle `articleSearchEnabled` is on, AND
    ///   2. the current context (group or single dict) contains at least
    ///      one dictionary the user has NOT moved into the Disabled
    ///      section of the Article-Search Indexing overview.
    ///
    /// Rule (2) is the contract from the overview VC: dicts in the
    /// Disabled section are explicitly opted out of article search, so
    /// surfacing an article scope that would silently ignore them (or
    /// worse, return zero matches and look broken) violates user intent.
    /// When all dicts in the context are disabled — common case being
    /// the user is browsing a single-dict context they just disabled —
    /// the scope bar drops back to the spelling/semantic pair.
    ///
    /// Safe to call from the lazy `searchController` initializer: when
    /// `searchSession` is still nil, `contextDictIds()` returns `[]`,
    /// `articleScopeAvailable()` returns false, and we land on the
    /// two-button bar — which is exactly the cold-launch state before
    /// `MainSplitVC` injects a session anyway.
    private func currentScopeTitles() -> [String] {
        var titles = [
            L10n.WordList.searchScopeSpelling,
            L10n.WordList.searchScopeSemantic,
        ]
        if articleScopeAvailable() {
            titles.append(L10n.WordList.searchScopeArticle)
        }
        return titles
    }

    /// True iff the master toggle is on AND the current context contains
    /// at least one non-`userExcluded` dict. See `currentScopeTitles()`
    /// docstring for the rationale.
    private func articleScopeAvailable() -> Bool {
        guard UserDefaults.standard.articleSearchEnabled else { return false }
        let dictIds = contextDictIds()
        guard !dictIds.isEmpty else { return false }
        let service = ArticleIndexService.shared
        return dictIds.contains { !service.snapshot(for: $0).userExcluded }
    }

    /// True when the article-content index is *fully built* for the current
    /// context: master toggle on, at least one enabled (non-excluded) dict
    /// in context, and EVERY such enabled dict has finished indexing.
    ///
    /// This is what distinguishes the article scope's two empty states:
    ///   - `false` → "coming soon" placeholder (still indexing, or the
    ///     enabled set is mid-build). The query path isn't usable yet.
    ///   - `true`  → behave exactly like the semantic scope's empty state:
    ///     show lookup history (or the no-history view), plus the clipboard
    ///     row when the search bar is active.
    ///
    /// **Disabled dicts don't count.** A context can hold dicts the user
    /// parked in the overview's Disabled section (e.g. a half-finished
    /// WordNet); those are filtered out, so a single fully-indexed enabled
    /// dict (Bible) is enough to flip this true even while a disabled dict
    /// would still read `.indexing`.
    private func articleScopeFullyIndexed() -> Bool {
        guard UserDefaults.standard.articleSearchEnabled else { return false }
        let service = ArticleIndexService.shared
        let enabled = contextDictIds().filter { !service.snapshot(for: $0).userExcluded }
        guard !enabled.isEmpty else { return false }
        return enabled.allSatisfy { service.snapshot(for: $0).state == .indexed }
    }

    /// Extract the dictionary id set from `resolvedContext` (the stable
    /// cache, NOT `activeSession`). `.group` → that group's
    /// `dictionaryIds` order; `.dictionary` → a single-element list;
    /// `.none` → empty (pre-`loadWords` / no-context).
    private func contextDictIds() -> [String] {
        switch resolvedContext {
        case .group(let g): return g.dictionaryIds
        case .dictionary(let d): return [d.id]
        case .none: return []
        }
    }

    /// Reapply scope button titles + clamp the selected scope if the
    /// article-search toggle just flipped off while the user was sitting
    /// on `.article`. Called from a UserDefaults `didChange` observer.
    ///
    /// **`nonisolated` is mandatory.** `UserDefaults.didChangeNotification`
    /// is NOT promised to fire on the main thread — iCloud's cloudd XPC
    /// callbacks land on `com.apple.NSXPCConnection.m-user.com.apple.cloudd`
    /// (a private serial queue), and when `NSUbiquitousKeyValueStore` or
    /// the CloudKit status probe touches a mirrored default it re-posts
    /// the notification straight from that queue. With `-default-isolation=MainActor`
    /// any `@objc` selector on a `@MainActor`-isolated VC inherits MainActor
    /// isolation, so Swift 6 traps in `swift_task_checkIsolatedSwift` →
    /// `dispatch_assert_queue_fail` the first time NotificationCenter calls
    /// us off-main. We hop onto MainActor explicitly via a Task so the body
    /// itself can stay isolated.
    @objc nonisolated private func refreshScopeBar() {
        Task { @MainActor [weak self] in
            self?.applyScopeBarRefresh()
        }
    }

    private func applyScopeBarRefresh() {
        let titles = currentScopeTitles()
        let current = searchController.searchBar.scopeButtonTitles ?? []
        // Idempotent: bail if nothing changed. This is what keeps the bar
        // from churning when an unrelated trigger fires (the per-dict
        // `$revision` tick re-runs this on every indexing-progress update,
        // for instance). Without this guard, re-assigning identical titles
        // can make UIKit re-lay-out the scope bar mid-interaction — the
        // visible "flicker" this guard prevents.
        guard titles != current else { return }
        debugLog("WordListVC.applyScopeBarRefresh: \(current.count)→\(titles.count) scopes (ctxDicts=\(contextDictIds().count), master=\(UserDefaults.standard.articleSearchEnabled), scope=\(currentScope))")
        searchController.searchBar.scopeButtonTitles = titles
        let articleAvailable = (titles.count == 3)
        // Snap selection back to spelling if article scope vanished from
        // under the user — covers all of: master toggle off, current
        // context's dicts all moved to Disabled section, or context
        // changed to one with no enabled dicts.
        if !articleAvailable && currentScope == .article {
            setScope(.spelling)
        } else if currentScope == .article {
            updateEmptyState()
        }
    }

    private lazy var tableView: UITableView = {
        let tv = UITableView(frame: .zero, style: .plain)
        tv.translatesAutoresizingMaskIntoConstraints = false
        tv.delegate = self
        tv.dataSource = self
        tv.register(UITableViewCell.self, forCellReuseIdentifier: "Cell")
        tv.keyboardDismissMode = .onDrag
        return tv
    }()

    // MARK: Empty State View

    /// Single `EmptyStateView` for all states (no-selection, searching,
    /// no-results, no-history-with-CTA). The `configureEmptyState(...)`
    /// + `configureSearchingState(...)` helpers below build a fresh
    /// Configuration each time and call `configure(_:)` — the view
    /// itself handles spinner / message / button visibility based on
    /// the configuration. Replaces the previous 7-property DIY stack.
    private lazy var emptyStateView: EmptyStateView = {
        let v = EmptyStateView()
        v.translatesAutoresizingMaskIntoConstraints = false
        v.isHidden = true
        return v
    }()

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
        view.addInteraction(UIDropInteraction(delegate: self))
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

        // Scope always starts on `.spelling` on cold launch (see SearchScope
        // docs), so `spellingSession` is the active session and the parent's
        // `setContext(group:)` from `applyInitialSelection` has already
        // landed on it. Subscribe straight to that.

        subscribeToSections()
        subscribeToSearchSettled()
        subscribeToHistoryChanges()
        // M15: the article-search master toggle lives in
        // UserDefaults.standard.articleSearchEnabled. Watch for changes
        // so the scope bar gains/loses its third button (`Article`) live
        // — including when the user flipped it inside the overview VC
        // and came back via the back button.
        //
        // **Deliberately a narrow, app-private notification, NOT
        // `UserDefaults.didChangeNotification`.** The latter fires on
        // *every* defaults write app-wide — and the system writes a
        // flurry of unrelated keys (keyboard state, dictation, recent
        // emoji) the instant a search field becomes first responder.
        // Subscribing to it made tapping the search bar re-run the scope
        // computation dozens of times, which (combined with the old
        // activeSession-based context read) produced the "3 scopes until
        // you tap, then 2" flicker. `setMasterEnabled` is the sole writer
        // of `articleSearchEnabled` and posts this exact notification.
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(refreshScopeBar),
            name: .articleSearchMasterToggleDidChange,
            object: nil
        )
        // M15: also re-run scope eligibility when the user flips
        // per-dict Enabled/Disabled membership in the article-search
        // overview. `revision` ticks on every `upsert`/`setState`/
        // `setUserExcluded` in ArticleIndexService, so this catches the
        // case where the current context's only remaining enabled dict
        // got moved to Disabled while WordListVC is on screen. The
        // idempotent guard in `applyScopeBarRefresh` absorbs the noisy
        // ticks (indexing progress bumps `revision` too).
        ArticleIndexService.shared.$revision
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.applyScopeBarRefresh()
                // Indexing-progress ticks can flip the article scope from
                // "coming soon" to live search — the moment the last enabled
                // dict finishes, `articleScopeFullyIndexed()` turns true. If
                // the user is already sitting on the article scope when that
                // happens there's no scope flip to bring the session online,
                // so do it here (mirrors setScope(.article)). Then re-render.
                if self.currentScope == .article {
                    if self.articleScopeFullyIndexed(), self.articleSession == nil {
                        let new = ArticleLookupSession()
                        new.setContext(self.resolvedContext)
                        new.updateQuery(self.searchController.searchBar.text ?? "")
                        self.articleSession = new
                        self.setActiveSession(new)
                    }
                    self.rebuildSections()
                }
            }
            .store(in: &cancellables)
        loadHistory()
        if isTutorialMode { updateActivity() }
        rebuildSections()
        refreshTitle()
    }

    deinit {
        // NotificationCenter observer self-cleanup; explicit for clarity
        // and to silence Swift 6 strict warnings about retained closures.
        NotificationCenter.default.removeObserver(self)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)

        // Refresh clipboard when returning from a pushed VC (e.g. article detail)
        // so it picks up text the user may have copied in the WebView.
        // iOS 16+: always shows placeholder, no refresh needed.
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
        guard currentScope == .article, activeSession == nil else { return found.filter { !$0.rows.isEmpty } }
        guard let rows = found.first?.rows, !rows.isEmpty else { return [] }
        return [.searchResults(rows.map(WordDisplayItem.init(row:)))]
    }

    // MARK: - Reactive Binding

    /// Cancel existing search subscriptions and re-subscribe to the new active
    /// session. Then synchronously pull the new session's current state into
    /// the VC's local arrays — the publisher sinks above will deliver the
    /// initial @Published values asynchronously (next runloop tick) and we
    /// don't want a brief flicker of stale prior-session state in between.
    private func resubscribeToSearchSession() {
        searchCancellables.removeAll()
        subscribeToSections()
        subscribeToSearchSettled()
        subscribeToStatusMessage()
        snapshotActiveSessionState()
    }

    /// Synchronously mirror the active session's published state into the
    /// VC's local arrays. Used right after swapping `activeSession` to
    /// avoid a one-runloop-tick gap during which the table would still
    /// reflect the previous session's contents. Idempotent — the publisher
    /// sinks will overwrite with the same values on the next tick.
    private func snapshotActiveSessionState() {
        guard let s = activeSession else { return }
        found = s.sections
        isSettled = s.isSettled
        statusMessage   = s.statusMessage
        rebuildSections()
        updateEmptyState()
    }

    /// Clear search bar and reset to idle state.  Called during compact ↔ regular
    /// layout transitions — transferring mid-search state across UISearchControllers
    /// is unreliable (activation requires view hierarchy), so we simply reset.
    func resetSearchState() {
        searchController.searchBar.text = nil
        if searchController.isActive {
            searchController.isActive = false
        }
        searchSession?.clearSearch()
        dropFound()
        isSettled = true
        activity = Activity()
        rebuildSections()
    }

    /// Each section the session sets is drawn in a main-queue turn of its
    /// own, in the order the session set them.
    private func subscribeToSections() {
        searchSession?.sectionUpdates
            .receive(on: DispatchQueue.main)
            .sink { [weak self] section in
                guard let self else { return }
                self.take(section)
                self.rebuildSections()
            }
            .store(in: &searchCancellables)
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

    private func subscribeToSearchSettled() {
        searchSession?.isSettledPublisher
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] settled in
                guard let self else { return }
                self.isSettled = settled
                // Only update overlay — no need to rebuild table data
                self.updateEmptyState()
            }
            .store(in: &searchCancellables)
    }

    /// Subscribe to the active session's optional phase-status stream.
    /// SpellingLookupSession returns nil (per the protocol's default impl)
    /// so the search bar's empty state stays generic for it. SemanticLookup
    /// Session emits per-dict "Loading X…" during preload, then "Computing
    /// matches…", then "Checking spelling…" if the fuzzy fallback fires.
    private func subscribeToStatusMessage() {
        searchSession?.statusMessagePublisher
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] msg in
                guard let self else { return }
                self.statusMessage = msg
                // Only the empty-state overlay reads statusMessage — no need
                // to rebuild table sections.
                self.updateEmptyState()
            }
            .store(in: &searchCancellables)
    }

    private func subscribeToHistoryChanges() {
        // A change may be reported before it can be read, so the rows are
        // read a turn later.
        historyProvider.changes
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.loadHistory()
            }
            .store(in: &cancellables)

        // React to group/dict display name changes (local rename or iCloud sync)
        DictionaryService.shared.$displayNameRevision
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.refreshTitle()
            }
            .store(in: &cancellables)
    }

    // MARK: - History Data

    private func loadHistory() {
        // A dictionary that is not on this device has nothing to open here;
        // its rows show in the whole history only.
        history = DateBucket.groupByDate(
            historyProvider.entries(openedIn: context?.scope).filter(\.isSourceAvailable),
            date: { $0.date },
            title: strings.dateTitle,
            undatedTitle: nil,
            now: Date(),
            calendar: Calendar.current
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

    /// Synchronously update displayed data from the current search session.
    /// Bypasses the Combine pipeline's async `.receive(on: .main)` delivery.
    /// Used in tutorial mode where mock data must be visible immediately
    /// before the coaching mark resolves spotlight frames.
    func syncWithSession() {
        guard let session = searchSession else { return }
        found = session.sections
        isSettled = session.isSettled
        updateActivity()
        rebuildSections()
    }

    /// Puts `text` in the field, which searches for it.
    func setSearchText(_ text: String) {
        searchController.searchBar.text = text
    }

    // MARK: - Context Setting (called by MainSplitVC)

    func loadWords(for group: MDicts) {
        // Push to BOTH sessions, not just `searchSession` (= active session).
        // If we only updated the active one, a later scope flip would surface
        // the OTHER session with a stale context (e.g. user changes dict in
        // sidebar while on the semantic scope, then flips back to spelling —
        // spelling session would still be pointed at the previous dict).
        // Keeping the two in lock-step is cheaper than chasing every edge.
        spellingSession?.setContext(.group(group))
        semanticSession?.setContext(.group(group))
        articleSession?.setContext(.group(group))
        resolvedContext = .group(group)
        loadHistory()  // Reload history filtered by new context
        refreshTitle()
        // Re-evaluate `.article` scope eligibility: the new group may
        // have zero enabled (non-userExcluded) dicts, in which case the
        // scope button should disappear.
        if isViewLoaded { applyScopeBarRefresh() }
    }

    func loadWords(for dict: MDict) {
        spellingSession?.setContext(.dictionary(dict))
        semanticSession?.setContext(.dictionary(dict))
        articleSession?.setContext(.dictionary(dict))
        resolvedContext = .dictionary(dict)
        loadHistory()  // Reload history filtered by new context
        refreshTitle()
        // Single-dict context: `.article` scope shows iff THIS dict is
        // not user-excluded. See `articleScopeAvailable()`.
        if isViewLoaded { applyScopeBarRefresh() }
    }

    /// Activate the search bar and show keyboard (called from keyboard shortcut ⌘L)
    func focusSearchBar() {
        searchController.isActive = true
        searchController.searchBar.becomeFirstResponder()
    }

    /// Activate the search bar, inject initial text, and trigger search update.
    /// Used by pressesBegan auto-focus to forward the first typed character.
    func focusSearchBar(withInitialText text: String) {
        searchController.isActive = true
        searchController.searchBar.becomeFirstResponder()
        DispatchQueue.main.async { [weak self] in
            self?.setSearchText(text)
        }
    }

    /// Whether the search bar currently has keyboard focus
    var isSearchBarFirstResponder: Bool {
        searchController.searchBar.isFirstResponder
    }

    /// Whether the search controller is active (bar visible, not necessarily first responder)
    var isSearchBarActive: Bool {
        searchController.isActive
    }

    /// Whether the search bar contains non-empty text
    var hasSearchText: Bool {
        !(searchController.searchBar.text ?? "").trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// Deactivate the search bar (used by Esc smart dismiss)
    func dismissSearchBar() {
        searchController.isActive = false
    }

    /// Re-focus the search bar without changing isActive (avoids delegate re-fire).
    /// Used when keyboard focus returns from another search bar.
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
}

// MARK: - UITableViewDataSource

extension WordListViewController: UITableViewDataSource {

    func numberOfSections(in tableView: UITableView) -> Int {
        sections.count
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        guard section < sections.count else { return 0 }
        return sections[section].rows.count
    }

    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        guard section < sections.count else { return nil }
        return sections[section].title
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "Cell", for: indexPath)
        let base = cell.defaultContentConfiguration()
        cell.contentConfiguration = row(at: indexPath).map { content(of: $0, base: base) } ?? base
        return cell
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

    // Swipe-to-delete (history mode only)

    func tableView(_ tableView: UITableView, canEditRowAt indexPath: IndexPath) -> Bool {
        row(at: indexPath)?.record != nil
    }

    func tableView(_ tableView: UITableView, commit editingStyle: UITableViewCell.EditingStyle, forRowAt indexPath: IndexPath) {
        // The list follows when the provider reports the change.
        guard editingStyle == .delete, let record = row(at: indexPath)?.record else { return }
        historyProvider.remove(record)
    }

    /// The row at the place, or nil for one the table still knows from
    /// before a change.
    private func row(at indexPath: IndexPath) -> ListRow? {
        guard indexPath.section < sections.count,
              indexPath.row < sections[indexPath.section].rows.count else { return nil }
        return sections[indexPath.section].rows[indexPath.row]
    }
}

// MARK: - UITableViewDelegate

extension WordListViewController: UITableViewDelegate {
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)

        guard let row = row(at: indexPath) else { return }
        select(row)
    }

    /// What a tap on the row opens whatever the list shows.
    private func opening(of row: QueryRow) -> QueryOpening? {
        guard let opened = row.action.opened else { return nil }
        return QueryOpening(entry: opened.entry, title: row.title, sourceTitle: row.sourceTitle ?? "",
                            fragment: opened.fragment)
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
            if search.scopeID == Self.spellingScopeID {
                setScope(.spelling, query: search.text)
            } else {
                setSearchText(search.text)
            }
        }
    }

    /// The row whose action a tap on `row` does. A word without a
    /// dictionary that is sent to the spelling scope belongs there in a
    /// group only: in a dictionary it opens there, and without a context it
    /// goes into the field.
    private func rowToSelect(_ row: QueryRow) -> QueryRow {
        guard let search = row.action.searched, search.scopeID != nil else { return row }
        guard let context else {
            return QueryRow(title: row.title, symbol: row.symbol, action: .search(search.text))
        }
        guard let dictID = context.scope.sourceID else { return row }
        return QueryRow(title: row.title, sourceTitle: context.title, symbol: row.symbol,
                        action: .open(EntryReference(sourceID: dictID, key: search.text), fragment: nil))
    }

    func tableView(_ tableView: UITableView, contextMenuConfigurationForRowAt indexPath: IndexPath, point: CGPoint) -> UIContextMenuConfiguration? {
        guard let row = row(at: indexPath), let opening = opening(of: row.row) else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            guard let self else { return nil }
            let actions = contextMenuActions(for: opening)
            return actions.isEmpty ? nil : UIMenu(children: actions)
        }
    }

    /// The actions of the context menu of a row that opens `opening`, asked
    /// for when the menu opens.
    private func contextMenuActions(for opening: QueryOpening) -> [UIAction] {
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
}

// MARK: - UISearchResultsUpdating

extension WordListViewController: UISearchResultsUpdating {
    func updateSearchResults(for searchController: UISearchController) {
        let query = searchController.searchBar.text ?? ""
        // Just update the query - reactive pipeline handles the rest!
        searchSession?.updateQuery(query)
        updateActivity()
    }
}

// MARK: - UISearchControllerDelegate

extension WordListViewController: UISearchControllerDelegate {
    func willPresentSearchController(_ searchController: UISearchController) {
        refreshClipboard()
        updateActivity()
        onSearchActivated?()
    }

    func willDismissSearchController(_ searchController: UISearchController) {
        clipboardText = nil
        updateActivity()
        onSearchDeactivated?()
    }
}

// MARK: - UISearchBarDelegate (scope segmented control)

extension WordListViewController: UISearchBarDelegate {
    /// Called whenever the user taps a different scope button. We swap
    /// between the parent-injected spelling session and our internally-owned
    /// SemanticLookupSession; the publisher subscriptions rewire via
    /// `setActiveSession` → `resubscribeToSearchSession`, and we re-feed the
    /// current query into the new session so the user sees fresh results
    /// for the same text under the new scope.
    func searchBar(_ searchBar: UISearchBar, selectedScopeButtonIndexDidChange selectedScope: Int) {
        guard let scope = SearchScope(rawValue: selectedScope) else { return }
        setScope(scope)
    }
}

extension WordListViewController {
    /// Programmatic scope change. Called by `selectedScopeButtonIndexDidChange`
    /// on user toggle, and by the semantic-candidate tap handler (with an
    /// explicit `query` override).
    ///
    /// Data flow: **view follows model**. We never force the active session's
    /// query to match the search bar on flip; instead we mirror the new active
    /// session's `currentQuery` into the search bar. Each session keeps its
    /// own `(query, results, …)` state independently, so flipping back and
    /// forth surfaces each scope's last state without re-running the pipeline
    /// (sessions' `updateQuery` is idempotent on same-value).
    ///
    /// `overrideQuery` is for the semantic-candidate tap path: it lets the
    /// caller atomically (a) flip to the spelling scope and (b) seed it with
    /// the chosen candidate, without going through the search-bar setter
    /// twice.
    fileprivate func setScope(_ scope: SearchScope, query overrideQuery: String? = nil) {
        guard scope != currentScope || overrideQuery != nil else { return }
        let prevActive = activeSession
        currentScope = scope
        // Keep the segmented control in sync — setting it programmatically
        // does NOT call the delegate, so no recursion risk.
        searchController.searchBar.selectedScopeButtonIndex = scope.rawValue

        switch scope {
        case .spelling:
            setActiveSession(spellingSession)
        case .semantic:
            // First-ever flip into semantic: inherit BOTH context and query
            // from the currently-active session (typically spelling). Done
            // once at creation; after this each session owns its own query
            // independently. `loadWords` keeps context in lock-step across
            // both, so we don't need to re-sync context here.
            if semanticSession == nil {
                let new = SemanticLookupSession()
                if let prev = prevActive {
                    new.setContext(prev.currentContext)
                    new.updateQuery(prev.currentQuery)
                }
                semanticSession = new
            }
            setActiveSession(semanticSession)
        case .article:
            // Article-content search is live ONLY when the enabled dicts in
            // this context have all finished indexing (a queryable sidecar
            // exists). Until then there's nothing to search — leave the
            // active session nil and `updateEmptyState` shows "coming soon".
            if articleScopeFullyIndexed() {
                if articleSession == nil {
                    let new = ArticleLookupSession()
                    new.setContext(resolvedContext)
                    // Inherit the query so flipping in from another scope
                    // shows article results for the same text (mirrors the
                    // semantic-scope inheritance above).
                    if let prev = prevActive {
                        new.updateQuery(prev.currentQuery)
                    }
                    articleSession = new
                }
                setActiveSession(articleSession)
            } else {
                setActiveSession(nil)
            }
        }

        // Explicit query injection — used by the candidate-tap path to seed
        // the spelling session with the chosen candidate before surfacing it.
        // Idempotent on same-value (see SpellingLookupSession.updateQuery).
        if let overrideQuery {
            activeSession?.updateQuery(overrideQuery)
            // We just kicked off a re-search with the override. The snapshot
            // inside resubscribeToSearchSession already read the new active
            // session's PRE-override sections (or its cached ones from a
            // prior unrelated query). Clear them so the pipeline's incoming
            // emissions for the override query land on a clean canvas
            // instead of flickering through stale rows.
            dropFound()
            isSettled = false   // pipeline is in flight
        }

        // View follows model: mirror the active session's current query into
        // the search bar. Triggers UISearchResultsUpdating → updateQuery,
        // which is a no-op when the value already matches (idempotent guard).
        searchController.searchBar.text = activeSession?.currentQuery

        updateActivity()
        // snapshotActiveSessionState already ran inside resubscribeToSearch
        // Session via setActiveSession, so `found` already reflects the new
        // active session. We still rebuild sections here for the
        // scope-dependent section layout.
        rebuildSections()
    }
}

// MARK: - UIDropInteractionDelegate (iPad text drag → look up)

extension WordListViewController: UIDropInteractionDelegate {

    func dropInteraction(_ interaction: UIDropInteraction, canHandle session: UIDropSession) -> Bool {
        session.canLoadObjects(ofClass: NSString.self)
    }

    func dropInteraction(_ interaction: UIDropInteraction, sessionDidUpdate session: UIDropSession) -> UIDropProposal {
        UIDropProposal(operation: .copy)
    }

    func dropInteraction(_ interaction: UIDropInteraction, performDrop session: UIDropSession) {
        session.loadObjects(ofClass: NSString.self) { [weak self] items in
            guard let text = (items.first as? String)?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty else { return }
            self?.focusSearchBar(withInitialText: text)
        }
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
