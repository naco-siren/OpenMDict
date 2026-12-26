#if os(iOS)
import Combine
import UIKit
import PadReaderCore
@testable import PadReaderUI

// The archive behind one window: a reading room whose screens, drafts and
// logbook note everything the shells ask of them, in one order.

/// What happened in a reading room, in order.
@MainActor
final class FakeLogbook {
    private var notes: [String] = []
    private var isQuiet = false

    var last: String? { notes.last }

    func note(_ text: String) {
        if !isQuiet { notes.append(text) }
    }

    /// Notes nothing that happens in `work`.
    func quietly<T>(_ work: () -> T) -> T {
        let wasQuiet = isQuiet
        isQuiet = true
        defer { isQuiet = wasQuiet }
        return work()
    }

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

    // The screens of the columns. The compact layout, the archive's pocket
    // edition, has its own.
    private(set) var sidebar: FakeRoomSidebar!
    private(set) var queryList: FakeRoomQueryList!
    private(set) var pageContainer: FakeRoomPages!
    private(set) var savedEntryList: FakeRoomSavedEntries!
    private(set) var historyList: FakeRoomHistory!
    private(set) var screens: [FlowRole: FakeRoomScreen] = [:]

    /// Weak, as it holds the room; its shell or its test keeps it.
    weak var compactLayout: FakePocketLayout!
    private(set) var pushedScreens: [FlowRole: FakeRoomScreen] = [:]
    /// The pages of single entries, in the order they were asked for.
    private(set) var looseSheets: [FakeRoomPages] = []

    /// Whether the pocket is asking for its screens now.
    var isFittingPocket = false
    /// Whether what the pocket does is noted step by step, or, as the split
    /// shell sees it, as one line for each call.
    var tellsPocketDetails = false

    private func name(_ screen: String) -> String { isFittingPocket ? "pocket " + screen : screen }

    func makeSidebar() -> LibrarySidebarViewController {
        log.note("make \(name("sidebar"))")
        let made = FakeRoomSidebar(dataSource: library, strings: FakeReferenceDomain.sidebarStrings,
                                   symbols: FakeReferenceDomain.sidebarSymbols)
        made.log = log
        made.name = name("sidebar")
        if !isFittingPocket { sidebar = made }
        return made
    }

    func makeQueryList() -> QueryListViewController {
        log.note("make \(name("query list"))")
        let made = FakeRoomQueryList(name: name("list"), log: log)
        if !isFittingPocket { queryList = made }
        return made
    }

    func makePageContainer(servesCompactLayout: Bool) -> PageContainerViewController {
        let isLoose = !servesCompactLayout && compactLayout != nil
        let made = FakeRoomPages(name: isLoose ? "loose sheet" : name("pages"), provider: provider, log: log,
                                 servesCompactLayout: servesCompactLayout)
        log.note("make \(isLoose ? "loose sheet" : name("pages"))")
        if isLoose {
            looseSheets.append(made)
        } else if !servesCompactLayout {
            pageContainer = made
        }
        return made
    }

    func makeSavedEntryList() -> SavedEntryListViewController {
        log.note("make \(name("saved entries"))")
        let made = FakeRoomSavedEntries(provider: savedEntries)
        made.log = log
        made.name = name("saved entries")
        if !isFittingPocket { savedEntryList = made }
        return made
    }

    func makeHistoryList() -> HistoryListViewController {
        log.note("make \(name("history"))")
        let made = FakeRoomHistory(provider: history)
        made.log = log
        made.name = name("history")
        if !isFittingPocket { historyList = made }
        return made
    }

    func makeManagementList() -> DestinationListViewController {
        log.note("make \(name("desk"))")
        return FakeRoomDesk(title: "Desk")
    }

    func attachSession(to list: QueryListViewController, isShared: Bool) {
        let name = (list as? FakeRoomQueryList)?.name ?? "?"
        log.note("\(name) gets \(isShared ? "the shared" : "its own") session")
    }

    // MARK: Tabs

    /// Not in the order any app has them, so an index in place of a name is
    /// noticed.
    var tabLayout = ReaderTabLayout(tabs: [.history, .query, .management, .savedEntries])

    func makeTabBarItem(for tab: ReaderTab) -> UITabBarItem {
        log.note("make item \(tab)")
        return UITabBarItem(title: "\(tab)", image: nil, selectedImage: nil)
    }

    var focusesQueryFieldAutomatically = false

    var flows: any ReaderFlows { self }

    func makeFlow(_ role: FlowRole, presentation: ManagementPresentation) -> (any ManagementFlow)? {
        log.note("make \(role.rawValue) \(presentation)")
        let screen = FakeRoomScreen(role: role, presentation: presentation, log: log)
        if presentation == .pushed {
            pushedScreens[role] = screen
        } else {
            screens[role] = screen
        }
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

    /// Where a window starts when that is not the first shelf.
    var startingPoint: LookupScope?

    var initialSelection: (any ScopeSelection)? {
        startingPoint.map(spot) ?? library.collections.first.map { spot(.collection($0.id)) }
    }

    /// Sends what a bare archive can be searched in once it is filled.
    let arrivals = PassthroughSubject<FakeSpot, Never>()

    var initialSelectionUpdates: AnyPublisher<any ScopeSelection, Never> {
        arrivals.map { $0 }.eraseToAnyPublisher()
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

    func discardCollectionDraft() {
        draftName = "Unnamed"
        log.note("discard shelf draft")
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
    var name = "sidebar"

    override var destinations: [SidebarDestination] {
        [FakeReferenceDomain.flags,
         SidebarDestination(id: "readings", title: "Reading log", symbol: "clock", staysSelected: true),
         FakeReferenceDomain.hours, FakeReferenceDomain.delivery, FakeReferenceDomain.carpenter]
    }

    override var isBrowsing: Bool {
        didSet { log?.note("\(name) browsing \(isBrowsing)") }
    }
    /// The sidebar asks this of itself, too; the shell does after a change
    /// of `isBrowsing`.
    override func setNeedsUpdateAllCells() {
        super.setNeedsUpdateAllCells()
        guard log?.last?.hasPrefix("\(name) browsing") == true else { return }
        log?.note("\(name) cells")
    }
    override func reloadData() {
        super.reloadData()
        log?.note("\(name) reload")
    }
    override func setActive(_ scope: LookupScope) {
        log?.note("\(name) active \(FakeReadingRoom.name(scope))")
        super.setActive(scope)
    }
    override func selectDestination(_ id: String) {
        log?.note("\(name) row \(id)")
        super.selectDestination(id)
    }
    override func deselect(_ items: [LibrarySidebarItem]) {
        log?.note("\(name) deselect \(items.map { "\($0.id)@\($0.section)" })")
        super.deselect(items)
    }
}

/// The desk in the pocket: the reading room's places as a list.
@MainActor
final class FakeRoomDesk: DestinationListViewController {
    override var destinations: [SidebarDestination] { FakeReferenceDomain.destinations }
}

/// A query list whose field is only pretended to be active, so a test says
/// what the two fields are doing.
@MainActor
final class FakeRoomQueryList: QueryListViewController {
    let name: String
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

    init(name: String, provider: any PageContentProvider, log: FakeLogbook, servesCompactLayout: Bool) {
        self.name = name
        logbook = log
        super.init(provider: provider, environment: FakePageEnvironment(), pageLimit: 10, appearance: .system,
                   servesCompactLayout: servesCompactLayout)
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
    var name = "saved entries"
    private var isLoading = false
    override func viewDidLoad() {
        isLoading = true
        super.viewDidLoad()
        isLoading = false
    }
    /// Not noted while the view loads: that is the list's own doing.
    override func reload() {
        if !isLoading { log?.note("\(name) reload") }
        super.reload()
    }
}

@MainActor
final class FakeRoomHistory: HistoryListViewController {
    var log: FakeLogbook?
    var name = "history"
    private var isLoading = false
    override func viewDidLoad() {
        isLoading = true
        super.viewDidLoad()
        isLoading = false
    }
    /// Not noted while the view loads: that is the list's own doing.
    override func reload() {
        if !isLoading { log?.note("\(name) reload") }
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

/// The modal screen of one presenter. UIKit finishes no presentation in a
/// package test bundle, so whoever presents there keeps its modal screen
/// itself.
@MainActor
final class FakeModalScreens {
    private(set) var screen: UIViewController?
    private(set) var presentedWithAnimation: Bool?
    private var afterDismissing: (() -> Void)?
    /// The one whose modal screen came last.
    private weak static var latest: FakeModalScreens?

    func present(_ controller: UIViewController, animated: Bool, completion: (() -> Void)?) {
        screen = controller
        presentedWithAnimation = animated
        Self.latest = self
        completion?()
    }

    /// `controller` was told to go. Returns `false` when no presenter here
    /// has it as its modal screen.
    @discardableResult
    static func dismissed(_ controller: UIViewController, completion: (() -> Void)?) -> Bool {
        guard let latest, latest.screen === controller else { return false }
        latest.afterDismissing = completion
        return true
    }

    /// The modal screen is gone, a while after it was told to go.
    func finishDismissing() {
        screen = nil
        afterDismissing?()
        afterDismissing = nil
    }

    /// Has a work indicator tell the fakes that it goes, as nothing would
    /// follow it otherwise. This lasts for the test process, so any other
    /// indicator is dismissed as UIKit does it.
    static let coversReportGoing: Void = {
        typealias Dismiss = @convention(c) (UIViewController, Selector, Bool, (@convention(block) () -> Void)?) -> Void
        let selector = #selector(UIViewController.dismiss(animated:completion:))
        let method = class_getInstanceMethod(UIViewController.self, selector)!
        let dismiss = unsafeBitCast(method_getImplementation(method), to: Dismiss.self)
        let report: @convention(block) (UIViewController, Bool, (() -> Void)?) -> Void = { cover, animated, completion in
            guard !FakeModalScreens.dismissed(cover, completion: completion) else { return }
            dismiss(cover, selector, animated, completion)
        }
        class_addMethod(WorkIndicatorViewController.self, selector, imp_implementationWithBlock(report),
                        method_getTypeEncoding(method))
    }()
}

// MARK: - The shell

/// The reading room's shell. It notes the columns UIKit is asked to change
/// or show, and the hooks.
@MainActor
final class FakeRoomShell: ReaderSplitViewController {
    private let room: FakeReadingRoom
    private var book: FakeLogbook { room.log }

    init(room: FakeReadingRoom, restoring state: SceneState = SceneState(pages: [], collectionID: "", layoutMode: 0)) {
        self.room = room
        super.init(domain: room, restoring: state)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func offerSetup() { book.note("offer setup") }
    override func openDestination(_ destination: SidebarDestination, pushingOn stack: UINavigationController?) {
        book.note("open \(destination.id)\(stack == nil ? "" : " in the pocket")")
    }

    override func makeCompactLayout() -> ReaderTabBarController {
        book.note("make compact layout")
        let open: (SidebarDestination, UINavigationController) -> Void = { [weak self] destination, stack in
            self?.openDestination(destination, pushingOn: stack)
        }
        return room.tellsPocketDetails ? FakePocketLayout(room: room, openDestination: open)
            : book.quietly { FakePocketLayout(room: room, openDestination: open) }
    }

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

    private let modals = FakeModalScreens()
    var presentedWithAnimation: Bool? { modals.presentedWithAnimation }

    override var presentedViewController: UIViewController? { modals.screen }
    override func present(_ controller: UIViewController, animated: Bool, completion: (() -> Void)? = nil) {
        modals.present(controller, animated: animated, completion: completion)
    }
    func finishDismissing() { modals.finishDismissing() }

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
