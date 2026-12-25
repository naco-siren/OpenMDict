//
//  PageContainerViewController.swift
//  PadReaderUI
//
//  The open pages of one window's detail area: the list of open pages and
//  its rules, the grid in regular width and the pager in compact width,
//  the navigation bar's layout, appearance and zoom controls, the search
//  bar that highlights text in the pages, keyboard page navigation, links
//  and searches from inside pages, and the watch that fills pages opened
//  before their source could serve them.
//
//  Why: an app shows its open pages the same way whatever its content is;
//  it supplies the content (a PageContentProvider), how pages look (a
//  PageEnvironment), its wording, and what it records or stores, by
//  overriding the open methods. Each container holds its own pages, zoom
//  step and watches, so a window can keep one per layout.
//
//  Before iOS 26, loading the view registers the Jump Search item of the
//  edit menu by assigning `UIMenuController.shared.menuItems`, which the
//  whole app shares: the item replaces any custom edit-menu items the app
//  registered. Text outside a page view does not show the item, and a page
//  view without the search feature refuses its action.
//

#if os(iOS)
import PadReaderCore
import UIKit

/// The open pages of one window's detail area, shown in a grid in regular
/// width and a pager in compact width, with the navigation bar's controls
/// and the rules for every change to the pages. An app subclasses it for
/// its own grid and pager and for what it records or stores.
@MainActor
open class PageContainerViewController: UIViewController {

    private let instanceID = UUID().uuidString.prefix(8)

    // MARK: - Pages

    /// The open pages, the pager's position and the page limit, with the
    /// rules for every change to them.
    private var openPages: OpenPages<PageItem>
    private var pages: [PageItem] { openPages.pages }
    private var currentPagerIndex: Int {
        get { openPages.currentIndex }
        set { openPages.currentIndex = newValue }
    }
    private var layoutMode: PageLayoutMode = .columns

    /// The appearance the container shows. It changes when the user picks
    /// one in any container of the app and through `adoptAppearance(_:)`.
    public private(set) var appearanceMode: AppearanceMode

    /// Asked for when zoom is first used, not when the container is
    /// created: the environment answers from what is stored at that moment.
    private lazy var zoom = ZoomLevel(
        environment.initialZoomLevel(for: servesCompactLayout ? .pager : .grid))
    /// The zoom controls, updated in place so the bar is not rebuilt.
    private weak var zoomSlider: UISlider?
    private weak var zoomRepresentativeItem: UIBarButtonItem?
    /// Before iOS 16: the three zoom buttons, updated in place.
    private weak var zoomOutItem: UIBarButtonItem?
    private weak var zoomResetItem: UIBarButtonItem?
    private weak var zoomInItem: UIBarButtonItem?

    /// How many pages may stay open. Setting it takes pages off the end at
    /// once when there are more, and calls `onPagesEmptied` when none is
    /// left.
    public var pageLimit: Int {
        get { openPages.limit }
        set {
            openPages.limit = newValue
            enforcePageLimit()
        }
    }

    /// Where the user was searching when the pages shown were opened from a
    /// search; pages opened from links and jump searches are recorded under
    /// it. nil when no search is in force.
    public var lookupScope: LookupScope?

    /// Called when the last page closes: closed by the user, taken off by a
    /// lower page limit, moved to another window, or a restored page whose
    /// source is gone. Not called by `restorePages(_:currentIndex:)`.
    public var onPagesEmptied: (() -> Void)?

    /// Called with the selection when a jump search finds nothing in the
    /// source of the page it was made in.
    public var onJumpSearchFallback: ((String) -> Void)?

    /// Called when the search bar that highlights text in the pages appears.
    var onSearchActivated: (() -> Void)?

    /// Called when the search bar that highlights text in the pages is
    /// dismissed.
    var onSearchDeactivated: (() -> Void)?

    /// Receives the container's diagnostics with the file and line that
    /// wrote them; nil drops them unbuilt. It must not change the
    /// container: it is called in the middle of the container's work, for
    /// example between closing pages and redrawing them.
    public var log: (@MainActor (_ message: String, _ file: String, _ line: Int) -> Void)?

    /// Whether the container serves the compact layout of a window that
    /// keeps one container per layout. It picks the zoom step the container
    /// starts at (the pager's, else the grid's) and which container claims
    /// keyboard commands (the one matching the split view's collapsed
    /// state).
    public let servesCompactLayout: Bool

    /// True while a `willTransition(to:with:)` animation is in flight. It
    /// keeps `ensureCorrectChild()` in `viewDidLayoutSubviews` from fighting
    /// the transition: `traitCollection` still holds the old value during
    /// the animation block, so the check would bounce the children back and
    /// forth.
    private var isTransitioning = false

    /// The watches kept for the sources that pages wait on.
    private lazy var sourceWatch = SourceWatch(
        provider: provider,
        isWaiting: { [weak self] id in self?.hasWaitingPages(on: id) ?? false },
        decided: { [weak self] id, action in self?.act(on: id, action: action) })

    let provider: any PageContentProvider
    private let environment: any PageEnvironment
    private let strings: PageContainerStrings

    /// The grid's, pager's and search controller's delegate. Held here: they
    /// hold their delegates weakly.
    private let events = ContainerEvents()

    /// Creates a container with no pages open.
    /// - Parameters:
    ///   - provider: The content of the pages and of the sources they wait
    ///     on. A window's shells and containers can share one provider, so
    ///     that one object answers them all; each container compares only
    ///     the instances it reads from its own provider.
    ///   - environment: How pages look and act. The container also asks it
    ///     for the activity it donates for the page shown and for the zoom
    ///     step it starts at, and hands it to `makeGrid(environment:)` and
    ///     `makePager(environment:)`.
    ///   - pageLimit: How many pages may stay open.
    ///   - appearance: The appearance to show until another is chosen.
    ///   - strings: The text of the navigation bar and of the edit-menu item
    ///     the container registers.
    ///   - servesCompactLayout: Whether the container serves the compact
    ///     layout of a window that keeps one container per layout.
    public init(provider: any PageContentProvider, environment: any PageEnvironment,
                pageLimit: Int, appearance: AppearanceMode,
                strings: PageContainerStrings = .english,
                servesCompactLayout: Bool = false) {
        self.provider = provider
        self.environment = environment
        self.strings = strings
        self.servesCompactLayout = servesCompactLayout
        self.openPages = OpenPages(limit: pageLimit)
        self.appearanceMode = appearance
        super.init(nibName: nil, bundle: nil)
        events.container = self
    }

    /// Not supported: a container is created in code.
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// The open pages, front first.
    public var allPages: [PageItem] { pages }

    /// The index of the page the reader is on: the page under the middle of
    /// the grid, or 0 when no page is there (unlike the grid's own
    /// `visiblePageIndex`, which is nil then); the pager's page; or, while
    /// no child is shown, the index the pager will open at.
    public var currentPageIndex: Int {
        if activeChild === grid {
            return grid.visiblePageIndex ?? 0
        } else if activeChild === pager {
            return pager.currentPageIndex
        }
        return currentPagerIndex
    }

    /// The layout the grid shows, or will show once the view loads.
    var currentLayoutMode: PageLayoutMode { layoutMode }

    // MARK: - Children

    /// The grid, shown in regular width. Built when first needed.
    lazy var grid: PageGridViewController = {
        let grid = makeGrid(environment: environment)
        grid.delegate = events
        return grid
    }()

    /// The pager, shown in compact width. Built when first needed.
    lazy var pager: PagePagerViewController = {
        let pager = makePager(environment: environment)
        pager.delegate = events
        return pager
    }()

    private var activeChild: UIViewController?

    // MARK: - Navigation bar items

    private var layoutSegment: UISegmentedControl {
        let seg = UISegmentedControl(items: PageLayoutMode.allCases.map { Self.layoutImage($0) })
        seg.selectedSegmentIndex = layoutMode.rawValue
        seg.addTarget(self, action: #selector(layoutChanged), for: .valueChanged)
        return seg
    }

    private let searchController = UISearchController()

    /// The layout group's menu, shown when the bar is too narrow for the
    /// layout control. Its actions do nothing.
    private lazy var layoutMenu: UIMenu = {
        UIMenu(title: strings.layoutGroup, children:
           PageLayoutMode.allCases.map { mode in
                UIAction(title: Self.layoutName(mode, in: strings), image: Self.layoutImage(mode)) { _ in }
           }
        )
    }()

    /// The zoom menu, acting on this container's zoom step.
    private var currentZoomMenu: UIMenu {
        DisplayMenus.makeZoomMenu(
            for: zoom,
            strings: strings.menus,
            onZoomIn:  { [weak self] in self?.zoomIn() },
            onReset:   { [weak self] in self?.resetZoom() },
            onZoomOut: { [weak self] in self?.zoomOut() }
        )
    }

    // MARK: - Lifecycle

    /// Installs the child for the current width, builds the navigation bar,
    /// registers the edit-menu search item, observes the appearance chosen
    /// in other containers and pages moved to other windows, and fills the
    /// waiting pages whose source is ready. A subclass calls super first.
    open override func viewDidLoad() {
        super.viewDidLoad()
        writeLog("[\(instanceID)] PageContainer.viewDidLoad - safeArea: \(view.safeAreaInsets), frame: \(view.frame)")

        view.backgroundColor = .systemGroupedBackground

        // Before iOS 26 the edit menu offers the search through an item
        // registered for every page view.
        PageView.registerJumpSearchMenuItem(title: strings.jumpSearch)

        // Install the child for the current width.
        updateChildForTraits(traitCollection)
        updateNavigationBar(for: traitCollection)

        subscribeToAppearanceChanges()
        subscribeToMovedPages()

        fillWaitingPagesOfReadySources()
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)

        writeLog("[\(instanceID)] PageContainer.viewWillAppear - safeArea: \(view.safeAreaInsets), frame: \(view.frame)")
    }

    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        writeLog("[\(instanceID)] PageContainer.viewDidAppear - safeArea: \(view.safeAreaInsets), frame: \(view.frame)")

        // The window is known only now.
        applyAppearance()
    }

    public override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        writeLog("[\(instanceID)] PageContainer.viewSafeAreaInsetsDidChange - safeArea: \(view.safeAreaInsets)")

        // The child's safe area changes after this view's, so the grid
        // lays out again a main-queue turn later, once it has.
        if activeChild === grid {
            DispatchQueue.main.async { [weak self] in
                self?.grid.invalidateLayoutForSafeAreaChange()
            }
        }
    }

    public override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        writeLog("[\(instanceID)] PageContainer.viewDidLayoutSubviews - safeArea: \(view.safeAreaInsets), frame: \(view.frame)")
        if let child = activeChild {
            writeLog("[\(instanceID)] PageContainer.viewDidLayoutSubviews - child.view.frame: \(child.view.frame)")
        }
        // Not during a willTransition animation: traitCollection still
        // holds the old value, so the check would switch back.
        if !isTransitioning {
            ensureCorrectChild()
        }
    }

    public override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if traitCollection.horizontalSizeClass != previousTraitCollection?.horizontalSizeClass {
            ensureCorrectChild()
        }
    }

    public override func willTransition(to newCollection: UITraitCollection, with coordinator: UIViewControllerTransitionCoordinator) {
        super.willTransition(to: newCollection, with: coordinator)
        writeLog("[\(instanceID)] PageContainer.willTransition - from \(traitCollection.horizontalSizeClass.rawValue) to \(newCollection.horizontalSizeClass.rawValue)")

        isTransitioning = true

        coordinator.animate { _ in
            self.updateChildForTraits(newCollection)
            self.updateNavigationBar(for: newCollection)
        } completion: { _ in
            self.isTransitioning = false
            // traitCollection holds the traits in force now, whether the
            // transition completed or was cancelled.
            self.ensureCorrectChild()
            // The safe area reaches the cells only once the transition
            // ends, so the grid lays out again here.
            if self.traitCollection.horizontalSizeClass == .regular {
                self.writeLog("[\(self.instanceID)] PageContainer.willTransition completion - triggering layout rebuild")
                self.grid.invalidateLayoutForSafeAreaChange()
            }
        }
    }

    // MARK: - Moved pages

    private func subscribeToMovedPages() {
        NotificationCenter.default.addObserver(
            forName: .readerPageMovedToNewScene,
            object: nil,
            queue: .main
        ) { [weak self] notif in
            guard let self else { return }
            // Sendable values, read before the hop.
            let pageID = notif.userInfo?[ReaderNotificationKey.pageID] as? String
            let sourceSessionID = notif.userInfo?[ReaderNotificationKey.sourceSessionID] as? String
            Task { @MainActor in
                // The view is loaded: the observer is added in viewDidLoad.
                self.removeMovedPage(
                    id: pageID, sourceSessionID: sourceSessionID,
                    currentSessionID: self.sceneSessionID)
            }
        }
    }

    /// The persistent id of this window's scene session, which a page moved
    /// out of the window names as its source; nil while the view is in no
    /// window or the window in no scene.
    var sceneSessionID: String? {
        view.window?.windowScene?.session.persistentIdentifier
    }

    /// Closes page `pageID` when it moved out of this window, that is when
    /// `currentSessionID`, this window's scene session, is `sourceSessionID`.
    func removeMovedPage(id pageID: String?, sourceSessionID: String?, currentSessionID: String?) {
        guard let pageID, let sourceSessionID else { return }
        guard let currentSessionID, currentSessionID == sourceSessionID else { return }
        if openPages.removePage(withID: pageID, id: { $0.id }) != nil {
            writeLog("[\(instanceID)] Removed dragged page: \(pageID)")
            refreshActiveChild()
            if pages.isEmpty {
                onPagesEmptied?()
            }
        }
    }

    // MARK: - Waiting pages

    private func hasWaitingPages(on sourceID: String) -> Bool {
        pages.contains { $0.entry.sourceID == sourceID && WaitingPages.isWaiting($0) }
    }

    /// Acts on the watch's decision for the pages waiting on `sourceID`.
    private func act(on sourceID: String, action: PendingPageSource.Action) {
        writeLog("[\(instanceID)] Pending on \(sourceID): \(action)")
        if action == .resolve {
            fillWaitingPages(ofSource: sourceID)
        } else if action == .giveUp {
            markLoadFailed(sourceID: sourceID)
        } else if action == .sourceGone {
            endWaitForGoneSource(sourceID)
        }
    }

    /// Stops watching sources, for a container that a layout change hides:
    /// it must not close pages or call `onPagesEmptied` while hidden.
    /// `restorePages(_:currentIndex:)` watches again.
    func stopWatchingSources() { sourceWatch.stopAll() }

    /// The source is not listed and not expected. A waiting page the user
    /// opened stays and says its source is not present; opening it again
    /// asks again. A restored one closes: nobody asked for it here.
    private func endWaitForGoneSource(_ sourceID: String) {
        var marked: [String] = []
        let changed = WaitingPages.markSourceGone(&openPages, sourceID: sourceID, onMarked: { page in
            marked.append(page.entry.key)
        })
        for key in marked { writeLog("Source not present: \(key) in \(sourceID)") }
        if changed { refreshActiveChild() }
        // What still waits on `sourceID` was restored.
        removeOrphanedPages(sourceID: sourceID)
    }

    /// A source whose opening failed does not open again by itself; its
    /// waiting pages say so. Opening one again asks the source again.
    private func markLoadFailed(sourceID: String) {
        var marked: [String] = []
        let changed = WaitingPages.markLoadFailed(&openPages, sourceID: sourceID, onMarked: { page in
            marked.append(page.entry.key)
        })
        for key in marked { writeLog("Source failed to load: \(key) in \(sourceID)") }
        if changed { refreshActiveChild() }
    }

    private func removeOrphanedPages(sourceID: String) {
        let removed = WaitingPages.removeOrphans(&openPages, sourceID: sourceID)
        guard !removed.isEmpty else { return }
        for page in removed.reversed() {
            writeLog("Removing orphaned page: \(page.entry.key) (source \(sourceID) not present)")
        }
        refreshActiveChild()
        if pages.isEmpty {
            onPagesEmptied?()
        }
    }

    /// The source is ready: its waiting pages take the provider's answers.
    private func fillWaitingPages(ofSource sourceID: String) {
        let answers = WaitingPages.answers(
            for: pages, where: { $0.entry.sourceID == sourceID }, provider: provider)
        // The pass holds the list, so its steps are only collected here and
        // logged once it returns.
        var steps: [String] = []
        let changed = WaitingPages.fill(&openPages, with: answers, onStep: { step in
            steps.append(WaitingPages.describe(step))
        })
        for step in steps { writeLog(step) }
        if changed { refreshActiveChild() }
        // An answer still to come leaves its page waiting. The provider
        // reports the arrival through the listed instance's changes, so the
        // watch follows that instance without checking at once.
        if hasWaitingPages(on: sourceID) {
            sourceWatch.watch(sourceID, checksAtOnce: false)
        }
    }

    /// Fills the waiting pages whose source is ready already: pages that
    /// arrived before the view loaded or were handed over.
    private func fillWaitingPagesOfReadySources() {
        let answers = WaitingPages.answers(
            for: pages,
            where: { self.provider.listedSource($0.entry.sourceID)?.readiness == .ready },
            provider: provider)
        var steps: [String] = []
        let changed = WaitingPages.fill(&openPages, with: answers, onStep: { step in
            steps.append(WaitingPages.describe(step))
        })
        for step in steps { writeLog(step) }
        if changed { refreshActiveChild() }
    }

    // MARK: - Children

    private func updateChildForTraits(_ traits: UITraitCollection) {
        let showsGrid = traits.horizontalSizeClass == .regular
        let targetChild: UIViewController = showsGrid ? grid : pager

        writeLog("[\(instanceID)] PageContainer.updateChildForTraits - showsGrid: \(showsGrid), current activeChild: \(activeChild == nil ? "nil" : (activeChild === grid ? "grid" : "pager"))")
        writeLog("[\(instanceID)] PageContainer.updateChildForTraits - my safeArea: \(view.safeAreaInsets), my frame: \(view.frame)")

        guard targetChild !== activeChild else {
            writeLog("[\(instanceID)] \u{2192} Already correct child, skipping")
            return
        }

        // Keep the outgoing child's position.
        if activeChild === pager {
            // Compact to regular: the pager's page.
            currentPagerIndex = pager.currentPageIndex
        } else if activeChild === grid {
            // Regular to compact: the page under the grid's middle.
            currentPagerIndex = grid.visiblePageIndex ?? 0
        }

        // Remove the outgoing child.
        if let old = activeChild {
            old.willMove(toParent: nil)
            old.view.removeFromSuperview()
            old.removeFromParent()
        }

        // Add the incoming child.
        addChild(targetChild)
        targetChild.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(targetChild.view)
        NSLayoutConstraint.activate([
            targetChild.view.topAnchor.constraint(equalTo: view.topAnchor),
            targetChild.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            targetChild.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            targetChild.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        targetChild.didMove(toParent: self)
        activeChild = targetChild
        writeLog("[\(instanceID)] PageContainer.updateChildForTraits - after install, child.view.frame: \(targetChild.view.frame)")

        // The incoming child shows the pages as they are now.
        refreshActiveChild()
    }

    private func refreshActiveChild() {
        let childName = activeChild === grid ? "grid" : activeChild === pager ? "pager" : "nil"
        writeLog("[\(instanceID)] refreshActiveChild: \(pages.count) pages, activeChild=\(childName), pagerIdx=\(currentPagerIndex)")
        if activeChild === grid {
            grid.configure(pages: pages, animated: false)
            grid.applyLayout(layoutMode, animated: false)
        } else {
            pager.configure(pages: pages, currentIndex: currentPagerIndex)
        }
    }

    /// Installs the child for the current width when a trait change went
    /// without its transition or the transition was cut short. A pointer
    /// comparison when the child is right.
    private func ensureCorrectChild() {
        let showsGrid = traitCollection.horizontalSizeClass == .regular
        let targetChild: UIViewController = showsGrid ? grid : pager
        guard targetChild !== activeChild else { return }

        writeLog("[\(instanceID)] ensureCorrectChild: MISMATCH \u{2014} expected \(showsGrid ? "grid" : "pager"), correcting")
        updateChildForTraits(traitCollection)
        updateNavigationBar(for: traitCollection)
    }

    // MARK: - Navigation bar

    private func updateNavigationBar(for traits: UITraitCollection) {
        let isRegular = traits.horizontalSizeClass == .regular

        navigationItem.title = nil
        navigationItem.titleView = nil
        navigationItem.largeTitleDisplayMode = .never

        if isRegular {
            setupRegularNavigationBar()
            if #available(iOS 16, *) {
                setupSearchBar(placeholder: strings.highlightPlaceholder)
            }
        } else {
            setupCompactNavigationBar()
            navigationItem.searchController = nil
        }
    }

    private func setupRegularNavigationBar() {
        if #available(iOS 16, *) {
            navigationItem.style = .browser

            navigationItem.leadingItemGroups = [
                .fixedGroup(
                    representativeItem: .init(
                        title: strings.layoutGroup,
                        image: .init(systemName: "rectangle.and.text.magnifyingglass"),
                        menu: layoutMenu
                    ),
                    items: [.init(customView: layoutSegment)]
                ),
                .optionalGroup(
                    customizationIdentifier: "appearance",
                    representativeItem: .init(
                        title: strings.menus.appearanceTitle,
                        image: Self.appearanceImage(appearanceMode),
                        menu: DisplayMenus.makeAppearanceMenu(current: appearanceMode, strings: strings.menus) { [weak self] m in self?.announceAppearance(m) }
                    ),
                    items: [.init(customView: Self.makeAppearanceControl(current: appearanceMode, target: self, action: #selector(appearanceChanged)))]
                ),
            ]

            let sliderContainer = makeZoomSliderContainer()
            let sliderItem = UIBarButtonItem(customView: sliderContainer)

            let zRep = UIBarButtonItem(title: strings.zoomGroup, image: .init(systemName: "textformat.size"), menu: currentZoomMenu)
            zoomRepresentativeItem = zRep

            navigationItem.centerItemGroups = [
                .fixedGroup(
                    representativeItem: zRep,
                    items: [sliderItem]
                ),
            ]

            navigationItem.trailingItemGroups = []

        } else {
            // Before iOS 16: plain bar button items.
            navigationItem.leftBarButtonItems = [
                .init(customView: layoutSegment),
                .init(customView: Self.makeAppearanceControl(current: appearanceMode, target: self, action: #selector(appearanceChanged))),
            ]

            let zIn15 = UIBarButtonItem(title: strings.menus.zoomIn, image: .init(systemName: "plus.magnifyingglass"), primaryAction: UIAction { [weak self] _ in self?.zoomIn() })
            zIn15.isEnabled = zoom.canZoomIn
            let zReset15 = UIBarButtonItem(title: strings.menus.resetZoom, image: .init(systemName: "1.magnifyingglass"), primaryAction: UIAction { [weak self] _ in self?.resetZoom() })
            zReset15.isEnabled = !zoom.isDefault
            let zOut15 = UIBarButtonItem(title: strings.menus.zoomOut, image: .init(systemName: "minus.magnifyingglass"), primaryAction: UIAction { [weak self] _ in self?.zoomOut() })
            zOut15.isEnabled = zoom.canZoomOut
            zoomInItem = zIn15; zoomResetItem = zReset15; zoomOutItem = zOut15
            navigationItem.rightBarButtonItems = [zIn15, zReset15, zOut15]
        }
    }

    private func setupCompactNavigationBar() {
        if #available(iOS 16, *) {
            navigationItem.style = .browser
            navigationItem.leadingItemGroups = []
            navigationItem.centerItemGroups = []

            navigationItem.trailingItemGroups = [
                .optionalGroup(
                    customizationIdentifier: "appearance",
                    representativeItem: .init(
                        title: strings.menus.appearanceTitle,
                        image: Self.appearanceImage(appearanceMode),
                        menu: DisplayMenus.makeAppearanceMenu(current: appearanceMode, strings: strings.menus) { [weak self] m in self?.announceAppearance(m) }
                    ),
                    items: [.init(customView: Self.makeAppearanceControl(current: appearanceMode, target: self, action: #selector(appearanceChanged)))]
                ),
                {
                    let sliderContainer = self.makeZoomSliderContainer()
                    let sliderItem = UIBarButtonItem(customView: sliderContainer)
                    let zRep = UIBarButtonItem(title: self.strings.currentZoomLevel(self.zoom.displayString), image: .init(systemName: "textformat.size"), menu: self.currentZoomMenu)
                    self.zoomRepresentativeItem = zRep
                    return .optionalGroup(customizationIdentifier: "zoom", representativeItem: zRep, items: [sliderItem])
                }(),
            ]
        } else {
            navigationItem.leftBarButtonItems = []
            let zMenu = UIBarButtonItem(title: strings.zoomGroup, image: .init(systemName: "textformat.size"), menu: currentZoomMenu)
            zoomRepresentativeItem = zMenu
            navigationItem.rightBarButtonItems = [
                zMenu,
                .init(title: strings.menus.appearanceTitle, image: .init(systemName: "circle.lefthalf.filled"),
                      menu: DisplayMenus.makeAppearanceMenu(current: appearanceMode, strings: strings.menus) { [weak self] m in self?.announceAppearance(m) }),
            ]
        }
    }

    private func setupSearchBar(placeholder: String) {
        searchController.delegate = events
        searchController.searchResultsUpdater = events
        searchController.searchBar.autocapitalizationType = .none
        searchController.searchBar.placeholder = placeholder

        navigationItem.searchController = searchController
        if #available(iOS 26, *) {
            navigationItem.preferredSearchBarPlacement = .integratedButton
        } else if #available(iOS 16, *) {
            navigationItem.preferredSearchBarPlacement = .inline
        }
    }

    // MARK: - Page limit

    private func logEviction(_ evicted: Int) {
        guard evicted > 0 else { return }
        writeLog("[\(instanceID)] Evicted \(evicted) oldest pages (capacity: \(pageLimit))")
    }

    /// Takes the pages over the limit off the end and redraws.
    private func enforcePageLimit() {
        let evicted = openPages.enforceLimit()
        guard evicted > 0 else { return }
        logEviction(evicted)
        refreshActiveChild()
        if pages.isEmpty {
            onPagesEmptied?()
        }
    }

    // MARK: - Opening and closing

    /// Opens `page` at the front (`PageOpening.open`): a page already open
    /// under its id is weighed against it, a waiting page has its source
    /// watched, the list is trimmed to the limit, the child shows the
    /// front page, and the container donates the page's activity.
    public func openPage(_ page: PageItem, animated: Bool) {
        let opened = PageOpening.open(page, in: &openPages, resetsCurrent: activeChild !== grid)
        // The page that ends up in the list: the incoming one, or the one
        // already open under the same id when that one shows more.
        let shown = opened.page
        // A waiting page must have its source watched, or nothing fills it.
        if opened.needsResolver {
            sourceWatch.watch(shown.entry.sourceID)
        }
        logEviction(opened.evicted)

        if activeChild === grid {
            grid.configure(pages: pages, animated: animated)
            grid.scroll(to: shown, animated: animated)
        } else {
            pager.configure(pages: pages, currentIndex: 0)
        }

        // Handoff, search and suggestions offer the page the reader is on.
        self.userActivity = environment.activity(for: shown, draggedFromSession: nil)
    }

    /// Adds `page` before the view loads, as a window's restored pages
    /// arrive (`OpenPages.preload`); a waiting page has its source watched.
    func preloadPage(_ page: PageItem) {
        guard openPages.preload(page) else { return }
        if WaitingPages.isWaiting(page) {
            sourceWatch.watch(page.entry.sourceID)
        }
    }

    /// Replaces every page with `newPages`, the pager at `currentIndex`: for
    /// pages handed over by the window's other container. Watches every
    /// source a page waits on, and once the view is loaded fills the pages
    /// whose source is ready and redraws.
    public func restorePages(_ newPages: [PageItem], currentIndex: Int) {
        writeLog("[\(instanceID)] restorePages: \(newPages.count) pages, currentIndex=\(currentIndex), isViewLoaded=\(isViewLoaded), activeChild=\(activeChild === grid ? "grid" : activeChild === pager ? "pager" : "nil")")
        // The watches of the pages being replaced do not apply to the new ones.
        sourceWatch.stopAll()
        openPages.restore(newPages, currentIndex: currentIndex)
        // Handed-over pages arrive without watches.
        for page in pages where WaitingPages.isWaiting(page) {
            sourceWatch.watch(page.entry.sourceID)
        }
        if isViewLoaded {
            fillWaitingPagesOfReadySources()
            refreshActiveChild()
        }
    }

    /// Closes `page`, and calls `onPagesEmptied` when it was the last.
    func closePage(_ page: PageItem) {
        guard openPages.close(page, tracksCurrent: activeChild !== grid) != nil else { return }

        if activeChild === grid {
            grid.configure(pages: pages, animated: true)
        } else {
            pager.configure(pages: pages, currentIndex: currentPagerIndex)
        }

        if pages.isEmpty {
            onPagesEmptied?()
        }
    }

    /// Sets the layout to show once the view loads, for a restored window.
    func setLayoutMode(_ mode: PageLayoutMode) {
        layoutMode = mode
    }

    /// Opens the page a selection in a page of `sourceID` leads to, or hands
    /// the selection to `onJumpSearchFallback` when it leads nowhere there.
    fileprivate func performJumpSearch(selection: String, sourceID: String) {
        guard let page = provider.page(forSelection: selection, inSource: sourceID) else {
            onJumpSearchFallback?(selection)
            return
        }
        openPage(page, animated: true)
        recordOpenedFromPage(page, inSource: sourceID, scope: lookupScope)
    }

    /// Follows a link to `key` in `sourceID`, then scrolls the page to
    /// `fragment` (the element id after `#`; nil for none). An open page
    /// moves to the front as it is unless it shows nothing and asking again
    /// can help (`PageOpening.followLink`). The list goes in by value and
    /// comes back changed, so it is not held while the provider is asked.
    fileprivate func followLink(key: String, fragment: String?, sourceID: String) {
        let followed = PageOpening.followLink(
            to: EntryReference(sourceID: sourceID, key: key), in: openPages,
            provider: provider, resetsCurrent: activeChild === pager)
        openPages = followed.pages
        logEviction(followed.outcome.evicted)
        // A waiting page must have its source watched; harmless when it is.
        if followed.outcome.needsResolver { sourceWatch.watch(sourceID) }

        if activeChild === pager {
            pager.configure(pages: pages, currentIndex: 0)
            pager.scroll(toAnchor: fragment)
        } else {
            grid.configure(pages: pages, animated: true)
            grid.scroll(to: pages.first!, animated: true)
            grid.scroll(toAnchor: fragment)
        }

        recordOpenedFromPage(followed.outcome.page, inSource: sourceID, scope: lookupScope)
    }

    /// The pager shows the page at `index`.
    fileprivate func pagerDidShowPage(at index: Int) {
        currentPagerIndex = index
        if index < pages.count {
            self.userActivity = environment.activity(for: pages[index], draggedFromSession: nil)
        }
    }

    /// Shows `page` in the columns layout (the grid's focus request).
    fileprivate func focus(on page: PageItem) {
        layoutMode = .columns
        grid.configure(pages: pages, animated: false)
        grid.applyLayout(.columns, animated: true)
        grid.scroll(to: page, animated: true)
        updateNavigationBar(for: traitCollection)
    }

    // MARK: - Actions

    @objc private func layoutChanged(_ sender: UISegmentedControl) {
        guard let mode = PageLayoutMode(rawValue: sender.selectedSegmentIndex) else { return }
        layoutMode = mode
        grid.applyLayout(mode, animated: true)
    }

    @objc private func appearanceChanged(_ sender: UISegmentedControl) {
        appearanceMode = AppearanceMode(rawValue: sender.selectedSegmentIndex) ?? .system
        announceAppearance(appearanceMode)
    }

    // MARK: - Appearance

    private func subscribeToAppearanceChanges() {
        // Every container of the app shows the appearance chosen in one.
        NotificationCenter.default.addObserver(
            forName: .readerAppearanceDidChange,
            object: nil,
            queue: .main
        ) { [weak self] notif in
            guard let self else { return }
            let mode = notif.object as? AppearanceMode
            Task { @MainActor in
                guard let mode else { return }
                self.adoptAppearance(mode)
            }
        }
    }

    /// Shows `mode` without storing it or telling other containers, for a
    /// choice stored and announced elsewhere.
    public func adoptAppearance(_ mode: AppearanceMode) {
        appearanceMode = mode
        applyAppearance()
        updateNavigationBar(for: traitCollection)
    }

    /// Stores the user's choice and tells every container, this one too.
    private func announceAppearance(_ mode: AppearanceMode) {
        persistAppearance(mode)
        NotificationCenter.default.post(name: .readerAppearanceDidChange, object: mode)
    }

    private func applyAppearance() {
        view.window?.overrideUserInterfaceStyle = Self.interfaceStyle(for: appearanceMode)

        // The appearance group's symbol follows the mode.
        updateNavigationBar(for: traitCollection)
    }

    /// Light, then system, then dark, then light again: stored through
    /// `persistAppearance(_:)` and shown by every container of the app.
    func toggleAppearance() {
        announceAppearance(Self.appearance(after: appearanceMode))
    }

    // MARK: - Zoom

    /// One zoom step up for every page here, stored through
    /// `persistZoomLevel(_:)`. Nothing while no page is open.
    func zoomIn() {
        guard !pages.isEmpty else { return }
        zoom.zoomIn()
        applyZoom()
    }

    /// One zoom step down, as `zoomIn()`.
    func zoomOut() {
        guard !pages.isEmpty else { return }
        zoom.zoomOut()
        applyZoom()
    }

    /// Back to the default zoom step, as `zoomIn()`.
    func resetZoom() {
        guard !pages.isEmpty else { return }
        zoom.reset()
        applyZoom()
    }

    private func applyZoom() {
        writeLog("Zoom level: \(zoom.displayString)")

        // Both children, so the hidden one matches when the width changes.
        grid.setZoomLevel(zoom.current)
        pager.setZoomLevel(zoom.current)

        // The controls change in place, so the bar is not rebuilt.
        if let idx = ZoomLevel.levels.firstIndex(of: zoom.current) {
            zoomSlider?.value = Float(idx)  // iOS 16 and later
        }
        // Before iOS 16: the three buttons.
        zoomOutItem?.isEnabled = zoom.canZoomOut
        zoomResetItem?.isEnabled = !zoom.isDefault
        zoomResetItem?.title = zoom.displayString
        zoomInItem?.isEnabled = zoom.canZoomIn
        zoomRepresentativeItem?.menu = currentZoomMenu
        // In compact width the group's title shows the step.
        if traitCollection.horizontalSizeClass != .regular {
            zoomRepresentativeItem?.title = strings.currentZoomLevel(zoom.displayString)
        }

        persistZoomLevel(zoom.current)
    }

    // MARK: - Zoom slider

    private func makeZoomSliderContainer() -> UIView {
        let slider = UISlider()
        slider.minimumValue = 0
        slider.maximumValue = Float(ZoomLevel.levels.count - 1)
        slider.value = Float(ZoomLevel.levels.firstIndex(of: zoom.current) ?? 2)
        slider.isContinuous = true
        slider.addTarget(self, action: #selector(zoomSliderChanged(_:)), for: .valueChanged)
        slider.translatesAutoresizingMaskIntoConstraints = false
        self.zoomSlider = slider

        let smallerIcon = UIImageView(image: UIImage(systemName: "textformat.size.smaller"))
        smallerIcon.tintColor = .secondaryLabel
        smallerIcon.contentMode = .scaleAspectFit
        smallerIcon.translatesAutoresizingMaskIntoConstraints = false
        smallerIcon.setContentHuggingPriority(.required, for: .horizontal)

        let largerIcon = UIImageView(image: UIImage(systemName: "textformat.size.larger"))
        largerIcon.tintColor = .secondaryLabel
        largerIcon.contentMode = .scaleAspectFit
        largerIcon.translatesAutoresizingMaskIntoConstraints = false
        largerIcon.setContentHuggingPriority(.required, for: .horizontal)

        let stack = UIStackView(arrangedSubviews: [smallerIcon, slider, largerIcon])
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            slider.widthAnchor.constraint(equalToConstant: 140),
            smallerIcon.widthAnchor.constraint(equalToConstant: 16),
            smallerIcon.heightAnchor.constraint(equalToConstant: 16),
            largerIcon.widthAnchor.constraint(equalToConstant: 16),
            largerIcon.heightAnchor.constraint(equalToConstant: 16),
        ])

        return stack
    }

    @objc private func zoomSliderChanged(_ sender: UISlider) {
        let index = Int(sender.value.rounded())
        sender.value = Float(index)
        let newLevel = ZoomLevel.levels[index]
        guard newLevel != zoom.current else { return }
        zoom = ZoomLevel(newLevel)
        applyZoom()
    }

    // MARK: - Search bar

    /// Whether the search bar that highlights text in the pages is active.
    var isSearchActive: Bool { searchController.isActive }

    /// Dismisses the search bar that highlights text in the pages.
    func dismissSearch() { searchController.isActive = false }

    // MARK: - Keyboard commands

    /// The find command: in regular width it shows or dismisses the search
    /// bar that highlights text in the pages; in compact width it toggles
    /// the pager's find navigator (iOS 16 and later).
    @objc public func handleFindShortcut() {
        if activeChild === grid {
            // Regular width: the search bar.
            if searchController.isActive {
                searchController.isActive = false
            } else {
                searchController.isActive = true
                searchController.searchBar.becomeFirstResponder()
            }
        } else if activeChild === pager {
            // Compact width: the web view's find navigator.
            if #available(iOS 16.0, *) {
                pager.toggleFind()
            }
        }
    }

    /// The previous-page command: the pager's previous page in compact
    /// width, or one screen up in the list layout.
    @objc public func previousPageShortcut() { navigatePage(direction: -1) }

    /// The next-page command, as `previousPageShortcut()` the other way.
    @objc public func nextPageShortcut() { navigatePage(direction: 1) }

    private func navigatePage(direction: Int) {
        // Compact: page through the pager.
        if activeChild === pager {
            let newIndex = pager.currentPageIndex + direction
            guard newIndex >= 0, newIndex < pages.count else { return }
            pager.showPage(at: newIndex, animated: true)
            return
        }
        // Regular: scroll the grid's list layout by one screen.
        guard layoutMode == .list, !pages.isEmpty else { return }
        grid.scrollListPage(by: direction, count: pages.count, animated: true)
    }

    /// Shows `mode` in the grid and updates the layout control; nothing
    /// when `mode` is shown already.
    func switchLayout(to mode: PageLayoutMode) {
        guard mode != layoutMode else { return }
        layoutMode = mode
        grid.applyLayout(mode, animated: true)
        updateNavigationBar(for: traitCollection)
    }

    /// Updates the enhance control of the visible pages after the setting
    /// behind `PageView.Configuration.showsEnhanceControl` changes.
    public func refreshEnhanceDarkModeVisibility() {
        grid.refreshEnhanceDarkModeVisibility()
        pager.refreshEnhanceDarkModeVisibility()
    }

    public override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        // A window may keep one container per layout; only the one matching
        // the current layout claims commands, otherwise the hidden one takes
        // them and nothing visible happens.
        let collapsed = splitViewController?.isCollapsed ?? false
        if servesCompactLayout != collapsed {
            return false
        }
        // Find: iOS 16 and later, in both widths.
        if action == #selector(handleFindShortcut) {
            if #available(iOS 16.0, *) {
                return true
            }
            return false
        }
        // Previous and next page: compact with more than one page, or
        // regular in the list layout.
        if action == #selector(previousPageShortcut) || action == #selector(nextPageShortcut) {
            if activeChild === pager && pages.count > 1 { return true }
            return traitCollection.horizontalSizeClass == .regular && layoutMode == .list
        }
        return super.canPerformAction(action, withSender: sender)
    }

    // MARK: - Open hooks

    /// The grid for regular width, built once, when first needed, with the
    /// container's environment. The default shows English copy and
    /// standard symbols.
    open func makeGrid(environment: any PageEnvironment) -> PageGridViewController {
        PageGridViewController(environment: environment)
    }

    /// The pager for compact width, built as `makeGrid(environment:)` is.
    open func makePager(environment: any PageEnvironment) -> PagePagerViewController {
        PagePagerViewController(environment: environment)
    }

    /// Called after an entry link or a jump search opens a page; pages
    /// opened through `openPage(_:animated:)` do not call it. `page` is the
    /// page the request opened, `sourceID` the source of the page the link
    /// or selection was in, and `scope` the `lookupScope` at that moment.
    /// Pages opened from a list are the split shell's to report, to
    /// `ReaderShellDomain.recordOpened(_:inSource:scope:)`; an app that
    /// keeps a history needs both. The default does nothing.
    open func recordOpenedFromPage(_ page: PageItem, inSource sourceID: String, scope: LookupScope?) {}

    /// Stores the appearance the user chose in this container, before it is
    /// announced to every container. The default does nothing.
    open func persistAppearance(_ mode: AppearanceMode) {}

    /// Stores the zoom step after each change in this container. The
    /// default does nothing.
    open func persistZoomLevel(_ level: Int) {}

    /// Opens `page` in a new window and returns whether it did; the
    /// container then closes the page here. The default opens nothing and
    /// returns false.
    open func openInNewWindow(_ page: PageItem) -> Bool { false }

    /// A link a page's router handed back (`PageLinkRoute.notify`), with its
    /// scheme. The default does nothing.
    open func handleInterceptedLink(_ url: URL, scheme: String, on page: PageItem) {}

    // MARK: - Helpers

    /// The layout control's symbol for `mode`.
    private nonisolated static func layoutSymbol(_ mode: PageLayoutMode) -> String {
        switch mode {
        case .columns: return "rectangle.split.3x1"
        case .grid: return "square.grid.2x2"
        case .list: return "list.bullet"
        }
    }

    private static func layoutImage(_ mode: PageLayoutMode) -> UIImage {
        UIImage(systemName: layoutSymbol(mode))!
    }

    /// The layout menu's name for `mode`.
    private nonisolated static func layoutName(_ mode: PageLayoutMode,
                                               in strings: PageContainerStrings) -> String {
        switch mode {
        case .columns: return strings.columnsLayout
        case .grid: return strings.gridLayout
        case .list: return strings.listLayout
        }
    }

    private nonisolated static func interfaceStyle(for mode: AppearanceMode) -> UIUserInterfaceStyle {
        switch mode {
        case .light: return .light
        case .system: return .unspecified
        case .dark: return .dark
        }
    }

    /// Light, then system, then dark, then light again.
    private nonisolated static func appearance(after mode: AppearanceMode) -> AppearanceMode {
        switch mode {
        case .light: return .system
        case .system: return .dark
        case .dark: return .light
        }
    }

    private static func appearanceImage(_ mode: AppearanceMode) -> UIImage {
        UIImage(systemName: DisplayMenus.symbolName(for: mode))!
    }

    /// Three segments, light, system and dark, with `current` selected.
    private static func makeAppearanceControl(current: AppearanceMode, target: AnyObject,
                                              action: Selector) -> UISegmentedControl {
        let control = UISegmentedControl(items: AppearanceMode.allCases.map {
            UIImage(systemName: DisplayMenus.symbolName(for: $0))!
        })
        control.selectedSegmentIndex = current.rawValue
        control.addTarget(target, action: action, for: .valueChanged)
        return control
    }

    /// Hands a diagnostic to `log`; the message is built only when `log` is set.
    fileprivate func writeLog(_ message: @autoclosure () -> String,
                              file: String = #fileID, line: Int = #line) {
        log?(message(), file, line)
    }
}

/// The container's grid, pager and search controller delegate, so that no
/// delegate method becomes public API of the container. Weak: the
/// container owns it.
@MainActor
private final class ContainerEvents: NSObject, PageGridViewControllerDelegate,
                                     PagePagerViewControllerDelegate,
                                     UISearchControllerDelegate, UISearchResultsUpdating {
    weak var container: PageContainerViewController?

    // Grid
    func pageGrid(_ grid: PageGridViewController, didClose page: PageItem) {
        container?.closePage(page)
    }
    func pageGrid(_ grid: PageGridViewController, didRequestFocusOn page: PageItem) {
        container?.focus(on: page)
    }
    func pageGrid(_ grid: PageGridViewController, didRequestSearchFor selection: String, inSource sourceID: String) {
        container?.performJumpSearch(selection: selection, sourceID: sourceID)
    }
    func pageGrid(_ grid: PageGridViewController, didRequestNewWindowFor page: PageItem) {
        guard let container else { return }
        if container.openInNewWindow(page) {
            container.closePage(page)
        }
    }
    func pageGrid(_ grid: PageGridViewController, didFollowLinkToEntry key: String, fragment: String?, inSource sourceID: String) {
        container?.writeLog("Entry link (grid): \(key)\(fragment.map { "#\($0)" } ?? "") in \(sourceID)")
        container?.followLink(key: key, fragment: fragment, sourceID: sourceID)
    }
    func pageGrid(_ grid: PageGridViewController, didInterceptLink url: URL, scheme: String, on page: PageItem) {
        container?.handleInterceptedLink(url, scheme: scheme, on: page)
    }

    // Pager
    func pagePager(_ pager: PagePagerViewController, didFollowLinkToEntry key: String, fragment: String?, inSource sourceID: String) {
        container?.writeLog("Entry link (pager): \(key)\(fragment.map { "#\($0)" } ?? "") in \(sourceID)")
        container?.followLink(key: key, fragment: fragment, sourceID: sourceID)
    }
    func pagePager(_ pager: PagePagerViewController, didRequestSearchFor selection: String, inSource sourceID: String) {
        container?.performJumpSearch(selection: selection, sourceID: sourceID)
    }
    func pagePager(_ pager: PagePagerViewController, didShowPageAt index: Int) {
        container?.pagerDidShowPage(at: index)
    }
    func pagePager(_ pager: PagePagerViewController, didClose page: PageItem) {
        container?.closePage(page)
    }
    func pagePager(_ pager: PagePagerViewController, didInterceptLink url: URL, scheme: String, on page: PageItem) {
        container?.handleInterceptedLink(url, scheme: scheme, on: page)
    }

    // Search controller. Implementing presentSearchController(_:) changes
    // how UIKit presents the search controller, so it stays, empty.
    func presentSearchController(_ searchController: UISearchController) {}
    func willPresentSearchController(_ searchController: UISearchController) {}
    func didPresentSearchController(_ searchController: UISearchController) {
        container?.onSearchActivated?()
    }
    func willDismissSearchController(_ searchController: UISearchController) {
        // Clears the highlights when the search bar goes.
        if #available(iOS 16, *) {
            container?.grid.highlightKeyword(nil)
        }
    }
    func didDismissSearchController(_ searchController: UISearchController) {
        container?.onSearchDeactivated?()
    }
    func updateSearchResults(for searchController: UISearchController) {
        if #available(iOS 16, *) {
            container?.grid.highlightKeyword(searchController.searchBar.text)
        }
    }
}
#endif
