#if os(iOS)
import UIKit
import PadReaderCore
@testable import PadReaderUI

// The archive behind one window: a reading room whose screens, drafts and
// logbook note everything the split shell asks of them, in one order.

/// What happened in a reading room, in order.
@MainActor
final class FakeLogbook {
    private var notes: [String] = []

    var last: String? { notes.last }

    func note(_ text: String) { notes.append(text) }

    /// The notes since the last call.
    func take() -> [String] {
        defer { notes = [] }
        return notes
    }
}

/// The reading room as the split shell sees it. It has no scope of its own
/// for "everything": what it starts in is just the first shelf it has.
@MainActor
final class FakeReadingRoom: ReaderShellDomain, ReaderFlows {

    let log = FakeLogbook()
    let library: FakeLibrary
    let provider = FakePageContentProvider()
    let savedEntries = FakeSavedEntries()
    let history = FakeHistory()

    /// The spots handed out, each made once: a shelf or box keeps its spot
    /// until the archive replaces it.
    private var spots: [String: FakeSpot] = [:]
    /// Places the sidebar does not offer.
    var closedPlaces: Set<ReaderPlace> = []

    init(shelves: [SourceCollection]? = nil) {
        library = FakeLibrary()
        if let shelves { library.collections = shelves }
    }

    // MARK: Screens

    private(set) var sidebar: FakeRoomSidebar!
    private(set) var queryList: FakeRoomQueryList!
    private(set) var pageContainer: FakeRoomPages!
    private(set) var savedEntryList: FakeRoomSavedEntries!
    private(set) var historyList: FakeRoomHistory!
    private(set) var compactLayout: FakePocketLayout!
    private(set) var screens: [FlowRole: FakeRoomScreen] = [:]

    func makeSidebar() -> LibrarySidebarViewController {
        log.note("make sidebar")
        sidebar = FakeRoomSidebar(dataSource: library, strings: FakeReferenceDomain.sidebarStrings,
                                  symbols: FakeReferenceDomain.sidebarSymbols)
        sidebar.log = log
        return sidebar
    }

    func makeQueryList() -> QueryListViewController {
        log.note("make query list")
        queryList = FakeRoomQueryList(name: "list", log: log)
        return queryList
    }

    func makePageContainer() -> PageContainerViewController {
        log.note("make pages")
        pageContainer = FakeRoomPages(name: "pages", provider: provider, log: log)
        return pageContainer
    }

    func makeSavedEntryList() -> SavedEntryListViewController {
        log.note("make saved entries")
        savedEntryList = FakeRoomSavedEntries(provider: savedEntries)
        savedEntryList.log = log
        return savedEntryList
    }

    func makeHistoryList() -> HistoryListViewController {
        log.note("make history")
        historyList = FakeRoomHistory(provider: history)
        historyList.log = log
        return historyList
    }

    func makeCompactLayout() -> any ReaderCompactLayout {
        log.note("make compact layout")
        compactLayout = FakePocketLayout(provider: provider, log: log)
        return compactLayout
    }

    var flows: any ReaderFlows { self }

    func makeFlow(_ role: FlowRole, presentation: ManagementPresentation) -> (any ManagementFlow)? {
        log.note("make \(role.rawValue) \(presentation)")
        let screen = FakeRoomScreen(role: role, presentation: presentation, log: log)
        screens[role] = screen
        return screen
    }

    var collectionManagement: CollectionManagement? { nil }

    // MARK: Library

    /// The spot for `scope`, the same one until `replace(_:)`.
    func spot(_ scope: LookupScope) -> FakeSpot {
        let key = "\(scope)"
        if let spot = spots[key] { return spot }
        let spot = FakeSpot(scope)
        spots[key] = spot
        return spot
    }

    /// The archive has another object for `scope` after this call.
    func replace(_ scope: LookupScope) {
        spots["\(scope)"] = nil
    }

    var initialSelection: (any ScopeSelection)? {
        library.collections.first.map { spot(.collection($0.id)) }
    }

    func selection(for scope: LookupScope) -> (any ScopeSelection)? {
        let isHere = scope.collectionID.map { id in library.collections.contains { $0.id == id } }
            ?? scope.sourceID.map { library.sources[$0] != nil } ?? false
        return isHere ? spot(scope) : nil
    }

    /// The spots by place, noted with the place they were asked for.
    func selection(ofCollectionAt index: Int) -> (any ScopeSelection)? {
        log.note("shelf at \(index)")
        guard library.collections.indices.contains(index) else { return nil }
        return spot(.collection(library.collections[index].id))
    }

    func selection(ofSourceAt index: Int, inCollectionAt collectionIndex: Int) -> (any ScopeSelection)? {
        log.note("box at \(index) of shelf \(collectionIndex)")
        guard library.collections.indices.contains(collectionIndex) else { return nil }
        let ids = library.collections[collectionIndex].sourceIDs
        return ids.indices.contains(index) ? spot(.source(ids[index])) : nil
    }

    // MARK: Sidebar

    func destinationID(of place: ReaderPlace) -> String? {
        guard !closedPlaces.contains(place) else { return nil }
        return switch place {
        case .savedEntries: "flags"
        case .history: "readings"
        case .addSource: "delivery"
        case .newCollection: "carpenter"
        }
    }

    // MARK: Management

    /// The name the carpenter's form starts with.
    private(set) var draftName = "Unnamed"

    func beginDraft(ofCollection id: String?) {
        draftName = id == nil ? "New shelf" : "Unnamed"
        log.note("draft \(id ?? "new")")
    }

    func discardDrafts() {
        draftName = "Unnamed"
        log.note("discard drafts")
    }

    /// Boxes arrive on a delivery note.
    func flowSlot(forIncomingFile url: URL) -> FlowSlot? {
        url.pathExtension == "delivery" ? .addSource() : nil
    }

    // MARK: Records

    func recordOpened(_ page: PageItem, inSource sourceID: String, scope: LookupScope?) {
        log.note("record \(page.entry.key) in \(sourceID) from \(scope.map(Self.name) ?? "nowhere")")
    }

    static func name(_ scope: LookupScope) -> String {
        scope.collectionID ?? scope.sourceID ?? ""
    }
}

// MARK: - Screens

@MainActor
final class FakeRoomSidebar: LibrarySidebarViewController {
    var log: FakeLogbook?

    override var destinations: [SidebarDestination] {
        [FakeReferenceDomain.flags,
         SidebarDestination(id: "readings", title: "Reading log", symbol: "clock", staysSelected: true),
         FakeReferenceDomain.hours, FakeReferenceDomain.delivery, FakeReferenceDomain.carpenter]
    }

    override var isBrowsing: Bool {
        didSet { log?.note("sidebar browsing \(isBrowsing)") }
    }
    /// The sidebar asks this of itself, too; the shell does after a change
    /// of `isBrowsing`.
    override func setNeedsUpdateAllCells() {
        super.setNeedsUpdateAllCells()
        guard log?.last?.hasPrefix("sidebar browsing") == true else { return }
        log?.note("sidebar cells")
    }
    override func reloadData() {
        super.reloadData()
        log?.note("sidebar reload")
    }
    override func setActive(_ scope: LookupScope) {
        log?.note("sidebar active \(FakeReadingRoom.name(scope))")
        super.setActive(scope)
    }
    override func selectDestination(_ id: String) {
        log?.note("sidebar row \(id)")
        super.selectDestination(id)
    }
    override func deselect(_ items: [LibrarySidebarItem]) {
        log?.note("sidebar deselect \(items.map { "\($0.id)@\($0.section)" })")
        super.deselect(items)
    }
}

/// A query list whose field is only pretended to be active, so a test says
/// what the two fields are doing.
@MainActor
final class FakeRoomQueryList: QueryListViewController {
    private let name: String
    private let log: FakeLogbook
    /// The spots it was told to search, in order.
    private(set) var loaded: [FakeSpot] = []

    var fieldIsActive = false
    var fieldHasText = false
    var fieldHasKeyboard = false

    init(name: String, log: FakeLogbook) {
        self.name = name
        self.log = log
        super.init(history: FakeHistory())
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func load(_ selection: any ScopeSelection) {
        guard let spot = selection as? FakeSpot else { return }
        loaded.append(spot)
        log.note("\(name) load \(FakeReadingRoom.name(spot.scope))")
    }
    /// Where an entry counts as found, if not in the spot searched last.
    var countsAsFoundIn: LookupScope?
    override var recordedScope: LookupScope? { countsAsFoundIn ?? loaded.last?.scope }

    override var isSearchBarActive: Bool { fieldIsActive }
    override var hasSearchText: Bool { fieldHasText }
    override var isSearchBarFirstResponder: Bool { fieldHasKeyboard }
    override func focusSearchBar() { log.note("\(name) focus") }
    override func focusSearchBar(withInitialText text: String) { log.note("\(name) focus '\(text)'") }
    override func dismissSearchBar() { log.note("\(name) dismiss field") }
    override func refocusSearchBar() { log.note("\(name) refocus") }
    override func resetSearchState() { log.note("\(name) reset search") }
}

/// Pages that are kept but never drawn.
@MainActor
final class FakeRoomPages: PageContainerViewController {
    private let name: String
    private let logbook: FakeLogbook
    var searchIsActive = false
    /// The index of the page a test says the reader is on.
    var readerIsOn: Int?

    init(name: String, provider: any PageContentProvider, log: FakeLogbook) {
        self.name = name
        logbook = log
        super.init(provider: provider, environment: FakePageEnvironment(), pageLimit: 10, appearance: .system)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var lookupScope: LookupScope? {
        didSet { logbook.note("\(name) scope \(lookupScope.map(FakeReadingRoom.name) ?? "none")") }
    }
    override var currentPageIndex: Int { readerIsOn ?? super.currentPageIndex }
    override var isSearchActive: Bool { searchIsActive }
    override func dismissSearch() { logbook.note("\(name) dismiss search") }

    override func openPage(_ page: PageItem, animated: Bool) {
        logbook.note("\(name) open \(page.entry.key)\(animated ? " animated" : "")")
        super.openPage(page, animated: animated)
    }
    override func closePage(_ page: PageItem) {
        logbook.note("\(name) close \(page.entry.key)")
        super.closePage(page)
    }
    override func restorePages(_ pages: [PageItem], currentIndex: Int) {
        logbook.note("\(name) restore \(pages.map(\.entry.key)) at \(currentIndex)")
        super.restorePages(pages, currentIndex: currentIndex)
    }
    override func stopWatchingSources() {
        logbook.note("\(name) stop watching")
        super.stopWatchingSources()
    }
    override func switchLayout(to mode: PageLayoutMode) { logbook.note("\(name) layout \(mode)") }
    override func zoomIn() { logbook.note("\(name) zoom in") }
    override func zoomOut() { logbook.note("\(name) zoom out") }
    override func resetZoom() { logbook.note("\(name) reset zoom") }
    override func toggleAppearance() { logbook.note("\(name) toggle appearance") }
}

@MainActor
final class FakeRoomSavedEntries: SavedEntryListViewController {
    var log: FakeLogbook?
    private var isLoading = false
    override func viewDidLoad() {
        isLoading = true
        super.viewDidLoad()
        isLoading = false
    }
    /// Not noted while the view loads: that is the list's own doing.
    override func reload() {
        if !isLoading { log?.note("saved entries reload") }
        super.reload()
    }
}

@MainActor
final class FakeRoomHistory: HistoryListViewController {
    var log: FakeLogbook?
    private var isLoading = false
    override func viewDidLoad() {
        isLoading = true
        super.viewDidLoad()
        isLoading = false
    }
    /// Not noted while the view loads: that is the list's own doing.
    override func reload() {
        if !isLoading { log?.note("history reload") }
        super.reload()
    }
}

/// A management screen that reports what a test tells it to.
@MainActor
final class FakeRoomScreen: UIViewController, ManagementFlow {
    let role: FlowRole
    let presentation: ManagementPresentation
    var onFinished: ((FlowOutcome) -> Void)?
    private let log: FakeLogbook

    init(role: FlowRole, presentation: ManagementPresentation, log: FakeLogbook) {
        self.role = role
        self.presentation = presentation
        self.log = log
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func present(_ slot: FlowSlot) {
        let stray = slot.role == role ? nil : "meant for \(slot.role.rawValue)"
        let details = [slot.targetID, slot.pendingName, stray].compactMap { $0 }
        log.note(([role.rawValue, "shows", slot.kind.rawValue] + details).joined(separator: " "))
    }
    func handleIncomingFile(_ url: URL) -> Bool {
        log.note("\(role.rawValue) takes \(url.lastPathComponent)")
        return true
    }
}

/// The layout for a narrow window: it does nothing but note and keep.
@MainActor
final class FakePocketLayout: UIViewController, ReaderCompactLayout {
    private let log: FakeLogbook
    let list: FakeRoomQueryList
    let pages: FakeRoomPages
    /// What it hands over.
    var state = ReaderHandOff(selection: nil, pages: [], currentPageIndex: 0, tab: .query)
    /// What it took over last.
    private(set) var takenOver: ReaderHandOff?
    var isQueryListFrontmost = true

    init(provider: any PageContentProvider, log: FakeLogbook) {
        self.log = log
        list = FakeRoomQueryList(name: "pocket list", log: log)
        pages = FakeRoomPages(name: "pocket pages", provider: provider, log: log)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    var queryList: QueryListViewController { list }
    var pageContainer: PageContainerViewController { pages }

    func takeOver(_ state: ReaderHandOff) {
        takenOver = state
        self.state = state
        let scope = state.selection.map { FakeReadingRoom.name($0.scope) } ?? "nothing"
        let tab = state.tab.map { "\($0)" } ?? "no tab"
        log.note("pocket takes over \(scope), \(state.pages.map(\.entry.key)) at \(state.currentPageIndex), \(tab)")
    }
    func handOver() -> ReaderHandOff {
        log.note("pocket hands over")
        return state
    }
    func showQueryList() { log.note("pocket query list") }
    func search(in selection: any ScopeSelection) {
        log.note("pocket search \(FakeReadingRoom.name(selection.scope))")
        state = ReaderHandOff(selection: selection, pages: state.pages, currentPageIndex: state.currentPageIndex,
                              tab: .query)
    }
    func focusQueryField(typing text: String?) { log.note("pocket focus \(text.map { "'\($0)'" } ?? "empty")") }
    func openEntry(_ opening: QueryOpening) { log.note("pocket entry \(opening.entry.key)") }
    func showPage(_ page: PageItem, animated: Bool) {
        log.note("pocket page \(page.entry.key)\(animated ? " animated" : "")")
    }
    func showSavedEntries() { log.note("pocket saved entries") }
    func showHistory() { log.note("pocket history") }
    func openIncomingFile(_ url: URL, in slot: FlowSlot) {
        log.note("pocket file \(url.lastPathComponent) in \(slot.kind.rawValue)")
    }
}

// MARK: - The shell

/// The reading room's shell. It notes the columns UIKit is asked to change
/// or show, and the hooks.
@MainActor
final class FakeRoomShell: ReaderSplitViewController {
    private let book: FakeLogbook

    init(room: FakeReadingRoom, restoring state: SceneState = SceneState(pages: [], collectionID: "", layoutMode: 0)) {
        book = room.log
        super.init(domain: room, restoring: state)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func offerSetup() { book.note("offer setup") }
    override func openDestination(_ destination: SidebarDestination) { book.note("open \(destination.id)") }

    override func setViewController(_ controller: UIViewController?, for column: UISplitViewController.Column) {
        book.note("\(Self.name(column)) = \(controller.map(name(of:)) ?? "nil")")
        super.setViewController(controller, for: column)
    }
    override func show(_ column: UISplitViewController.Column) {
        book.note("show \(Self.name(column))")
        super.show(column)
    }

    /// Makes the split view say it is collapsed while its width is still
    /// the wide one, as while a scene is being arranged.
    var pretendsToBeCollapsed = false
    override var isCollapsed: Bool { pretendsToBeCollapsed || super.isCollapsed }

    // MARK: Modal screens

    // UIKit finishes no presentation in a package test bundle, so the shell
    // keeps its modal screen itself.

    private var modal: UIViewController?
    private(set) var presentedWithAnimation: Bool?
    private var afterDismissing: (() -> Void)?

    override var presentedViewController: UIViewController? { modal }
    override func present(_ controller: UIViewController, animated: Bool, completion: (() -> Void)? = nil) {
        modal = controller
        presentedWithAnimation = animated
        Self.presenting = self
        completion?()
    }

    /// The shell whose modal screen came last.
    private weak static var presenting: FakeRoomShell?

    /// `controller` was told to go. Returns `false` when no shell here has
    /// it as its modal screen.
    @discardableResult
    static func dismissed(_ controller: UIViewController, completion: (() -> Void)?) -> Bool {
        guard let presenting, presenting.modal === controller else { return false }
        presenting.afterDismissing = completion
        return true
    }

    /// The modal screen is gone, a while after it was told to go.
    func finishDismissing() {
        modal = nil
        afterDismissing?()
        afterDismissing = nil
    }

    private static func name(_ column: UISplitViewController.Column) -> String {
        switch column {
        case .primary: "first"
        case .supplementary: "second"
        case .secondary: "third"
        case .compact: "compact"
        default: "other"
        }
    }

    private func name(of controller: UIViewController) -> String {
        switch controller {
        case is LibrarySidebarViewController: "sidebar"
        case is QueryListViewController: "query list"
        case is PageContainerViewController: "pages"
        case is SavedEntryListViewController: "saved entries"
        case is HistoryListViewController: "history"
        case let screen as FakeRoomScreen: screen.role.rawValue
        case is FakePocketLayout: "pocket"
        default: "\(type(of: controller))"
        }
    }
}
#endif
