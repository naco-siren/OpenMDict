//
//  CompactTabBarController.swift
//  OpenMDict-iOS
//
//  UITabBarController for compact (iPhone) layout.
//  Replaces the collapsed UISplitViewController with a bottom tab bar.
//
//  4 tabs: Lookup, Bookmarks, History, Management, in the order of
//  `ReaderTabLayout.openMDict`. Code names a tab, never its index.
//
//  Each tab owns independent VC instances.  State is transferred to/from
//  MainSplitViewController on collapse/expand via explicit transfer methods.
//
//  Dictionary/group selection in compact mode is handled by a left-sliding
//  sidebar overlay (DictionaryListViewController), toggled via a button on
//  the Lookup tab's navigation bar.
//

import UIKit
import Combine
import OpenMDictKit
import PadReaderCore
import PadReaderUI

extension UserDefaults {
    private static let searchAutoFocusKey = "searchAutoFocus"

    var searchAutoFocus: Bool {
        bool(forKey: Self.searchAutoFocusKey)
    }
}

extension ReaderTabLayout {
    /// The app's four tabs, first to last.
    static let openMDict = ReaderTabLayout(tabs: [.query, .savedEntries, .history, .management])
}

class CompactTabBarController: UITabBarController {

    // MARK: - Tab VCs

    /// Lookup tab — word search + article display
    let lookupWordListVC = WordListViewController()
    let lookupDetailContainer: DetailContainerViewController
    private lazy var lookupNav: UINavigationController = {
        let nav = UINavigationController(rootViewController: lookupWordListVC)
        nav.tabBarItem = UITabBarItem(
            title: L10n.TabBar.lookup,
            image: UIImage(systemName: "character.book.closed"),
            selectedImage: UIImage(systemName: "character.book.closed.fill")
        )
        return nav
    }()

    /// Bookmarks tab
    let bookmarkListVC = BookmarkListViewController()
    private(set) lazy var bookmarksNav: UINavigationController = {
        let nav = UINavigationController(rootViewController: bookmarkListVC)
        nav.navigationBar.prefersLargeTitles = true
        nav.tabBarItem = UITabBarItem(
            title: L10n.TabBar.bookmarks,
            image: UIImage(systemName: "bookmark"),
            selectedImage: UIImage(systemName: "bookmark.fill")
        )
        return nav
    }()

    /// History tab
    let historyListVC = LookupHistoryListViewController()
    private(set) lazy var historyNav: UINavigationController = {
        let nav = UINavigationController(rootViewController: historyListVC)
        nav.navigationBar.prefersLargeTitles = true
        nav.tabBarItem = UITabBarItem(
            title: L10n.TabBar.history,
            image: UIImage(systemName: "clock.arrow.circlepath"),
            selectedImage: UIImage(systemName: "clock.arrow.circlepath.fill")
        )
        return nav
    }()

    /// Management tab
    let managementVC = CompactManagementViewController()
    private(set) lazy var managementNav: UINavigationController = {
        let nav = UINavigationController(rootViewController: managementVC)
        nav.navigationBar.prefersLargeTitles = true
        nav.tabBarItem = UITabBarItem(
            title: L10n.TabBar.management,
            image: UIImage(systemName: "gearshape.2"),
            selectedImage: UIImage(systemName: "gearshape.2.fill")
        )
        return nav
    }()

    // MARK: - Sidebar Overlay

    /// Sidebar VC — reuses the same DictionaryListViewController class as the regular split view.
    /// Shown as a left-sliding overlay when the user taps the sidebar toggle button.
    private lazy var sidebarVC: DictionaryListViewController = {
        let vc = DictionaryListViewController()
        // In compact tab mode the management section is covered by the Management tab,
        // and the sidebar is a child VC overlay that needs safe-area fixes.
        vc.isCompactSidebarMode = true
        return vc
    }()

    /// Navigation wrapper for the sidebar.
    /// NOT a child VC — UITabBarController.addChild() silently adds to the
    /// tab bar, so we manage the view hierarchy directly instead.
    private var sidebarNavController: UINavigationController?

    /// Fills the status bar area above the sidebar nav with a matching
    /// background colour.  Its leading is tied to the nav view so it
    /// slides in/out together with the sidebar panel.
    private var sidebarStatusBarBackdrop: UIView?

    /// Semi-transparent backdrop shown behind the sidebar; tap to dismiss.
    private let sidebarDimmingView: UIView = {
        let v = UIView()
        v.backgroundColor = UIColor.black.withAlphaComponent(0.3)
        v.alpha = 0
        v.isHidden = true
        v.translatesAutoresizingMaskIntoConstraints = false
        return v
    }()

    /// Horizontal position constraint — animates between `-sidebarWidth` (hidden) and `0` (visible).
    private var sidebarLeadingConstraint: NSLayoutConstraint!

    /// Fixed width of the sidebar panel.
    private let sidebarWidth: CGFloat = 320

    /// Whether the sidebar overlay is currently visible.
    private var isSidebarVisible = false

    // MARK: - State

    /// The group or dictionary the Lookup tab searches; nil until there is
    /// one.
    private var selection: (any ScopeSelection)?

    /// The session of the columns' word list. The Lookup tab searches with
    /// it from the first hand-over on, and with one of its own before.
    private let windowSession: SpellingLookupSession

    /// The session the Lookup tab searches with.
    private var searchSession: SpellingLookupSession?

    /// The tab of a `takeOver(_:)` that came before `viewDidLoad`.
    /// Applied once `viewControllers` is set.
    private var pendingTab: ReaderTab?

    /// The tabs and their order (MainSplitViewController's).
    private let tabLayout: ReaderTabLayout

    private var cancellables = Set<AnyCancellable>()

    /// The scene's page provider (MainSplitViewController's): builds the
    /// article a tap opens and answers every page container of the window.
    private let pageProvider: OpenMDictPageProvider

    /// Loading modal for long-running operations (import)
    private weak var loadingVC: WorkIndicatorViewController?

    /// Set when the group info screen or DictInfoVC is opened via sidebar info button
    /// (not Management tab).  When true, popping the editor returns to the
    /// Lookup tab (where the sidebar lives) instead of staying in Management.
    private var managementOpenedFromSidebar = false

    // MARK: - Management VCs (lazily created, pushed onto managementNav)

    /// Builds the management screens. The factory never memoizes, so each
    /// screen is resolved once into a lazy var below.
    private let flows: any ReaderFlows

    private lazy var dictInfoVC: any ManagementFlow = flows.resolveFlow(.sourceInfo, presentation: .pushed)
    private lazy var dictResourceEditorVC: any ManagementFlow = flows.resolveFlow(.attachments, presentation: .pushed)
    private lazy var groupInfoVC: any ManagementFlow = flows.resolveFlow(.collectionInfo, presentation: .pushed)
    private lazy var groupDictEditorVC: any ManagementFlow = flows.resolveFlow(.collectionMembers, presentation: .pushed)

    // MARK: - Initialization

    init(
        flows: any ReaderFlows,
        pageProvider: OpenMDictPageProvider,
        tabs: ReaderTabLayout,
        windowSession: SpellingLookupSession
    ) {
        self.flows = flows
        self.windowSession = windowSession
        self.pageProvider = pageProvider
        self.tabLayout = tabs
        // Tag so keyboard-shortcut canPerformAction can distinguish this
        // instance from the regular split view's off-screen one.
        lookupDetailContainer = DetailContainerViewController(
            pageProvider: pageProvider, isCompactLayoutInstance: true)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()

        delegate = self

        // On iPhone the app starts directly in compact mode, and without open
        // articles nothing is handed over.  Create a local SpellingLookupSession
        // so the Lookup tab's reactive search pipeline works from the start.
        if searchSession == nil {
            let session = DictionaryService.shared.createSpellingLookupSession()
            searchSession = session
            lookupWordListVC.searchSession = session
        }

        managementNav.delegate = self
        viewControllers = tabLayout.tabs.map { navigationStack(for: $0) }

        setupSidebarToggleButton()
        setupSidebarOverlay()
        setupLookupCallbacks()
        setupBookmarkCallbacks()
        setupHistoryCallbacks()
        setupSidebarCallbacks()
        setupManagementCallbacks()

        // Apply deferred tab selection from takeOver (called before viewDidLoad
        // on iPad's first collapse, where compactTabBarController's view wasn't loaded).
        if let tab = pendingTab {
            applyTabSelection(for: tab)
            pendingTab = nil
        }

        // If no group/dict was provided via takeOver(), load the default group
        // so the word list shows a title and is ready for searching.
        // Groups may not yet be populated (async CoreData / CloudKit), so also
        // subscribe reactively to pick up the default group once it appears.
        if selection == nil {
            if let defaultGroup = DictionaryService.shared.defaultGroup {
                searchList(in: OpenMDictScope.group(defaultGroup))
            } else {
                subscribeToDefaultGroupAvailable()
            }
        }
    }

    /// One-shot subscription: when DictionaryService.groups becomes non-empty
    /// and no group/dict has been selected yet, auto-select the default group.
    private func subscribeToDefaultGroupAvailable() {
        DictionaryService.shared.$groups
            .compactMap { $0.first { $0.isDefault } }
            .first()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] defaultGroup in
                guard let self, self.selection == nil else { return }
                self.searchList(in: OpenMDictScope.group(defaultGroup))
            }
            .store(in: &cancellables)
    }

    /// Makes `selection` what the Lookup tab searches. The tab bar stays
    /// where it is.
    private func searchList(in selection: any ScopeSelection) {
        self.selection = selection
        lookupWordListVC.load(selection)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // Async to ensure view hierarchy is fully stabilized
        DispatchQueue.main.async { [weak self] in
            self?.focusLookupSearchBarIfVisible()
        }
    }

    // MARK: - Auto-Focus Search Bar

    /// Activate the search bar keyboard when the Lookup tab is visible.
    /// Guards: Lookup tab selected AND WordListVC is topViewController (not pushed to Detail).
    func focusLookupSearchBarIfVisible() {
        guard UserDefaults.standard.searchAutoFocus,
              selectedReaderTab == .query,
              lookupNav.topViewController === lookupWordListVC else { return }
        lookupWordListVC.focusSearchBar()
    }

    // MARK: - Sidebar Toggle Button

    private func setupSidebarToggleButton() {
        let sidebarButton = UIBarButtonItem(
            image: UIImage(systemName: "sidebar.left"),
            style: .plain,
            target: self,
            action: #selector(sidebarToggleTapped)
        )
        lookupWordListVC.navigationItem.leftBarButtonItem = sidebarButton
    }

    @objc private func sidebarToggleTapped() {
        if isSidebarVisible {
            hideSidebar()
        } else {
            showSidebar()
        }
    }

    // MARK: - Sidebar Overlay Setup

    private func setupSidebarOverlay() {
        // 1. Dimming backdrop — covers the full view, tap to dismiss.
        view.addSubview(sidebarDimmingView)
        NSLayoutConstraint.activate([
            sidebarDimmingView.topAnchor.constraint(equalTo: view.topAnchor),
            sidebarDimmingView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            sidebarDimmingView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            sidebarDimmingView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        let tap = UITapGestureRecognizer(target: self, action: #selector(dimmingViewTapped))
        sidebarDimmingView.addGestureRecognizer(tap)

        // 2. Sidebar navigation controller.
        //
        //    IMPORTANT: do NOT call addChild(nav) / didMove(toParent:).
        //    UITabBarController.addChild() silently appends the VC to the
        //    tab bar, creating an unwanted fifth tab.  Instead we manage
        //    the nav view in the view hierarchy directly.
        //
        //    The nav view is pinned to safeAreaLayoutGuide.topAnchor so
        //    the nav bar sits below the status bar without relying on
        //    safe-area propagation from the tab bar controller.  A small
        //    backdrop view fills the status bar area with a matching colour.
        let nav = UINavigationController(rootViewController: sidebarVC)

        nav.view.backgroundColor = .systemGroupedBackground
        nav.view.translatesAutoresizingMaskIntoConstraints = false
        nav.view.layer.shadowColor = UIColor.black.cgColor
        nav.view.layer.shadowOpacity = 0.25
        nav.view.layer.shadowRadius = 10
        nav.view.layer.shadowOffset = CGSize(width: 2, height: 0)
        view.addSubview(nav.view)

        // 3. Status-bar backdrop — fills the area above the nav view with
        //    the same background colour.  Its leading is tied to the nav
        //    view so it slides in/out together with the sidebar panel.
        let backdrop = UIView()
        backdrop.backgroundColor = .systemGroupedBackground
        backdrop.translatesAutoresizingMaskIntoConstraints = false
        view.insertSubview(backdrop, belowSubview: nav.view)
        sidebarStatusBarBackdrop = backdrop

        sidebarLeadingConstraint = nav.view.leadingAnchor.constraint(
            equalTo: view.leadingAnchor, constant: -sidebarWidth
        )
        NSLayoutConstraint.activate([
            nav.view.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            nav.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            nav.view.widthAnchor.constraint(equalToConstant: sidebarWidth),
            sidebarLeadingConstraint,

            backdrop.topAnchor.constraint(equalTo: view.topAnchor),
            backdrop.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            backdrop.leadingAnchor.constraint(equalTo: nav.view.leadingAnchor),
            backdrop.widthAnchor.constraint(equalTo: nav.view.widthAnchor),
        ])

        sidebarNavController = nav
    }

    // MARK: - Show / Hide Sidebar

    private func showSidebar() {
        guard !isSidebarVisible else { return }
        isSidebarVisible = true

        // Update sidebar to reflect current selection
        if let selection {
            sidebarVC.setActive(selection.scope)
        }

        sidebarDimmingView.isHidden = false
        view.layoutIfNeeded()

        sidebarLeadingConstraint.constant = 0
        UIView.animate(withDuration: 0.3, delay: 0, options: .curveEaseOut) {
            self.sidebarDimmingView.alpha = 1
            self.view.layoutIfNeeded()
        }
    }

    private func hideSidebar(completion: (() -> Void)? = nil) {
        guard isSidebarVisible else { completion?(); return }
        isSidebarVisible = false

        // Exit editing mode if the sidebar was being edited
        if sidebarVC.isEditing {
            sidebarVC.setEditing(false, animated: false)
        }

        sidebarLeadingConstraint.constant = -sidebarWidth
        UIView.animate(withDuration: 0.25, delay: 0, options: .curveEaseIn) {
            self.sidebarDimmingView.alpha = 0
            self.view.layoutIfNeeded()
        } completion: { _ in
            self.sidebarDimmingView.isHidden = true
            completion?()
        }
    }

    @objc private func dimmingViewTapped() {
        hideSidebar()
    }

    // MARK: - Callback Setup

    private func setupLookupCallbacks() {
        lookupWordListVC.onOpen = { [weak self] opening in
            self?.open(opening)
        }

        lookupWordListVC.onViewAllHistory = { [weak self] in
            guard let self else { return }
            selectReaderTab(.history)
            historyListVC.reload()
        }

        lookupDetailContainer.onPagesEmptied = { [weak self] in
            guard let self else { return }
            // Pop back to word list when all articles are closed
            lookupNav.popToRootViewController(animated: true)
        }

        lookupDetailContainer.onJumpSearchFallback = { [weak self] word in
            guard let self else { return }
            // Pop to word list and search for the word
            lookupNav.popToRootViewController(animated: false)
            lookupWordListVC.focusSearchBar(withInitialText: word)
        }
    }

    private func setupBookmarkCallbacks() {
        bookmarkListVC.onBookmarkSelected = { [weak self] bookmark in
            guard let self else { return }
            guard bookmark.isDictAvailable else { return }
            handleBookmarkSelected(bookmark)
        }
    }

    private func setupHistoryCallbacks() {
        historyListVC.onHistorySelected = { [weak self] historyItem in
            guard let self else { return }
            guard historyItem.isDictAvailable else { return }
            handleHistorySelected(historyItem)
        }
    }

    // MARK: - Sidebar Callbacks (dict/group selection + management actions)

    private func setupSidebarCallbacks() {
        sidebarVC.onGroupSelected = { [weak self] group in
            guard let self else { return }
            hideSidebar()
            search(in: OpenMDictScope.group(group))
        }

        sidebarVC.onDictionarySelected = { [weak self] dict in
            guard let self else { return }
            hideSidebar()
            search(in: OpenMDictScope.dictionary(dict))
        }

        sidebarVC.onBookmarksSelected = { [weak self] in
            guard let self else { return }
            hideSidebar()
            selectReaderTab(.savedEntries)
            bookmarkListVC.reload()
        }

        sidebarVC.onLookupHistorySelected = { [weak self] in
            guard let self else { return }
            hideSidebar()
            selectReaderTab(.history)
            historyListVC.reload()
        }

        sidebarVC.onImportDictionarySelected = { [weak self] in
            guard let self else { return }
            hideSidebar()
            selectReaderTab(.management)
            managementNav.popToRootViewController(animated: false)
            dictInfoVC.present(.addSource())
            dictResourceEditorVC.present(.empty(.attachments))
            managementNav.pushViewController(dictInfoVC, animated: true)
        }

        sidebarVC.onAddGroupSelected = { [weak self] in
            guard let self else { return }
            hideSidebar()
            selectReaderTab(.management)
            managementNav.popToRootViewController(animated: false)
            let session = DictionaryService.shared.groupSession
            session.beginCreate()
            groupInfoVC.present(.newCollection(pendingName: session.pendingName ?? L10n.GroupInfo.newGroup))
            groupDictEditorVC.present(.newCollectionMembers)
            managementNav.pushViewController(groupInfoVC, animated: true)
        }

        sidebarVC.onDictionaryInfoSelected = { [weak self] dictId in
            guard let self else { return }
            managementNav.popToRootViewController(animated: false)
            dictInfoVC.present(.sourceDetail(dictId))
            dictResourceEditorVC.present(.attachments(dictId))
            managementVC.navigationItem.backButtonTitle = " "
            managementNav.pushViewController(dictInfoVC, animated: false)

            hideSidebar { [weak self] in
                guard let self else { return }
                managementOpenedFromSidebar = true
                selectReaderTab(.management)
            }
        }

        sidebarVC.onGroupInfoSelected = { [weak self] groupId in
            guard let self else { return }
            // Prepare the management nav stack while the sidebar animates out.
            // The tab switch + push must happen in the completion block —
            // doing it during the sidebar animation causes UIKit to swallow
            // the selectedIndex change.
            managementNav.popToRootViewController(animated: false)
            let group = DictionaryService.shared.group(id: groupId)
            if group?.isDefault == true {
                groupInfoVC.present(.defaultCollectionDetail(groupId))
                groupDictEditorVC.present(.collectionMemberOrder(groupId))
            } else {
                let session = DictionaryService.shared.groupSession
                session.beginManaging(groupId: groupId)
                groupInfoVC.present(.collectionDetail(groupId))
                groupDictEditorVC.present(.collectionMembers(groupId))
            }
            // Hide "管理" back title — the user came from the Lookup tab's sidebar,
            // not from the Management tab.  Show only the bare chevron.
            managementVC.navigationItem.backButtonTitle = " "
            managementNav.pushViewController(groupInfoVC, animated: false)

            hideSidebar { [weak self] in
                guard let self else { return }
                managementOpenedFromSidebar = true
                selectReaderTab(.management)
            }
        }

        sidebarVC.onManagePresetsSelected = { [weak self] in
            guard let self else { return }
            hideSidebar()
            presentPresetManager()
        }

        sidebarVC.onNewUserGuideSelected = { [weak self] in
            guard let self else { return }
            hideSidebar()
            showNewUserGuide()
        }

        sidebarVC.onChangeAppIconSelected = { [weak self] in
            guard let self else { return }
            hideSidebar()
            let vc = AppIconChooserViewController()
            let nav = UINavigationController(rootViewController: vc)
            nav.modalPresentationStyle = .pageSheet
            present(nav, animated: true)
        }

        sidebarVC.onArticleIndexSelected = { [weak self] in
            guard let self else { return }
            hideSidebar()
            let vc = ArticleIndexOverviewViewController()
            let nav = UINavigationController(rootViewController: vc)
            nav.modalPresentationStyle = .pageSheet
            present(nav, animated: true)
        }

        sidebarVC.onTroubleshootSelected = { [weak self] in
            guard let self else { return }
            hideSidebar()
            showTroubleshootingScreen()
        }

        sidebarVC.onAICoachSelected = { [weak self] in
            guard let self else { return }
            hideSidebar()
            presentAICoachPOC()
        }

        // The article-embedding throughput test. OpenMDictDestination
        // offers it in DEBUG builds only, so release builds never reach
        // this closure.
        sidebarVC.onArticleEmbedPOCSelected = { [weak self] in
            guard let self else { return }
            hideSidebar()
            presentArticleEmbedPOC()
        }
    }

    // MARK: - AI Coach POC (M14)

    /// Present the M14 flashcard POC modal.
    ///
    /// Gate is `isVisible` (matches the sidebar/management row visibility).
    /// The POC VC surfaces a friendly "not ready" state via
    /// `AICoach.unavailableDescription` if the on-device model itself
    /// isn't available — better UX than silently doing nothing on tap.
    private func presentAICoachPOC() {
        guard AICoach.isVisible else { return }
        if #available(iOS 26, *) {
            presentAICoach(from: self)
        }
    }

    // MARK: - M15 Phase 3.0.5 Body-Embed POC

    /// Present the article-embedding throughput POC fullscreen modally.
    /// Compact-layout counterpart to MainSplitViewController's version.
    private func presentArticleEmbedPOC() {
        let poc = ArticleEmbedPOCViewController()
        let nav = UINavigationController(rootViewController: poc)
        nav.modalPresentationStyle = .fullScreen
        poc.navigationItem.leftBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .close,
            target: self,
            action: #selector(dismissArticleEmbedPOC)
        )
        present(nav, animated: true)
    }

    @objc private func dismissArticleEmbedPOC() {
        dismiss(animated: true)
    }

    // MARK: - Lookup tab

    /// Opens the article of `opening` over the word list and records it
    /// under what the word list searches.
    private func open(_ opening: QueryOpening) {
        let article = pageProvider.page(for: opening.entry, sourceTitle: opening.sourceTitle)
        openInLookupTab(article, animated: true)

        // Record lookup history
        let scope = lookupWordListVC.recordedScope
        lookupDetailContainer.lookupScope = scope
        LookupHistoryService.shared.recordLookup(
            word: article.word, dictId: opening.entry.sourceID,
            lookupContextDictId: scope?.sourceID, lookupContextGroupId: scope?.collectionID
        )
    }

    /// Opens `article` among the lookup tab's pages, which come up first
    /// when they are not in front of the word list.
    private func openInLookupTab(_ article: ArticleDisplayItem, animated: Bool) {
        if lookupDetailContainer.parent == nil
            || lookupNav.viewControllers.last !== lookupDetailContainer {
            lookupDetailContainer.openPage(article, animated: false)
            lookupNav.pushViewController(lookupDetailContainer, animated: animated)
        } else {
            lookupDetailContainer.openPage(article, animated: animated)
        }
    }

    // MARK: - Bookmark Selection (Bookmarks tab)

    private func handleBookmarkSelected(_ bookmark: EntryRow) {
        let article = pageProvider.page(
            for: EntryReference(sourceID: bookmark.dictId, key: bookmark.word),
            sourceTitle: bookmark.dictName)

        // Push a fresh detail container for single-article view
        let detailVC = DetailContainerViewController(pageProvider: pageProvider)
        detailVC.onPagesEmptied = { [weak self] in
            self?.bookmarksNav.popViewController(animated: true)
        }
        detailVC.onJumpSearchFallback = { [weak self] word in
            guard let self else { return }
            // Switch to Lookup tab and search there
            selectReaderTab(.query)
            lookupNav.popToRootViewController(animated: false)
            lookupWordListVC.focusSearchBar(withInitialText: word)
        }
        detailVC.openPage(article, animated: false)
        bookmarksNav.pushViewController(detailVC, animated: true)

        // Record lookup history (bookmarkListVC auto-reloads via $revision)
        LookupHistoryService.shared.recordLookup(
            word: article.word, dictId: bookmark.dictId,
            lookupContextDictId: nil, lookupContextGroupId: nil
        )
    }

    // MARK: - History Selection (History tab)

    private func handleHistorySelected(_ historyItem: EntryRow) {
        let article = pageProvider.page(
            for: EntryReference(sourceID: historyItem.dictId, key: historyItem.word),
            sourceTitle: historyItem.dictName ?? historyItem.dictId)

        let detailVC = DetailContainerViewController(pageProvider: pageProvider)
        detailVC.onPagesEmptied = { [weak self] in
            self?.historyNav.popViewController(animated: true)
        }
        detailVC.onJumpSearchFallback = { [weak self] word in
            guard let self else { return }
            // Switch to Lookup tab and search there
            selectReaderTab(.query)
            lookupNav.popToRootViewController(animated: false)
            lookupWordListVC.focusSearchBar(withInitialText: word)
        }
        detailVC.openPage(article, animated: false)
        historyNav.pushViewController(detailVC, animated: true)

        // Record lookup history (lookupHistoryListVC auto-reloads via $revision)
        LookupHistoryService.shared.recordLookup(
            word: article.word, dictId: historyItem.dictId,
            lookupContextDictId: nil, lookupContextGroupId: nil
        )
    }

    // MARK: - Management Callbacks

    private func setupManagementCallbacks() {
        // Management tab's 4 action items
        managementVC.onImportSelected = { [weak self] in
            guard let self else { return }
            dictInfoVC.present(.addSource())
            dictResourceEditorVC.present(.empty(.attachments))
            managementNav.pushViewController(dictInfoVC, animated: true)
        }

        managementVC.onAddGroupSelected = { [weak self] in
            guard let self else { return }
            let session = DictionaryService.shared.groupSession
            session.beginCreate()
            groupInfoVC.present(.newCollection(pendingName: session.pendingName ?? L10n.GroupInfo.newGroup))
            groupDictEditorVC.present(.newCollectionMembers)
            managementNav.pushViewController(groupInfoVC, animated: true)
        }

        managementVC.onDownloadPresetsSelected = { [weak self] in
            self?.presentPresetManager()
        }

        managementVC.onNewUserGuideSelected = { [weak self] in
            self?.showNewUserGuide()
        }

        managementVC.onChangeAppIconSelected = { [weak self] in
            guard let self else { return }
            let vc = AppIconChooserViewController()
            let nav = UINavigationController(rootViewController: vc)
            nav.modalPresentationStyle = .pageSheet
            present(nav, animated: true)
        }

        managementVC.onArticleIndexSelected = { [weak self] in
            guard let self else { return }
            let vc = ArticleIndexOverviewViewController()
            let nav = UINavigationController(rootViewController: vc)
            nav.modalPresentationStyle = .pageSheet
            present(nav, animated: true)
        }

        managementVC.onTroubleshootSelected = { [weak self] in
            self?.showTroubleshootingScreen()
        }

        managementVC.onAICoachSelected = { [weak self] in
            self?.presentAICoachPOC()
        }

        // M15 Phase 3.0.5 article-embedding POC (mgmt-tab entry; mirror of
        // the sidebar wiring earlier in this file).
        managementVC.onArticleEmbedPOCSelected = { [weak self] in
            self?.presentArticleEmbedPOC()
        }

        managementVC.onAppSettingsSelected = {
            if let url = URL(string: UIApplication.openSettingsURLString) {
                UIApplication.shared.open(url)
            }
        }

        // Management screen outcomes (shared by management tab and sidebar triggers)
        dictInfoVC.onFinished = { [weak self] outcome in
            self?.handleSourceInfoOutcome(outcome)
        }
        dictResourceEditorVC.onFinished = { [weak self] outcome in
            self?.handleAttachmentsOutcome(outcome)
        }
        groupInfoVC.onFinished = { [weak self] outcome in
            self?.handleCollectionInfoOutcome(outcome)
        }
        groupDictEditorVC.onFinished = { [weak self] outcome in
            self?.handleCollectionMembersOutcome(outcome)
        }
    }

    private func handleSourceInfoOutcome(_ outcome: FlowOutcome) {
        switch outcome {
        case .dismissed:
            managementNav.popToRootViewController(animated: true)

        case .showSecondary(let slot):
            dictResourceEditorVC.present(slot)
            managementNav.pushViewController(dictResourceEditorVC, animated: true)

        case .prepareSecondary(let slot):
            dictResourceEditorVC.present(slot)

        case .workStarted(let message):
            loadingVC = showLoadingModal(message: message)

        case .workFailed:
            hideLoadingModal(loadingVC)
            loadingVC = nil

        case .sourceAdded(let dictId):
            hideLoadingModal(loadingVC) { [weak self] in
                guard let self else { return }
                managementNav.popToRootViewController(animated: false)
                // After import, switch to lookup tab with the new dictionary
                if let dict = DictionaryService.shared.dict(id: dictId) {
                    search(in: OpenMDictScope.dictionary(dict))
                }
            }
            loadingVC = nil

        case .sourceEdited:
            managementNav.popToRootViewController(animated: true)

        case .sourceDeleted:
            managementNav.popToRootViewController(animated: true)

        default:
            break
        }
    }

    /// The resource editor reports nothing; only a placeholder in its place
    /// reports `.dismissed`.
    private func handleAttachmentsOutcome(_ outcome: FlowOutcome) {
        if case .dismissed = outcome {
            managementNav.popToRootViewController(animated: true)
        }
    }

    private func handleCollectionInfoOutcome(_ outcome: FlowOutcome) {
        switch outcome {
        case .dismissed:
            // Don't clear sidebarGroupInfoOriginId here — let the
            // UINavigationControllerDelegate handle the tab switch
            // after the pop animation completes.
            DictionaryService.shared.groupSession.reset()
            managementNav.popToRootViewController(animated: true)

        case .showSecondary:
            managementNav.pushViewController(groupDictEditorVC, animated: true)

        case .collectionCreated(let groupId):
            managementOpenedFromSidebar = false  // creation has its own nav logic
            managementNav.popToRootViewController(animated: false)

            // Select the newly created group and switch to lookup tab
            if let group = DictionaryService.shared.group(id: groupId) {
                search(in: OpenMDictScope.group(group))
            }

        case .collectionChanged:
            // No-op for compact management tab (static content)
            break

        case .collectionDeleted:
            managementOpenedFromSidebar = false  // deletion has its own nav logic
            managementNav.popToRootViewController(animated: true)

        default:
            break
        }
    }

    /// The group dictionary editor reports nothing; only a placeholder in
    /// its place reports `.dismissed`.
    private func handleCollectionMembersOutcome(_ outcome: FlowOutcome) {
        if case .dismissed = outcome {
            managementNav.popToRootViewController(animated: true)
        }
    }

    /// Present the preset dictionary picker as a modal.
    private func presentPresetManager() {
        let setupVC = SetupViewController(mode: .management)
        setupVC.modalPresentationStyle = .pageSheet

        setupVC.onComplete = { }

        present(setupVC, animated: true)
    }

    // MARK: - New User Guide

    private func showNewUserGuide() {
        let listVC = TutorialFeatureListViewController()
        managementNav.pushViewController(listVC, animated: true)
    }

    // MARK: - iCloud Troubleshooting

    private func showTroubleshootingScreen() {
        let troubleshootVC = iCloudTroubleshootingViewController()
        // After nuclear reset: tear down all extra scenes, replace root with a fresh MainSplitVC.
        troubleshootVC.onResetComplete = { [weak self] in
            SceneDelegate.installFreshRoot(in: self?.view.window)
        }

        let nav = UINavigationController(rootViewController: troubleshootVC)
        nav.modalPresentationStyle = .pageSheet
        present(nav, animated: true)
    }

    // MARK: - Tab Selection

    /// The tab that is selected, or nil when none is.
    private var selectedReaderTab: ReaderTab? {
        tabLayout.tab(at: selectedIndex)
    }

    /// Selects `tab`, if the layout has it.
    private func selectReaderTab(_ tab: ReaderTab) {
        guard let index = tabLayout.index(of: tab) else { return }
        selectedIndex = index
    }

    /// The navigation stack `tab` shows.
    private func navigationStack(for tab: ReaderTab) -> UINavigationController {
        switch tab {
        case .query:        return lookupNav
        case .savedEntries: return bookmarksNav
        case .history:      return historyNav
        case .management:   return managementNav
        }
    }

    private func applyTabSelection(for tab: ReaderTab) {
        selectReaderTab(tab)
        switch tab {
        case .savedEntries:
            bookmarkListVC.reload()
        case .history:
            historyListVC.reload()
        case .query, .management:
            break
        }
    }
}

// MARK: - ReaderCompactLayout

extension CompactTabBarController: ReaderCompactLayout {

    var queryList: QueryListViewController { lookupWordListVC }
    var pageContainer: PageContainerViewController { lookupDetailContainer }

    // MARK: Change of width

    func takeOver(_ state: ReaderHandOff) {
        selection = state.selection
        searchSession = windowSession

        // Inject search session into lookup word list
        lookupWordListVC.searchSession = windowSession

        // ALWAYS overwrite — ensures stale articles from a previous collapse
        // are replaced, even when the regular side sends an empty array.
        lookupDetailContainer.restorePages(state.pages, currentIndex: state.currentPageIndex)

        // Push/pop lookup detail based on whether articles exist.
        if !state.pages.isEmpty {
            if lookupNav.viewControllers.last !== lookupDetailContainer {
                lookupNav.pushViewController(lookupDetailContainer, animated: false)
            }
        } else {
            lookupNav.popToRootViewController(animated: false)
        }

        // Select the appropriate tab.  On iPad's first collapse the view may
        // not have loaded yet (viewControllers is nil), so defer the selection
        // until viewDidLoad applies it.
        if let tab = state.tab {
            if isViewLoaded {
                applyTabSelection(for: tab)
            } else {
                pendingTab = tab
            }
        }

        // Reload word list with current context
        if let selection {
            lookupWordListVC.load(selection)
        }

        // Reset search bar to idle — transferring mid-search state across
        // UISearchControllers is unreliable, so we simply clear on transition.
        if lookupWordListVC.isViewLoaded {
            lookupWordListVC.resetSearchState()
        }
    }

    func handOver() -> ReaderHandOff {
        ReaderHandOff(
            selection: selection,
            pages: lookupDetailContainer.allPages,
            currentPageIndex: lookupDetailContainer.currentPageIndex,
            tab: selectedReaderTab
        )
    }

    // MARK: Lookup tab

    /// The Lookup tab is selected and the word list is the top of its
    /// stack: the user is not on another tab nor in an article.
    var isQueryListFrontmost: Bool {
        selectedReaderTab == .query && lookupNav.topViewController === lookupWordListVC
    }

    func showQueryList() {
        lookupNav.popToRootViewController(animated: false)
    }

    func search(in selection: any ScopeSelection) {
        self.selection = selection
        selectReaderTab(.query)
        lookupNav.popToRootViewController(animated: false)
        lookupWordListVC.load(selection)
    }

    func focusQueryField(typing text: String?) {
        selectReaderTab(.query)
        lookupNav.popToRootViewController(animated: false)
        if let text {
            lookupWordListVC.focusSearchBar(withInitialText: text)
        } else {
            lookupWordListVC.focusSearchBar()
        }
    }

    func openEntry(_ opening: QueryOpening) {
        selectReaderTab(.query)
        open(opening)
    }

    func showPage(_ page: PageItem, animated: Bool) {
        selectReaderTab(.query)
        openInLookupTab(page, animated: animated)
    }

    // MARK: Other tabs

    func showSavedEntries() {
        selectReaderTab(.savedEntries)
        bookmarkListVC.reload()
    }

    func showHistory() {
        selectReaderTab(.history)
        historyListVC.reload()
    }

    /// Starts an import, the only slot that takes a file, and hands it the
    /// file a main-queue turn later, once its screen is on the stack.
    func openIncomingFile(_ url: URL, in slot: FlowSlot) {
        selectReaderTab(.management)
        managementVC.onImportSelected?()
        DispatchQueue.main.async { [weak self] in
            self?.dictInfoVC.handleIncomingFile(url)
        }
    }
}

// MARK: - UINavigationControllerDelegate (managementNav)

extension CompactTabBarController: UINavigationControllerDelegate {

    func navigationController(
        _ navigationController: UINavigationController,
        willShow viewController: UIViewController,
        animated: Bool
    ) {
        guard navigationController === managementNav,
              managementOpenedFromSidebar else { return }

        // Editor VC is still showing → not popped yet
        if viewController is any ManagementFlow { return }

        // Editor VC is about to be popped (back button, close button, or
        // swipe gesture) and was opened from the sidebar.  Switch to the
        // Lookup tab immediately in willShow — before the management root
        // VC becomes visible — to avoid the brief flash of the management
        // tab.
        managementOpenedFromSidebar = false
        managementVC.navigationItem.backButtonTitle = nil  // restore default
        DictionaryService.shared.groupSession.reset()
        selectReaderTab(.query)
    }
}

// MARK: - UITabBarControllerDelegate

extension CompactTabBarController: UITabBarControllerDelegate {

    func tabBarController(_ tabBarController: UITabBarController, shouldSelect viewController: UIViewController) -> Bool {
        // Re-tapping the Lookup tab while detail is pushed:
        // UIKit auto-pops to root — also focus the search bar afterward
        // (only when auto-focus is enabled in Settings).
        if viewController === lookupNav
            && selectedViewController === lookupNav
            && lookupNav.topViewController !== lookupWordListVC
            && UserDefaults.standard.searchAutoFocus {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                guard let self,
                      self.lookupNav.topViewController === self.lookupWordListVC else { return }
                self.lookupWordListVC.focusSearchBar()
            }
        }
        return true
    }
}
