#if os(iOS)
import UIKit
import PadReaderCore
@testable import PadReaderUI

// The compact layout of the reading room, its pocket edition: the real one,
// with stacks and a panel that note what is done to them, and with slides
// and delays that a test ends itself.

/// Notes one line for each call of the split shell and keeps quiet about
/// the rest, or, when the room tells pocket details, notes each step inside
/// instead.
@MainActor
final class FakePocketLayout: ReaderTabBarController {
    private let room: FakeReadingRoom
    private var log: FakeLogbook { room.log }

    /// What it says it shows, if not what it does.
    var pretended: ReaderHandOff?
    var pretendsToShowList: Bool?
    /// What it took over last.
    private(set) var takenOver: ReaderHandOff?

    init(room: FakeReadingRoom, holdsView: Bool = false,
         openDestination: ((SidebarDestination, UINavigationController) -> Void)? = nil) {
        self.room = room
        self.holdsView = holdsView
        room.isFittingPocket = true
        super.init(domain: room, openDestination: openDestination ?? { destination, stack in
            room.log.note("open \(destination.id) on \((stack as? FakeStack)?.name ?? "?")")
        })
        room.isFittingPocket = false
        room.compactLayout = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    var list: FakeRoomQueryList { queryList as! FakeRoomQueryList }
    var pages: FakeRoomPages { pageContainer as! FakeRoomPages }

    // MARK: The view

    /// Whether the view waits for `loadHeldView()`. UIKit can load it while
    /// the layout is created, or as late as it shows.
    private var holdsView: Bool
    override var isViewLoaded: Bool { !holdsView && super.isViewLoaded }

    override func viewDidLoad() {
        guard !holdsView else { return }
        let wasFitting = room.isFittingPocket
        room.isFittingPocket = true
        super.viewDidLoad()
        room.isFittingPocket = wasFitting
    }

    func loadHeldView() {
        loadViewIfNeeded()
        holdsView = false
        viewDidLoad()
    }

    // MARK: Steps

    private func detail(_ note: String) {
        if room.tellsPocketDetails { log.note(note) }
    }

    /// UIKit selects the first of the tabs it is given.
    override var viewControllers: [UIViewController]? {
        get { super.viewControllers }
        set { log.quietly { super.viewControllers = newValue } }
    }

    override var selectedIndex: Int {
        didSet { detail("tab \(room.tabLayout.tab(at: selectedIndex).map { "\($0)" } ?? "none")") }
    }

    override func makeStack(root: UIViewController) -> UINavigationController {
        let name = switch root {
        case is QueryListViewController: "query"
        case is SavedEntryListViewController: "saved entries"
        case is HistoryListViewController: "history"
        default: "desk"
        }
        let stack = FakeStack(rootViewController: root)
        stack.name = name
        stack.tell = { [weak self] in self?.detail($0) }
        return stack
    }

    func stack(_ name: String) -> FakeStack {
        viewControllers!.compactMap { $0 as? FakeStack }.first { $0.name == name }!
    }

    /// Whether a slide ends within the call that starts it, as without a
    /// window.
    var slidesAtOnce = false
    var panel: FakePanel { overlay as! FakePanel }

    override func makeOverlay() -> SidebarOverlay {
        let panel = FakePanel(content: librarySidebar, over: view)
        panel.pocket = self
        panel.tell = { [weak self] in self?.detail($0) }
        return panel
    }

    private var waiting: [@MainActor () -> Void] = []
    override func runLater(after delay: TimeInterval, _ block: @escaping @MainActor () -> Void) {
        detail("after \(delay)")
        waiting.append(block)
    }
    /// The time has come for everything that waits.
    func runLate() {
        defer { waiting = [] }
        waiting.forEach { $0() }
    }

    let modals = FakeModalScreens()
    override func present(_ controller: UIViewController, animated: Bool, completion: (() -> Void)? = nil) {
        detail("present \(type(of: controller))\(animated ? " animated" : "")")
        modals.present(controller, animated: animated, completion: completion)
    }

    /// Taps the button that shows and hides the sidebar.
    func tapSidebarButton() {
        let button = queryList.navigationItem.leftBarButtonItem!
        _ = (button.target as! NSObject).perform(button.action!)
    }

    // MARK: Calls of the split shell

    private func answer(_ note: String, _ work: () -> Void) {
        if room.tellsPocketDetails {
            work()
        } else {
            log.note(note)
            log.quietly(work)
        }
    }

    override func takeOver(_ state: ReaderHandOff) {
        takenOver = state
        pretended = nil
        let scope = state.selection.map { FakeReadingRoom.name($0.scope) } ?? "nothing"
        let tab = state.tab.map { "\($0)" } ?? "no tab"
        answer("pocket takes over \(scope), \(state.pages.map(\.entry.key)) at \(state.currentPageIndex), \(tab)") {
            super.takeOver(state)
        }
    }
    override func handOver() -> ReaderHandOff {
        if !room.tellsPocketDetails { log.note("pocket hands over") }
        return pretended ?? super.handOver()
    }
    override var isQueryListFrontmost: Bool { pretendsToShowList ?? super.isQueryListFrontmost }
    override func showQueryList() { answer("pocket query list") { super.showQueryList() } }
    override func search(in selection: any ScopeSelection) {
        answer("pocket search \(FakeReadingRoom.name(selection.scope))") { super.search(in: selection) }
    }
    override func focusQueryField(typing text: String?) {
        answer("pocket focus \(text.map { "'\($0)'" } ?? "empty")") { super.focusQueryField(typing: text) }
    }
    override func focusQueryFieldAutomatically() {
        guard !room.tellsPocketDetails, room.focusesQueryFieldAutomatically else {
            return super.focusQueryFieldAutomatically()
        }
        answer("pocket focus by itself") { super.focusQueryFieldAutomatically() }
    }
    override func openEntry(_ opening: QueryOpening) {
        answer("pocket entry \(opening.entry.key)") { super.openEntry(opening) }
    }
    override func showPage(_ page: PageItem, animated: Bool) {
        answer("pocket page \(page.entry.key)\(animated ? " animated" : "")") {
            super.showPage(page, animated: animated)
        }
    }
    override func showSavedEntries() { answer("pocket saved entries") { super.showSavedEntries() } }
    override func showHistory() { answer("pocket history") { super.showHistory() } }
    override func openIncomingFile(_ url: URL, in slot: FlowSlot) {
        answer("pocket file \(url.lastPathComponent) in \(slot.kind.rawValue)") {
            super.openIncomingFile(url, in: slot)
        }
    }
}

/// A navigation stack that notes what the layout does to it.
@MainActor
final class FakeStack: UINavigationController {
    var name = ""
    var tell: ((String) -> Void)?

    private func describe(_ controller: UIViewController) -> String {
        switch controller {
        case let screen as FakeRoomScreen: screen.role.rawValue
        case is PageContainerViewController: "pages"
        default: "\(type(of: controller))"
        }
    }

    override func pushViewController(_ controller: UIViewController, animated: Bool) {
        tell?("\(name): push \(describe(controller))\(animated ? " animated" : "")")
        super.pushViewController(controller, animated: animated)
    }
    override func popToViewController(_ controller: UIViewController, animated: Bool) -> [UIViewController]? {
        tell?("\(name): pop to \(describe(controller))\(animated ? " animated" : "")")
        return super.popToViewController(controller, animated: animated)
    }
    override func popToRootViewController(animated: Bool) -> [UIViewController]? {
        tell?("\(name): pop to root\(animated ? " animated" : "")")
        return super.popToRootViewController(animated: animated)
    }
    override func popViewController(animated: Bool) -> UIViewController? {
        tell?("\(name): pop one\(animated ? " animated" : "")")
        return super.popViewController(animated: animated)
    }

    /// UIKit is about to show `controller`.
    func willShow(_ controller: UIViewController) {
        delegate?.navigationController?(self, willShow: controller, animated: true)
    }
}

/// The sidebar's panel. A test says when a slide ends.
@MainActor
final class FakePanel: SidebarOverlay {
    weak var pocket: FakePocketLayout?
    var tell: ((String) -> Void)?
    private var ends: [(Bool) -> Void] = []

    override func slide(_ duration: TimeInterval, _ options: UIView.AnimationOptions,
                        _ changes: @escaping () -> Void, completion: ((Bool) -> Void)?) {
        tell?("slide \(isVisible ? "in" : "out")")
        changes()
        guard let completion else { return }
        if pocket?.slidesAtOnce == true {
            completion(true)
        } else {
            ends.append(completion)
        }
    }

    func finishSliding() {
        let ending = ends
        ends = []
        ending.forEach { $0(true) }
    }
}
#endif
