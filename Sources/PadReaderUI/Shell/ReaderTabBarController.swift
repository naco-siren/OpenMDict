//
//  ReaderTabBarController.swift
//  PadReaderUI
//
//  The compact layout of a reader's window: a tab for the query, the saved
//  entries, the history and the management screens, each a navigation
//  stack over its own list, and the library sidebar, which slides over
//  them.
//
//  The split shell shows it while the window is narrow, hands it what the
//  columns showed and takes back what it shows. It has its own lists,
//  pages and management screens; it shares nothing on screen with the
//  columns.
//
//  Why: a tab bar has other rules than columns. A screen is pushed instead
//  of swapped in, a tap in the sidebar has to close it first, and leaving
//  an editor leads back to the tab the user came from.
//

#if os(iOS)
import Combine
import PadReaderCore
import UIKit

/// The compact layout. Apps do not see it: they answer for it through their
/// `ReaderShellDomain` and the hooks of the split shell.
///
/// UIKit can load the view while `super.init` runs, so everything
/// `viewDidLoad` needs is an argument of the initializer.
@MainActor
class ReaderTabBarController: UITabBarController {

    // MARK: Screens

    /// The list of the query tab, under the library sidebar's button.
    let queryList: QueryListViewController
    let savedEntryList: SavedEntryListViewController
    let historyList: HistoryListViewController
    let managementList: DestinationListViewController
    /// The pages of the query tab. An entry opened from the saved entries
    /// or the history gets a container of its own on that tab.
    let pageContainer: PageContainerViewController

    private lazy var queryStack = makeStack(of: queryList, for: .query)
    private lazy var savedEntryStack = makeStack(of: savedEntryList, for: .savedEntries)
    private lazy var historyStack = makeStack(of: historyList, for: .history)
    private lazy var managementStack = makeStack(of: managementList, for: .management)

    private(set) lazy var librarySidebar: LibrarySidebarViewController = {
        let sidebar = domain.makeSidebar()
        sidebar.isCompactSidebarMode = true
        return sidebar
    }()
    /// Made when the view loads.
    private(set) var overlay: SidebarOverlay?

    private lazy var screens = ManagementScreens(flows: domain.flows, presentation: .pushed)
    private let workIndicator = WorkIndicatorPresenter()

    // MARK: State

    private let domain: any ReaderShellDomain
    private let openDestination: (SidebarDestination, UINavigationController) -> Void
    private let tabLayout: ReaderTabLayout

    /// What the query list searches in; nil until there is something.
    private(set) var selection: (any ScopeSelection)?
    /// Whether the columns handed something over. The query list then
    /// searches with the window's shared session.
    private var hasTakenOver = false
    /// The tab of a hand-over that came before the view loaded.
    private var pendingTab: ReaderTab?
    /// Whether the management screen on the stack was opened from the
    /// sidebar. Leaving it then leads to the query tab, where the user came
    /// from, and not to the list of the management tab.
    private var returnsToQueryAfterEditing = false
    private var initialSelectionWait: AnyCancellable?

    /// - Parameters:
    ///   - domain: Asked for the lists and the pages at once, and for the
    ///     sidebar and the management screens when the view loads.
    ///   - openDestination: Called for a destination that is not one of the
    ///     shell's own places, with the stack of the management tab.
    init(
        domain: any ReaderShellDomain,
        openDestination: @escaping (SidebarDestination, UINavigationController) -> Void
    ) {
        self.domain = domain
        self.openDestination = openDestination
        tabLayout = domain.tabLayout
        queryList = domain.makeQueryList()
        savedEntryList = domain.makeSavedEntryList()
        historyList = domain.makeHistoryList()
        managementList = domain.makeManagementList()
        pageContainer = domain.makePageContainer(servesCompactLayout: true)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        delegate = self

        // A window that starts narrow without pages is handed nothing.
        if !hasTakenOver {
            domain.attachSession(to: queryList, isShared: false)
        }

        managementStack.delegate = self
        viewControllers = tabLayout.tabs.map { stack(of: $0) }

        addSidebarButton()
        overlay = makeOverlay()
        followQueryTab()
        followEntryLists()
        followSidebar()
        followManagement()

        if let tab = pendingTab {
            showTab(tab)
            pendingTab = nil
        }

        if selection == nil {
            if let initial = domain.initialSelection {
                load(initial)
            } else {
                waitForInitialSelection()
            }
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // A turn later, when the views have settled.
        DispatchQueue.main.async { [weak self] in
            self?.focusQueryFieldAutomatically()
        }
    }

    /// The library can be empty at launch and fill later. The first
    /// selection that comes is loaded, unless the user has chosen one by
    /// then.
    private func waitForInitialSelection() {
        initialSelectionWait = domain.initialSelectionUpdates
            .first()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] initial in
                guard let self, selection == nil else { return }
                load(initial)
            }
    }

    /// Searches in `selection` and leaves the tab as it is.
    private func load(_ selection: any ScopeSelection) {
        self.selection = selection
        queryList.load(selection)
    }

    // MARK: - Tabs

    private func makeStack(of root: UIViewController, for tab: ReaderTab) -> UINavigationController {
        let stack = makeStack(root: root)
        // The query list has a field below its title and keeps that small.
        if tab != .query {
            stack.navigationBar.prefersLargeTitles = true
        }
        stack.tabBarItem = domain.makeTabBarItem(for: tab)
        return stack
    }

    /// Package tests put a recording stack here.
    func makeStack(root: UIViewController) -> UINavigationController {
        UINavigationController(rootViewController: root)
    }

    private func stack(of tab: ReaderTab) -> UINavigationController {
        switch tab {
        case .query: queryStack
        case .savedEntries: savedEntryStack
        case .history: historyStack
        case .management: managementStack
        }
    }

    /// The tab in front, or nil when none is selected.
    private var frontTab: ReaderTab? { tabLayout.tab(at: selectedIndex) }

    /// Brings `tab` in front as it is, if the layout has it.
    private func selectTab(_ tab: ReaderTab) {
        guard let index = tabLayout.index(of: tab) else { return }
        selectedIndex = index
    }

    /// Brings `tab` in front, with its entries read again.
    private func showTab(_ tab: ReaderTab) {
        selectTab(tab)
        switch tab {
        case .savedEntries: savedEntryList.reload()
        case .history: historyList.reload()
        case .query, .management: break
        }
    }

    // MARK: - Sidebar

    private func addSidebarButton() {
        queryList.navigationItem.leftBarButtonItem = UIBarButtonItem(
            image: UIImage(systemName: "sidebar.left"), style: .plain,
            target: self, action: #selector(toggleLibrarySidebar))
    }

    /// Package tests put a panel here whose slides they end themselves.
    func makeOverlay() -> SidebarOverlay {
        SidebarOverlay(content: librarySidebar, over: view)
    }

    @objc private func toggleLibrarySidebar() {
        guard let overlay else { return }
        if overlay.isVisible {
            overlay.hide()
        } else {
            if let selection {
                librarySidebar.setActive(selection.scope)
            }
            overlay.show()
        }
    }

    private func followSidebar() {
        librarySidebar.onCollectionSelected = { [weak self] id in self?.pick(.collection(id)) }
        librarySidebar.onSourceSelected = { [weak self] id in self?.pick(.source(id)) }
        librarySidebar.onSourceInfoSelected = { [weak self] id in self?.showSourceDetail(id) }
        librarySidebar.onCollectionInfoSelected = { [weak self] id in self?.showCollectionDetail(id) }
        librarySidebar.onDestinationSelected = { [weak self] destination in
            guard let self else { return }
            if !destination.isOutsideApp {
                overlay?.hide()
            }
            open(destination, fromSidebar: true)
        }
    }

    /// Searches in what the user tapped in the sidebar. The sidebar stays
    /// when the library has nothing under that id.
    private func pick(_ scope: LookupScope) {
        guard let selection = domain.selection(for: scope) else { return }
        overlay?.hide()
        search(in: selection)
    }

    // MARK: - Query tab

    private func followQueryTab() {
        queryList.onOpen = { [weak self] opening in self?.open(opening) }
        queryList.onViewAllHistory = { [weak self] in self?.showHistory() }
        pageContainer.onPagesEmptied = { [weak self] in
            self?.queryStack.popToRootViewController(animated: true)
        }
        pageContainer.onJumpSearchFallback = { [weak self] text in
            guard let self else { return }
            // The pages are in the query tab: it need not be selected.
            showQueryList()
            queryList.focusSearchBar(withInitialText: text)
        }
    }

    /// Opens an entry over the query list and records it under what the
    /// list searches.
    private func open(_ opening: QueryOpening) {
        let page = pageContainer.provider.page(for: opening.entry, sourceTitle: opening.sourceTitle)
        openInQueryTab(page, animated: true)
        let scope = queryList.recordedScope
        pageContainer.lookupScope = scope
        domain.recordOpened(page, inSource: opening.entry.sourceID, scope: scope)
    }

    /// Opens `page` among the pages of the query tab, which come up first
    /// when they are not over the query list.
    private func openInQueryTab(_ page: PageItem, animated: Bool) {
        if pageContainer.parent == nil || queryStack.viewControllers.last !== pageContainer {
            pageContainer.openPage(page, animated: false)
            queryStack.pushViewController(pageContainer, animated: animated)
        } else {
            pageContainer.openPage(page, animated: animated)
        }
    }

    /// Activates the query field if the query list is what the user sees
    /// and the domain wants that without a tap.
    func focusQueryFieldAutomatically() {
        guard domain.focusesQueryFieldAutomatically, isQueryListFrontmost else { return }
        queryList.focusSearchBar()
    }

    /// Runs `block` after `delay` seconds. Package tests decide when.
    func runLater(after delay: TimeInterval, _ block: @escaping @MainActor () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { block() }
    }

    // MARK: - Saved entries and history

    private func followEntryLists() {
        savedEntryList.onSelect = { [weak self] row in self?.open(row, onTab: .savedEntries) }
        historyList.onSelect = { [weak self] row in self?.open(row, onTab: .history) }
    }

    /// Pushes the entry of `row` on `tab`, its list's own, in pages of its
    /// own, and records it as opened from no scope.
    private func open(_ row: EntryRow, onTab tab: ReaderTab) {
        guard row.isSourceAvailable else { return }
        let stack = self.stack(of: tab)
        let page = pageContainer.provider.page(for: row.entry, sourceTitle: row.sourceTitle)
        let container = domain.makePageContainer(servesCompactLayout: false)
        container.onPagesEmptied = { [weak stack] in
            stack?.popViewController(animated: true)
        }
        container.onJumpSearchFallback = { [weak self] text in
            self?.focusQueryField(typing: text)
        }
        container.openPage(page, animated: false)
        stack.pushViewController(container, animated: true)
        domain.recordOpened(page, inSource: row.entry.sourceID, scope: nil)
    }

    // MARK: - Management tab

    private func followManagement() {
        managementList.onSelect = { [weak self] destination in
            self?.open(destination, fromSidebar: false)
        }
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

    /// - Parameter fromSidebar: Whether the row is one of the sidebar and
    ///   not of the management list, which is in front when it is tapped.
    private func open(_ destination: SidebarDestination, fromSidebar: Bool) {
        guard let place = domain.place(of: destination) else {
            openDestination(destination, managementStack)
            return
        }
        switch place {
        case .savedEntries:
            showSavedEntries()
        case .history:
            showHistory()
        case .addSource:
            if fromSidebar { showManagementList() }
            pushSourceForm(.addSource())
        case .newCollection:
            if fromSidebar { showManagementList() }
            pushCollectionForm()
        }
    }

    /// Selects the tab before it pops: the pop can lead back to the query
    /// tab when the user left an editor that was opened from the sidebar.
    private func showManagementList() {
        selectTab(.management)
        managementStack.popToRootViewController(animated: false)
    }

    /// The one way the form that adds a source gets on the stack.
    private func pushSourceForm(_ slot: FlowSlot) {
        screens.fillSourceForm(slot)
        showOnManagementStack(screens.source)
    }

    private func pushCollectionForm() {
        domain.beginDraft(ofCollection: nil)
        screens.fillCollectionForm(name: domain.draftName)
        showOnManagementStack(screens.collection)
    }

    /// Shows one of the four management screens over the management list.
    ///
    /// There is one of each, and UIKit raises an exception when a screen is
    /// pushed that is already on the stack, as when a file is opened with
    /// the app while the form that adds a source is showing. The stack goes
    /// back to the screen then.
    private func showOnManagementStack(_ screen: UIViewController) {
        if managementStack.viewControllers.contains(screen) {
            managementStack.popToViewController(screen, animated: true)
        } else {
            managementStack.pushViewController(screen, animated: true)
        }
    }

    private func showSourceDetail(_ id: String) {
        managementStack.popToRootViewController(animated: false)
        screens.fillSourceDetail(id)
        slideToManagement(showing: screens.source)
    }

    /// The pop comes before the draft begins: it can drop the draft of the
    /// screen it takes away.
    private func showCollectionDetail(_ id: String) {
        managementStack.popToRootViewController(animated: false)
        if librarySidebar.collection(id)?.isDefault == true {
            screens.fillDefaultCollectionDetail(id)
        } else {
            domain.beginDraft(ofCollection: id)
            screens.fillCollectionDetail(id)
        }
        slideToManagement(showing: screens.collection)
    }

    /// Puts `screen` on the stack of the management tab while the sidebar
    /// still covers it, and selects the tab once the sidebar is gone: UIKit
    /// drops a change of tab during the slide.
    private func slideToManagement(showing screen: UIViewController) {
        // The user does not come from the management list, so the back
        // button does not name it.
        managementList.navigationItem.backButtonTitle = " "
        managementStack.pushViewController(screen, animated: false)
        overlay?.hide { [weak self] in
            guard let self else { return }
            returnsToQueryAfterEditing = true
            selectTab(.management)
        }
    }

    private func sourceScreenReported(_ report: FlowReport) {
        switch report.kind {
        case .dismissed, .sourceEdited, .sourceDeleted:
            managementStack.popToRootViewController(animated: true)

        case .showSecondary:
            guard let slot = report.slot else { return }
            screens.attachments.present(slot)
            showOnManagementStack(screens.attachments)

        case .prepareSecondary:
            guard let slot = report.slot else { return }
            screens.attachments.present(slot)

        case .workStarted:
            workIndicator.show(report.message ?? "", over: self)

        case .workFailed:
            workIndicator.hide()

        case .sourceAdded:
            workIndicator.hide { [weak self] in
                guard let self else { return }
                managementStack.popToRootViewController(animated: false)
                if let selection = domain.selection(for: .source(report.id)) {
                    search(in: selection)
                }
            }

        case .collectionCreated, .collectionChanged, .collectionDeleted:
            break
        }
    }

    private func collectionScreenReported(_ report: FlowReport) {
        switch report.kind {
        case .dismissed:
            // The way back to the query tab follows from the pop.
            domain.discardCollectionDraft()
            managementStack.popToRootViewController(animated: true)

        case .showSecondary:
            // The members were given their slot with the collection.
            showOnManagementStack(screens.members)

        case .collectionCreated:
            returnsToQueryAfterEditing = false
            managementStack.popToRootViewController(animated: false)
            if let selection = domain.selection(for: .collection(report.id)) {
                search(in: selection)
            }

        case .collectionDeleted:
            // The user stays in the management tab.
            returnsToQueryAfterEditing = false
            managementStack.popToRootViewController(animated: true)

        case .collectionChanged, .sourceAdded, .sourceEdited, .sourceDeleted,
             .prepareSecondary, .workStarted, .workFailed:
            break
        }
    }

    /// The attachments and the members report only that they were
    /// dismissed, and only a placeholder does.
    private func sideScreenReported(_ report: FlowReport) {
        guard report.kind == .dismissed else { return }
        managementStack.popToRootViewController(animated: true)
    }

    // MARK: - Hand-over

    /// Replaces what the query tab shows with `state`, also with an empty
    /// list of pages, and selects its tab. The split shell calls it just
    /// before the layout shows, or once a window has appeared narrow, and
    /// either way it can come before the view loads.
    func takeOver(_ state: ReaderHandOff) {
        selection = state.selection
        hasTakenOver = true
        domain.attachSession(to: queryList, isShared: true)
        pageContainer.restorePages(state.pages, currentIndex: state.currentPageIndex)
        if state.pages.isEmpty {
            showQueryList()
        } else if queryStack.viewControllers.last !== pageContainer {
            queryStack.pushViewController(pageContainer, animated: false)
        }
        if let tab = state.tab {
            if isViewLoaded {
                showTab(tab)
            } else {
                pendingTab = tab
            }
        }
        if let selection {
            queryList.load(selection)
        }
        // A query that is being typed does not go from one field to the
        // other: both start empty.
        if queryList.isViewLoaded {
            queryList.resetSearchState()
        }
    }

    /// What the layout shows now. Only reads: the split shell also calls it
    /// whenever the state of a narrow window is saved.
    func handOver() -> ReaderHandOff {
        ReaderHandOff(selection: selection, pages: pageContainer.allPages,
                      currentPageIndex: pageContainer.currentPageIndex, tab: frontTab)
    }

    // MARK: - Commands

    /// Whether the query list is what the user sees, not a page over it or
    /// another tab.
    var isQueryListFrontmost: Bool {
        frontTab == .query && queryStack.topViewController === queryList
    }

    /// Goes back to the query list in its tab, without selecting the tab.
    func showQueryList() {
        queryStack.popToRootViewController(animated: false)
    }

    /// Searches in `selection`, with the query list in front.
    func search(in selection: any ScopeSelection) {
        self.selection = selection
        selectTab(.query)
        showQueryList()
        queryList.load(selection)
    }

    /// Brings the query list in front and activates its field, with `text`
    /// in it when there is one.
    func focusQueryField(typing text: String?) {
        selectTab(.query)
        showQueryList()
        if let text {
            queryList.focusSearchBar(withInitialText: text)
        } else {
            queryList.focusSearchBar()
        }
    }

    /// Opens an entry in front, as the query list does for a tapped row,
    /// and records it.
    func openEntry(_ opening: QueryOpening) {
        selectTab(.query)
        open(opening)
    }

    /// Opens a page in front. Records nothing.
    func showPage(_ page: PageItem, animated: Bool) {
        selectTab(.query)
        openInQueryTab(page, animated: animated)
    }

    /// Brings the saved entries in front, read again.
    func showSavedEntries() { showTab(.savedEntries) }

    /// Brings the history in front, read again.
    func showHistory() { showTab(.history) }

    /// Brings the source screen in front with `slot`, and hands it the file
    /// a main-queue turn later, once it is on the stack.
    func openIncomingFile(_ url: URL, in slot: FlowSlot) {
        selectTab(.management)
        if isViewLoaded {
            pushSourceForm(slot)
        }
        DispatchQueue.main.async { [weak self] in
            self?.screens.source.handleIncomingFile(url)
        }
    }
}

// MARK: - UINavigationControllerDelegate

extension ReaderTabBarController: UINavigationControllerDelegate {

    /// The management list is about to show again after an editor that was
    /// opened from the sidebar, whichever way the user left it. The query
    /// tab is selected now, before the list becomes visible.
    func navigationController(
        _ navigationController: UINavigationController,
        willShow viewController: UIViewController,
        animated: Bool
    ) {
        guard navigationController === managementStack, returnsToQueryAfterEditing,
              !(viewController is any ManagementFlow) else { return }
        returnsToQueryAfterEditing = false
        managementList.navigationItem.backButtonTitle = nil
        domain.discardCollectionDraft()
        selectTab(.query)
    }
}

// MARK: - UITabBarControllerDelegate

extension ReaderTabBarController: UITabBarControllerDelegate {

    /// A tap on the query tab while its pages are in front: UIKit goes back
    /// to the query list, whose field is activated once it has arrived.
    func tabBarController(
        _ tabBarController: UITabBarController,
        shouldSelect viewController: UIViewController
    ) -> Bool {
        if viewController === queryStack, selectedViewController === queryStack,
           queryStack.topViewController !== queryList, domain.focusesQueryFieldAutomatically {
            runLater(after: 0.4) { [weak self] in
                guard let self, queryStack.topViewController === queryList else { return }
                queryList.focusSearchBar()
            }
        }
        return true
    }
}
#endif
