//
//  ReaderSplitViewController.swift
//  PadReaderUI
//
//  The shell of a reader's window: the sidebar, a list and the pages side
//  by side, with management screens in place of the last two while the
//  library is edited, and one compact layout in place of all three while
//  the window is narrow.
//
//  The two layouts have their own lists and pages. The shell hands what is
//  selected and what is open from one to the other when the width changes,
//  and sends each command to the one on screen.
//
//  Why: where a tap leads, when columns are swapped and in what order, and
//  which field a typed letter goes to are the same for every reader. The
//  screens and the library are the app's: it supplies a ReaderShellDomain
//  and subclasses the shell for its setup and its other destinations.
//

#if os(iOS)
import PadReaderCore
import UIKit

/// The split shell. An app passes its domain and what the window showed
/// last to the initializer.
///
/// "Collapsed" means that the compact layout is on screen. The columns are
/// then still there, off screen, and keep what they showed.
@MainActor
open class ReaderSplitViewController: UISplitViewController {

    // MARK: - What an app decides

    /// Called once, when the window first appears and before anything is
    /// handed to the compact layout. An app whose library is not set up yet
    /// presents its setup here.
    open func offerSetup() {}

    /// Called when the user taps a destination that the domain does not
    /// name as one of the shell's own places.
    ///
    /// - Parameter stack: The stack of the management tab when the compact
    ///   layout asks, for a screen that belongs there; a push does not
    ///   select the tab. Nil when the columns ask.
    open func openDestination(_ destination: SidebarDestination, pushingOn stack: UINavigationController?) {}

    /// Receives the shell's diagnostics with the file and line that wrote
    /// them; nil drops them unbuilt. It must not change the shell.
    public var log: (@MainActor (_ message: String, _ file: String, _ line: Int) -> Void)?

    // MARK: - Screens

    private let domain: any ReaderShellDomain

    /// The library sidebar.
    public let sidebar: LibrarySidebarViewController
    let queryList: QueryListViewController
    let pageContainer: PageContainerViewController
    private(set) lazy var savedEntryList = domain.makeSavedEntryList()
    private(set) lazy var historyList = domain.makeHistoryList()

    /// The layout of the window while it is narrow.
    private(set) lazy var compactLayout = makeCompactLayout()

    /// The management screens of the columns. `configureColumns(for:)`
    /// relies on the identity of what is in a column.
    private lazy var screens = ManagementScreens(flows: domain.flows, presentation: .column)

    /// Covers the window while a source is added.
    private let workIndicator = WorkIndicatorPresenter()

    private let events = ReaderSplitEvents()

    // MARK: - State

    /// What the window searches in: the very value the app gave when the
    /// user picked it, also after the library has dropped or replaced what
    /// is behind it. While the window is narrow the compact layout has its
    /// own.
    private(set) var selection: (any ScopeSelection)?

    /// Whether the columns are for editing the library rather than for
    /// browsing it.
    private(set) var isManaging = false

    /// What the second and third column show.
    private(set) var columns: ReaderColumns = .query

    /// The scope to search in first, from the last run.
    private let restoredScope: LookupScope?

    /// The layout that has the window's open pages. The other one's are a
    /// stale copy. `viewDidAppear` comes again after every modal screen,
    /// and must not hand the stale pages over again.
    private enum ActiveLayout { case regular, compact }
    private var activeLayout: ActiveLayout = .regular

    /// Which of the two search fields typed text is meant for.
    ///
    /// The arguments of its mutating calls are evaluated while it is being
    /// changed. They read the two fields only, never `keyboardFocus`
    /// itself, which would be an overlapping access.
    private var keyboardFocus = KeyboardFocusRouter()

    private var hasOfferedSetup = false

    /// Whether the user opened this window to see its pages, as by dragging
    /// one out, rather than the system bringing the window back. Read once,
    /// when a narrow window first appears: the pages stay in front then,
    /// where a window brought back starts at its query list. Set before the
    /// window appears.
    public var isUserInitiatedScene = false

    // MARK: - The layout on screen

    // Commands and the rules of the two search fields go to the screens the
    // user sees. The others would take them without a visible effect.

    private var visiblePageContainer: PageContainerViewController {
        isCollapsed ? compactLayout.pageContainer : pageContainer
    }

    private var visibleQueryList: QueryListViewController {
        isCollapsed ? compactLayout.queryList : queryList
    }

    // MARK: - Init

    /// - Parameters:
    ///   - domain: The app. The shell holds it strongly.
    ///   - state: What the window showed when it was last saved. An
    ///     arrangement that does not exist is ignored, and a collection
    ///     that is gone gives way to the domain's initial selection.
    public init(domain: any ReaderShellDomain, restoring state: SceneState) {
        self.domain = domain
        sidebar = domain.makeSidebar()
        queryList = domain.makeQueryList()
        domain.attachSession(to: queryList, isShared: true)
        pageContainer = domain.makePageContainer(servesCompactLayout: false)
        restoredScope = state.collectionID.isEmpty ? nil : .collection(state.collectionID)
        super.init(style: .tripleColumn)
        events.shell = self

        for page in state.pages {
            pageContainer.preloadPage(page)
        }
        if let mode = PageLayoutMode(rawValue: state.layoutMode) {
            pageContainer.setLayoutMode(mode)
        }
    }

    /// Not supported: a shell is created in code.
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    // MARK: - Lifecycle

    /// Fills the columns and the compact layout, and starts to search in
    /// the scope of the last run.
    open override func viewDidLoad() {
        super.viewDidLoad()

        delegate = events

        setUpColumns()
        followSidebar()
        followLists()
        followSearchFields()
        followManagementScreens()
        followSavedEntriesAndHistory()
        searchInInitialScope()
    }

    /// Offers the app's setup, once. A wide window then brings its open
    /// pages in front. One that starts narrow hands them to the compact
    /// layout, which starts at its query list unless the user opened the
    /// window for its pages.
    open override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)

        if !hasOfferedSetup {
            hasOfferedSetup = true
            offerSetup()
        }

        if isCollapsed {
            if activeLayout == .regular {
                if !pageContainer.allPages.isEmpty {
                    handOverToCompactLayout()
                }
                activeLayout = .compact

                if !isUserInitiatedScene {
                    compactLayout.showQueryList()
                }
                isUserInitiatedScene = false

                writeLog("The window appeared narrow; \(pageContainer.allPages.count) pages handed over")
            }
        } else if !pageContainer.allPages.isEmpty {
            writeLog("The window appeared with \(pageContainer.allPages.count) pages")
            show(.secondary)
        }
    }

    /// Hands over between the layouts. UIKit does not tell the delegate of
    /// a split view with a compact column that it collapses or expands, so
    /// the change of the size class is what the shell goes by.
    open override func willTransition(
        to newCollection: UITraitCollection,
        with coordinator: any UIViewControllerTransitionCoordinator
    ) {
        super.willTransition(to: newCollection, with: coordinator)

        let wasRegular = traitCollection.horizontalSizeClass == .regular
        let willBeCompact = newCollection.horizontalSizeClass == .compact

        if wasRegular && willBeCompact && activeLayout == .regular {
            resetKeyboard()
            handOverToCompactLayout()
            activeLayout = .compact
            writeLog("The window gets narrow; handed over to the compact layout")
        }

        let wasCompact = traitCollection.horizontalSizeClass == .compact
        let willBeRegular = newCollection.horizontalSizeClass == .regular

        if wasCompact && willBeRegular && activeLayout == .compact {
            resetKeyboard()
            takeBackFromCompactLayout()
            activeLayout = .regular
            writeLog("The window gets wide; took back from the compact layout")
        }
    }

    /// The split view reports that it expanded.
    func didExpand() {
        guard activeLayout == .compact else { return }
        takeBackFromCompactLayout()
        activeLayout = .regular
        writeLog("The split view expanded; took back from the compact layout")
    }

    /// Ends typing before the layouts change places. A field that is active
    /// while UIKit takes its view away does not always report that it
    /// stopped, which would leave the focus on it, and it can stay first
    /// responder, which keeps key presses from the shell. Either way typed
    /// letters would no longer start a query.
    private func resetKeyboard() {
        view.window?.endEditing(true)
        keyboardFocus.reset()
    }

    // MARK: - Setup

    /// Package tests put a recording layout here.
    func makeCompactLayout() -> ReaderTabBarController {
        ReaderTabBarController(domain: domain) { [weak self] destination, stack in
            self?.openDestination(destination, pushingOn: stack)
        }
    }

    private func setUpColumns() {
        preferredDisplayMode = .twoDisplaceSecondary
        preferredSplitBehavior = .displace
        primaryBackgroundStyle = .none
        preferredPrimaryColumnWidthFraction = 0.35
        minimumPrimaryColumnWidth = 300
        setWidths(for: .query)
        navigationItem.backButtonDisplayMode = .minimal
        presentsWithGesture = true
        view.backgroundColor = .systemGroupedBackground

        setViewController(sidebar, for: .primary)
        setViewController(queryList, for: .supplementary)
        setViewController(pageContainer, for: .secondary)
        setViewController(compactLayout, for: .compact)
    }

    private func followSidebar() {
        sidebar.onCollectionSelected = { [weak self] id in
            self?.pick(.collection(id))
        }
        sidebar.onSourceSelected = { [weak self] id in
            self?.pick(.source(id))
        }
        sidebar.onSourceInfoSelected = { [weak self] id in
            self?.showSourceDetail(id)
        }
        sidebar.onCollectionInfoSelected = { [weak self] id in
            guard let self else { return }
            if sidebar.collection(id)?.isDefault == true {
                showDefaultCollectionDetail(id)
            } else {
                showCollectionDetail(id)
            }
        }
        sidebar.onDestinationSelected = { [weak self] destination in
            self?.open(destination)
        }
    }

    private func open(_ destination: SidebarDestination) {
        guard let place = domain.place(of: destination) else {
            openDestination(destination, pushingOn: nil)
            return
        }
        switch place {
        case .savedEntries: showSavedEntriesColumn()
        case .history: showHistoryColumn()
        case .addSource: showSourceForm(.addSource())
        case .newCollection: showCollectionForm()
        }
    }

    private func followLists() {
        queryList.onOpen = { [weak self] opening in
            self?.openEntry(opening)
        }
        queryList.onViewAllHistory = { [weak self] in
            self?.showHistoryColumn()
        }
        pageContainer.onPagesEmptied = { [weak self] in
            guard let self, isCollapsed else { return }
            show(.supplementary)
        }
        pageContainer.onJumpSearchFallback = { [weak self] text in
            self?.search(for: text)
        }
    }

    /// Both layouts have the two fields, and only one layout is on screen,
    /// so one focus serves both.
    private func followSearchFields() {
        queryList.onSearchActivated = { [weak self] in
            self?.queryFieldDidActivate()
        }
        queryList.onSearchDeactivated = { [weak self] in
            self?.queryFieldDidDeactivate()
        }
        pageContainer.onSearchActivated = { [weak self] in
            self?.pageSearchDidActivate()
        }
        pageContainer.onSearchDeactivated = { [weak self] in
            self?.pageSearchDidDeactivate()
        }
        compactLayout.queryList.onSearchActivated = { [weak self] in
            self?.queryFieldDidActivate()
        }
        compactLayout.queryList.onSearchDeactivated = { [weak self] in
            self?.queryFieldDidDeactivate()
        }
        compactLayout.pageContainer.onSearchActivated = { [weak self] in
            self?.pageSearchDidActivate()
        }
        compactLayout.pageContainer.onSearchDeactivated = { [weak self] in
            self?.pageSearchDidDeactivate()
        }
    }

    private func followManagementScreens() {
        screens.source.onFinished = { [weak self] outcome in
            self?.sourceScreenReported(FlowReport(outcome))
        }
        screens.attachments.onFinished = { [weak self] outcome in
            self?.sideScreenReported(FlowReport(outcome))
        }
        screens.collection.onFinished = { [weak self] outcome in
            self?.collectionScreenReported(FlowReport(outcome))
        }
        screens.members.onFinished = { [weak self] outcome in
            self?.sideScreenReported(FlowReport(outcome))
        }
    }

    private func followSavedEntriesAndHistory() {
        savedEntryList.onSelect = { [weak self] row in
            self?.openRow(row)
        }
        historyList.onSelect = { [weak self] row in
            self?.openRow(row)
        }
    }

    // MARK: - Selection

    /// Searches in the scope the window had in the last run, or in the
    /// domain's initial selection, without bringing the query list in
    /// front. Call it again when the library was filled or replaced as a
    /// whole. Does nothing while there is nothing to search.
    ///
    /// Only the columns search, also while the window is narrow: the compact
    /// layout finds its first selection by itself.
    public func searchInInitialScope() {
        guard let selection = restoredScope.flatMap(domain.selection(for:)) ?? domain.initialSelection else {
            writeLog("Nothing to search in yet")
            return
        }
        searchColumns(in: selection)
    }

    /// Searches in `scope`, with the query list in front, and leaves the
    /// management screens for it. When the library does not have the scope,
    /// the domain's initial selection takes its place; without one nothing
    /// happens.
    public func search(in scope: LookupScope) {
        guard let selection = domain.selection(for: scope) ?? domain.initialSelection else {
            writeLog("Not in the library, and nothing else to search in")
            return
        }
        leaveManagementIfNeeded()
        search(in: selection)
    }

    /// The user tapped the row of `scope`.
    private func pick(_ scope: LookupScope) {
        guard let selection = domain.selection(for: scope) else { return }
        leaveManagementIfNeeded()
        search(in: selection)
    }

    /// Searches in `selection`, with the query list in front.
    private func search(in selection: any ScopeSelection) {
        self.selection = selection

        if isCollapsed {
            compactLayout.search(in: selection)
            return
        }

        if columns == .savedEntries || columns == .history {
            configureColumns(for: .query)
        }
        searchColumns(in: selection)
        show(.supplementary)
    }

    /// Makes `selection` what the columns search and the sidebar shows.
    private func searchColumns(in selection: any ScopeSelection) {
        self.selection = selection
        queryList.load(selection)
        sidebar.setActive(selection.scope)
    }

    // MARK: - Queries and pages

    /// Brings the query list in front and searches for `text`, which is put
    /// in the field.
    ///
    /// Beside the sidebar the saved entries or the history stay in their
    /// column: the query list gets the text there without being on screen.
    public func search(for text: String) {
        if isCollapsed {
            compactLayout.focusQueryField(typing: text)
            return
        }
        leaveManagementIfNeeded()
        show(.supplementary)
        queryList.focusSearchBar(withInitialText: text)
    }

    /// Brings the query list in front and activates its field.
    @objc(focusQueryFieldShortcut) func focusQueryField() {
        leaveManagementIfNeeded()
        if isCollapsed {
            compactLayout.focusQueryField(typing: nil)
            return
        }
        if columns != .query {
            configureColumns(for: .query)
        }
        show(.supplementary)
        queryList.focusSearchBar()
    }

    /// Activates the query field of a narrow window that shows its query
    /// list, if the domain wants that without a tap. In a wide window it
    /// does nothing. For an app whose window comes back to the foreground.
    public func focusQueryFieldAutomatically() {
        guard isCollapsed else { return }
        compactLayout.focusQueryFieldAutomatically()
    }

    /// Opens the page of an entry that was found, or that a link into the
    /// app names, and records it under what the query list searches. The
    /// fragment of `opening` is not used yet.
    public func openEntry(_ opening: QueryOpening) {
        if isCollapsed {
            compactLayout.openEntry(opening)
            return
        }

        let page = pageContainer.provider.page(for: opening.entry, sourceTitle: opening.sourceTitle)
        showPage(page, animated: true)

        let scope = queryList.recordedScope
        pageContainer.lookupScope = scope
        domain.recordOpened(page, inSource: opening.entry.sourceID, scope: scope)
    }

    /// Opens a page, in front. Records nothing.
    public func showPage(_ page: PageItem, animated: Bool) {
        if isCollapsed {
            compactLayout.showPage(page, animated: animated)
            return
        }
        pageContainer.openPage(page, animated: animated)
        show(.secondary)
    }

    // MARK: - Saved entries and history

    /// Shows the saved entries, read again.
    @objc(showSavedEntriesShortcut) func showSavedEntries() {
        if isCollapsed {
            compactLayout.showSavedEntries()
        } else {
            showSavedEntriesColumn()
        }
    }

    /// Shows the history, read again.
    @objc(showHistoryShortcut) func showHistory() {
        if isCollapsed {
            compactLayout.showHistory()
        } else {
            showHistoryColumn()
        }
    }

    private func showSavedEntriesColumn() {
        leaveManagementIfNeeded()
        configureColumns(for: .savedEntries)
        savedEntryList.reload()
        selectRow(of: .savedEntries)
        show(.supplementary)
    }

    private func showHistoryColumn() {
        leaveManagementIfNeeded()
        configureColumns(for: .history)
        historyList.reload()
        selectRow(of: .history)
        show(.supplementary)
    }

    /// Opens a saved entry or one from the history, unless its source is
    /// not here. The lists read the record again by themselves.
    private func openRow(_ row: EntryRow) {
        guard row.isSourceAvailable else { return }
        let page = pageContainer.provider.page(for: row.entry, sourceTitle: row.sourceTitle)
        showPage(page, animated: true)
        domain.recordOpened(page, inSource: row.entry.sourceID, scope: nil)
    }

    private func selectRow(of place: ReaderPlace) {
        guard let id = domain.destinationID(of: place) else { return }
        sidebar.selectDestination(id)
    }

    // MARK: - Management

    /// Shows the management screen for a file that was opened with the app
    /// and hands it the file.
    ///
    /// - Returns: `false`, with nothing done, when the app adds no sources
    ///   from such a file.
    public func openIncomingFile(_ url: URL) -> Bool {
        guard let slot = domain.flowSlot(forIncomingFile: url) else { return false }
        if isCollapsed {
            compactLayout.openIncomingFile(url, in: slot)
        } else {
            showSourceForm(slot)
            screens.source.handleIncomingFile(url)
        }
        return true
    }

    // The columns change before the screens in them are told what to show,
    // and a draft begins before either: the screens read it when they show.
    // Only the two forms that add something keep a row of the sidebar
    // selected. The others are opened by a row's details button.

    private func showSourceForm(_ slot: FlowSlot) {
        enterManagement()
        configureColumns(for: .source)
        screens.fillSourceForm(slot)
        selectRow(of: .addSource)
        show(.supplementary)
    }

    private func showSourceDetail(_ id: String) {
        enterManagement()
        configureColumns(for: .source)
        screens.fillSourceDetail(id)
        show(.supplementary)
    }

    private func showCollectionDetail(_ id: String) {
        enterManagement()
        domain.beginDraft(ofCollection: id)
        configureColumns(for: .collection)
        screens.fillCollectionDetail(id)
        show(.supplementary)
    }

    private func showCollectionForm() {
        enterManagement()
        domain.beginDraft(ofCollection: nil)
        configureColumns(for: .collection)
        screens.fillCollectionForm(name: domain.draftName)
        selectRow(of: .newCollection)
        show(.supplementary)
    }

    /// The default collection has every source, so there is only an order
    /// to edit and nothing to draft.
    private func showDefaultCollectionDetail(_ id: String) {
        enterManagement()
        configureColumns(for: .collection)
        screens.fillDefaultCollectionDetail(id)
        show(.supplementary)
    }

    private func enterManagement() {
        guard !isManaging else { return }
        setManaging(true)
        writeLog("Management began")
    }

    /// Goes back to browsing and drops every draft, if the columns manage.
    private func leaveManagementIfNeeded() {
        guard isManaging else { return }
        isManaging = false

        domain.discardDrafts()
        screens.collection.present(.empty(.collectionInfo))
        screens.members.present(.empty(.collectionMembers))

        sidebar.isBrowsing = true
        sidebar.setNeedsUpdateAllCells()

        if isCollapsed {
            // The sidebar comes up first: taking a screen that is visible
            // out of its column corrupts the navigation stack that shows
            // all columns while the split view is collapsed.
            show(.primary)
            configureColumns(for: .query)
        } else {
            configureColumns(for: .query)
            show(.supplementary)
        }

        deselectManagementRows()
        writeLog("Management ended")
    }

    private func setManaging(_ managing: Bool) {
        isManaging = managing
        sidebar.isBrowsing = !managing
        sidebar.setNeedsUpdateAllCells()
    }

    /// Takes the selection off the rows that open a form. The form for a
    /// source can have been opened from the row beside the sources, too.
    private func deselectManagementRows() {
        let addSource = domain.destinationID(of: .addSource)
        let newCollection = domain.destinationID(of: .newCollection)
        sidebar.deselect([
            addSource.map { .destination($0, in: .sources) },
            addSource.map { .destination($0, in: .destinations) },
            newCollection.map { .destination($0, in: .destinations) },
        ].compactMap { $0 })
    }

    // MARK: - What management screens report

    private func sourceScreenReported(_ report: FlowReport) {
        switch report.kind {
        case .dismissed:
            leaveManagementIfNeeded()

        case .showSecondary:
            guard isCollapsed, let slot = report.slot else { return }
            screens.attachments.present(slot)
            show(.secondary)

        case .prepareSecondary:
            // The other column is in view, or is reached from this screen.
            guard let slot = report.slot else { return }
            screens.attachments.present(slot)

        case .workStarted:
            workIndicator.show(report.message ?? "", over: self)

        case .workFailed:
            workIndicator.hide()

        case .sourceAdded:
            // The rest waits until the indicator is gone: the shell shows
            // nothing new under a modal screen.
            workIndicator.hide { [weak self] in
                guard let self else { return }
                sidebar.reloadData()
                searchInChangedSource(report.id)
            }

        case .sourceEdited:
            searchInChangedSource(report.id)

        case .sourceDeleted:
            sidebar.reloadData()
            leaveManagementIfNeeded()

        case .collectionCreated, .collectionChanged, .collectionDeleted:
            break
        }
    }

    /// Searches in the source that was just added or edited.
    private func searchInChangedSource(_ id: String) {
        guard isCollapsed else {
            search(in: .source(id))
            return
        }

        setManaging(false)
        deselectManagementRows()
        if let selection = domain.selection(for: .source(id)) {
            self.selection = selection
            sidebar.setActive(selection.scope)
            queryList.load(selection)
        }
        // The sidebar first, as in `leaveManagementIfNeeded()`.
        show(.primary)
        configureColumns(for: .query)
    }

    private func collectionScreenReported(_ report: FlowReport) {
        switch report.kind {
        case .dismissed, .collectionDeleted:
            sidebar.reloadData()
            leaveManagementIfNeeded()

        case .showSecondary:
            // The members screen already has its slot, the one of what is
            // being done. The slot of the report is that of an existing
            // collection, which a new one is not yet.
            guard isCollapsed else { return }
            show(.secondary)

        case .collectionCreated:
            sidebar.reloadData()
            searchInCreatedCollection(report.id)

        case .collectionChanged:
            sidebar.reloadData()

        case .sourceAdded, .sourceEdited, .sourceDeleted, .prepareSecondary, .workStarted, .workFailed:
            break
        }
    }

    /// Searches in the collection that was just created.
    private func searchInCreatedCollection(_ id: String) {
        guard isCollapsed else {
            // Not the initial selection for one that is not there: the form
            // stays.
            pick(.collection(id))
            return
        }

        setManaging(false)
        if let selection = domain.selection(for: .collection(id)) {
            search(in: selection)
        }
        show(.primary)
        configureColumns(for: .query)
    }

    /// The screens for files and members report nothing of their own. A
    /// placeholder in their place can still be dismissed.
    private func sideScreenReported(_ report: FlowReport) {
        if report.kind == .dismissed {
            leaveManagementIfNeeded()
        }
    }

    // MARK: - Columns

    private func configureColumns(for target: ReaderColumns) {
        guard target != columns else { return }
        let previous = columns
        columns = target

        setWidths(for: target)
        let second = secondColumn(of: target)
        let third = thirdColumn(of: target)

        setViewController(nil, for: .supplementary)
        setViewController(second, for: .supplementary)

        // Only when it is another screen. On iPadOS 18, taking out and
        // putting back a screen whose navigation item has a search
        // controller, as the pages have, crashes: the navigation controller
        // UIKit wraps it in is made again, while the search controller still
        // belongs to the bar of the old one.
        if third !== thirdColumn(of: previous) {
            setViewController(nil, for: .secondary)
            setViewController(third, for: .secondary)
        }
    }

    private func setWidths(for columns: ReaderColumns) {
        preferredSupplementaryColumnWidthFraction = columns.widthFraction
        minimumSupplementaryColumnWidth = columns.minimumWidth
    }

    private func secondColumn(of columns: ReaderColumns) -> UIViewController {
        switch columns {
        case .query: queryList
        case .savedEntries: savedEntryList
        case .history: historyList
        case .source: screens.source
        case .collection: screens.collection
        }
    }

    private func thirdColumn(of columns: ReaderColumns) -> UIViewController {
        switch columns {
        case .query, .savedEntries, .history: pageContainer
        case .source: screens.attachments
        case .collection: screens.members
        }
    }

    // MARK: - Commands

    // The commands the main menu runs as they are have an Objective-C name
    // that ends in "Shortcut", so that no responder of UIKit's is likely to
    // have it and an action finds its way up to the shell.

    /// Answers for the commands that depend on the layout or the library,
    /// and with false for every action while a modal screen is shown. The
    /// rest is UIKit's.
    ///
    /// An override for a command of the app's asks `super` first, so that
    /// the command cannot run behind a modal screen either.
    open override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        isEnabled(Self.command(for: action)) ?? super.canPerformAction(action, withSender: sender)
    }

    /// Whether `command` can run now, or nil when the shell has no say and
    /// the platform's own answer stands. `nil` stands for any command that
    /// is not one of the rule's: it cannot run either while a modal screen
    /// is shown, which would otherwise lose the keyboard to what is behind
    /// it.
    func isEnabled(_ command: ShortcutAvailability.Command?) -> Bool? {
        ShortcutAvailability.isEnabled(
            command,
            isModalShown: presentedViewController != nil,
            isCompact: isCollapsed,
            collectionCount: sidebar.dataSource.collections.count,
            sourceCount: sidebar.dataSource.collections.first(where: \.isDefault)?.sourceIDs.count ?? 0
        )
    }

    /// Searches in the collection at `index` of the sidebar's, the default
    /// one included. Does nothing when there is none.
    func searchInCollection(at index: Int) {
        guard sidebar.dataSource.collections.indices.contains(index),
              let selection = domain.selection(ofCollectionAt: index) else { return }
        leaveManagementIfNeeded()
        search(in: selection)
    }

    /// Searches in the source at `index` of the default collection. Does
    /// nothing when there is none.
    func searchInSource(at index: Int) {
        let collections = sidebar.dataSource.collections
        guard let place = collections.firstIndex(where: \.isDefault),
              collections[place].sourceIDs.indices.contains(index),
              let selection = domain.selection(ofSourceAt: index, inCollectionAt: place) else { return }
        leaveManagementIfNeeded()
        search(in: selection)
    }

    /// Searches in the collection or source before or after the one the
    /// columns search in.
    func searchInNeighbour(_ direction: ScopeCycle.Direction) {
        leaveManagementIfNeeded()
        let step = ScopeCycle.step(from: selection?.scope, direction, in: sidebar.dataSource.collections)
        let next: (any ScopeSelection)? = switch step.kind {
        case .stay: nil
        case .collection: domain.selection(ofCollectionAt: step.collectionIndex)
        case .source: domain.selection(ofSourceAt: step.sourceIndex, inCollectionAt: step.collectionIndex)
        case .fallback: domain.initialSelection
        }
        if let next {
            search(in: next)
        }
    }

    /// Arranges the pages in another way. The compact layout has only one.
    func setPageLayout(_ mode: PageLayoutMode) {
        guard !isCollapsed else { return }
        pageContainer.switchLayout(to: mode)
    }

    @objc(zoomInShortcut) func zoomIn() { visiblePageContainer.zoomIn() }
    @objc(zoomOutShortcut) func zoomOut() { visiblePageContainer.zoomOut() }
    @objc(actualSizeShortcut) func resetZoom() { visiblePageContainer.resetZoom() }
    @objc(toggleAppearanceShortcut) func toggleAppearance() { visiblePageContainer.toggleAppearance() }

    /// Closes the page that was opened last.
    ///
    /// - Returns: `false` when no page is open.
    public func closeFrontPage() -> Bool {
        let container = visiblePageContainer
        guard let front = container.allPages.first else { return false }
        container.closePage(front)
        return true
    }

    /// Dismisses the search field that typed text goes to or, when there is
    /// none, the modal screen the shell presents. The main menu's command
    /// reaches only the first, since none can run while a modal screen is
    /// shown.
    @objc(dismissShortcut) func dismissSearchOrModal() {
        let effects = keyboardFocus.dismissEffects()
        if effects.isEmpty {
            presentedViewController?.dismiss(animated: true)
        } else {
            perform(effects)
        }
    }

    // MARK: - Keyboard focus

    private func queryFieldDidActivate() {
        perform(keyboardFocus.queryFieldDidActivate(
            pageSearchIsActive: visiblePageContainer.isSearchActive))
    }

    private func pageSearchDidActivate() {
        perform(keyboardFocus.pageSearchDidActivate(
            queryFieldIsActive: visibleQueryList.isSearchBarActive,
            queryFieldHasText: visibleQueryList.hasSearchText))
    }

    private func queryFieldDidDeactivate() {
        keyboardFocus.queryFieldDidDeactivate(
            pageSearchIsActive: visiblePageContainer.isSearchActive)
    }

    private func pageSearchDidDeactivate() {
        perform(keyboardFocus.pageSearchDidDeactivate(
            queryFieldIsActive: visibleQueryList.isSearchBarActive))
    }

    /// Carries out what the keyboard focus rules ask for, in order.
    private func perform(_ effects: [KeyboardFocusRouter.Effect]) {
        for effect in effects {
            switch effect {
            case .dismissPageSearch: visiblePageContainer.dismissSearch()
            case .dismissQueryField: visibleQueryList.dismissSearchBar()
            case .scheduleQueryRefocus: scheduleQueryRefocus()
            }
        }
    }

    /// Gives the query field the keyboard a main-queue turn later, if it is
    /// still meant to have it. A field that takes the keyboard while the
    /// other search controller is being shown or dismissed can make UIKit
    /// present one that is already being presented.
    private func scheduleQueryRefocus() {
        DispatchQueue.main.async { [weak self] in
            guard let self,
                  keyboardFocus.wantsQueryRefocus(
                      queryFieldIsActive: visibleQueryList.isSearchBarActive,
                      queryFieldHasKeyboard: visibleQueryList.isSearchBarFirstResponder) else { return }
            visibleQueryList.refocusSearchBar()
        }
    }

    // MARK: - Typing starts a query

    /// A letter that nothing else took opens the query field with that
    /// letter in it.
    open override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let commandModifiers: UIKeyModifierFlags = [.command, .control, .alternate]
        let key = presses.first?.key
        guard let text = TypeToSearchGate.initialText(
            isModalShown: presentedViewController != nil,
            isBrowsing: !isManaging,
            focus: keyboardFocus.focus,
            characters: key?.charactersIgnoringModifiers,
            hasCommandModifier: key.map { !$0.modifierFlags.intersection(commandModifiers).isEmpty } ?? false,
            queryListIsFrontmost: isCollapsed ? compactLayout.isQueryListFrontmost : columns == .query
        ) else {
            super.pressesBegan(presses, with: event)
            return
        }
        if !isCollapsed {
            show(.supplementary)
        }
        visibleQueryList.focusSearchBar(withInitialText: text)
    }

    // MARK: - Saving the window

    /// What the window shows, for the system to keep while the app is not
    /// running. The arrangement is that of the columns, also while the
    /// window is narrow. Of the scope only a collection is kept: a window
    /// that searches one source comes back with the domain's initial
    /// selection.
    public var sceneState: SceneState {
        let pages: [PageItem]
        let scope: LookupScope?
        if isCollapsed {
            let state = compactLayout.handOver()
            pages = state.pages
            scope = state.selection?.scope
        } else {
            pages = pageContainer.allPages
            scope = selection?.scope
        }
        return SceneState(
            pages: pages,
            collectionID: scope?.collectionID ?? "",
            layoutMode: pageContainer.currentLayoutMode.rawValue
        )
    }

    // MARK: - Change of width

    private func handOverToCompactLayout() {
        compactLayout.takeOver(ReaderHandOff(
            selection: selection,
            pages: pageContainer.allPages,
            currentPageIndex: pageContainer.currentPageIndex,
            tab: columns.tab
        ))
        pageContainer.stopWatchingSources()
    }

    private func takeBackFromCompactLayout() {
        let state = compactLayout.handOver()

        if let selection = state.selection {
            searchColumns(in: selection)
        }
        // A search cannot move between two search controllers.
        queryList.resetSearchState()

        // Also when there are none: the columns' own are from before.
        pageContainer.restorePages(state.pages, currentIndex: state.currentPageIndex)

        switch ReaderTabLayout.expandTarget(from: state.tab, columnsAreManaging: isManaging) {
        case .savedEntries:
            if columns != .savedEntries {
                configureColumns(for: .savedEntries)
                savedEntryList.reload()
                selectRow(of: .savedEntries)
            }
        case .history:
            if columns != .history {
                configureColumns(for: .history)
                historyList.reload()
                selectRow(of: .history)
            }
        case .management:
            // The columns still show what is managed.
            break
        case .query:
            if columns != .query {
                configureColumns(for: .query)
            }
        }
        compactLayout.pageContainer.stopWatchingSources()
    }

    // MARK: - Diagnostics

    /// Hands a diagnostic to `log`; the message is built only when `log`
    /// is set.
    private func writeLog(_ message: @autoclosure () -> String, file: String = #fileID, line: Int = #line) {
        log?(message(), file, line)
    }
}
#endif
