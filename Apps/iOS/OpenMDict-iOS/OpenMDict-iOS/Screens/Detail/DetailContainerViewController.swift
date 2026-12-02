//
//  DetailContainerViewController.swift
//  OpenMDict-iOS
//
//  Container managing detail view for different size classes
//  SOURCE OF TRUTH for articles state and navigation bar
//

import UIKit
import Combine
import OpenMDictKit
import PadReaderCore
import PadReaderData

class DetailContainerViewController: UIViewController {
    
    private let instanceID = UUID().uuidString.prefix(8)
    
    // MARK: - Source of Truth
    
    /// The open articles, the compact pager's position and the capacity
    /// limit, with the rules for every change to them.
    private var openPages = OpenPages<ArticleDisplayItem>(
        limit: UserDefaults.standard.articlesCapacity.limit)
    private var articles: [ArticleDisplayItem] { openPages.pages }
    private var currentCompactIndex: Int {
        get { openPages.currentIndex }
        set { openPages.currentIndex = newValue }
    }
    private var layoutMode: ArticleLayoutMode = .columns
    private var appearanceMode: AppearanceMode = UserDefaults.standard.appearanceMode
    /// Seeded from the persisted level when the user has the Remember Zoom Level
    /// toggle on (Settings.app → Appearance); otherwise starts at the default.
    ///
    /// Lazy because `isCompactLayoutInstance` is assigned by the owning
    /// controller *after* `init()` returns (e.g. CompactTabBarController sets
    /// it on its `lookupDetailContainer` immediately after construction).
    /// Inline initialization would always read `false` and pull the regular
    /// trait's persisted value into the compact instance.
    private lazy var zoom = ZoomLevel(
        UserDefaults.shared.initialZoomLevel(compact: isCompactLayoutInstance)
    )
    /// Stored references for in-place zoom/slider updates (avoids rebuilding entire nav bar)
    private weak var zoomSlider: UISlider?
    private weak var zoomRepresentativeItem: UIBarButtonItem?
    /// iOS 15 fallback: stored references for 3 dedicated zoom buttons
    private weak var zoomOutItem: UIBarButtonItem?
    private weak var zoomResetItem: UIBarButtonItem?
    private weak var zoomInItem: UIBarButtonItem?

    /// Current articles capacity limit from Settings.bundle, scaled by device RAM.
    private var articlesCapacityLimit: Int {
        get { openPages.limit }
        set { openPages.limit = newValue }
    }
     
    /// Current lookup context for recording entry-link lookups.
    /// Set by MainSplitViewController whenever the search context changes.
    var lookupContext: (dictId: String?, groupId: String?)?

    /// Called when articles become empty (for compact mode navigation)
    var onArticlesEmptied: (() -> Void)?

    /// Called when Jump Search fails to find the word in the same dictionary.
    /// Fallback: put the word in the search bar (wired by MainSplitVC).
    var onJumpSearchFallback: ((String) -> Void)?

    /// Called when find-in-page search bar becomes active / is dismissed.
    var onSearchActivated: (() -> Void)?
    var onSearchDeactivated: (() -> Void)?

    /// True if this instance belongs to the compact (tab bar) layout path.
    /// Set by `CompactTabBarController` on its `lookupDetailContainer`.
    /// The regular split view's secondary column keeps the default (`false`).
    /// Used to gate `canPerformAction` so only the instance matching the current
    /// layout (regular ↔ compact) claims keyboard shortcuts.
    var isCompactLayoutInstance: Bool = false

    /// True while a `willTransition(to:with:)` animation is in-flight.
    /// Prevents `ensureCorrectChild()` in `viewDidLayoutSubviews` from
    /// fighting with the transition (self.traitCollection is still the OLD
    /// value during the animation block, so ensureCorrectChild would bounce
    /// the child VCs back and forth).
    private var isTransitioning = false

    /// Subscriptions
    private var cancellables = Set<AnyCancellable>()
    
    /// The watch kept for the pending articles of one dictionary id.
    private struct DictWatch {
        /// Re-check on changes that can bring, remove or replace the
        /// dictionary, or change whether a missing one is expected.
        var triggers: [AnyCancellable]
        /// The object the list held for the id at the last check. Weak: a
        /// freed object reads nil, which differs from any listed object.
        weak var bound: MDict?
        /// That object's load-state subscription.
        var loadState: AnyCancellable?
    }

    /// Per-dictionary watches for pending articles (dictId → watch)
    private var pendingDictSubscriptions: [String: DictWatch] = [:]
    
    /// All articles (for state restoration)
    var allArticles: [ArticleDisplayItem] { articles }

    /// Index of the article currently visible to the user.
    /// Regular mode: visible cell in articlesVC. Compact: current pager page.
    var currentVisibleArticleIndex: Int {
        if activeChild === articlesVC {
            return articlesVC.visibleArticleIndex ?? 0
        } else if activeChild === articleVC {
            return articleVC.currentPageIndex
        }
        return currentCompactIndex
    }

    /// Current layout mode (for state restoration)
    var currentLayoutMode: ArticleLayoutMode { layoutMode }
    
    // MARK: - Child View Controllers
    
    private lazy var articlesVC: ArticlesViewController = {
        let vc = ArticlesViewController(pageEnvironment: OpenMDictPageEnvironment())
        vc.delegate = self
        vc.cellDelegate = self
        return vc
    }()

    private lazy var articleVC: ArticleViewController = {
        let vc = ArticleViewController(pageEnvironment: OpenMDictPageEnvironment())
        vc.delegate = self
        return vc
    }()
    
    private var activeChild: UIViewController?
    
    // MARK: - Navigation Bar Items (Regular mode - Segments)
    
    private var layoutSegment: UISegmentedControl {
        let seg = UISegmentedControl(items: ArticleLayoutMode.allCases.map { $0.icon })
        seg.selectedSegmentIndex = layoutMode.rawValue
        seg.addTarget(self, action: #selector(layoutChanged), for: .valueChanged)
        return seg
    }
    
    private let searchController = UISearchController()

    // MARK: - Navigation Bar Items (Compact mode - Menus)

    private lazy var layoutMenu: UIMenu = {
        UIMenu(title: L10n.Detail.layout, children:
           ArticleLayoutMode.allCases.map { mode in
                UIAction(title: mode.title, image: mode.icon) { _ in }
           }
        )
    }()

    /// Thin adapter: bridges shared ZoomLevel.menu factory to this VC's zoom methods.
    private var currentZoomMenu: UIMenu {
        zoom.menu(
            onZoomIn:  { [weak self] in self?.zoomIn() },
            onReset:   { [weak self] in self?.resetZoom() },
            onZoomOut: { [weak self] in self?.zoomOut() }
        )
    }
    
    // MARK: - Lifecycle
    
    override func viewDidLoad() {
        super.viewDidLoad()
        debugLog("📐 [\(instanceID)] DetailContainer.viewDidLoad - safeArea: \(view.safeAreaInsets), frame: \(view.frame)")
        
        view.backgroundColor = .systemGroupedBackground
        
        // Register "Jump Search" menu item for WKWebView text selection
        ArticlePageView.registerJumpSearchMenuItem()

        // Install appropriate child for current traits
        updateChildForTraits(traitCollection)
        updateNavigationBar(for: traitCollection)

        subscribeToAppearanceChanges()
        subscribeToArticlesCapacityChanges()
        subscribeToArticleMoved()
        subscribeToDictMetadataChanges()

        loadPendingArticlesIfReady()
    }
    
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)

        debugLog("📐 [\(instanceID)] DetailContainer.viewWillAppear - safeArea: \(view.safeAreaInsets), frame: \(view.frame)")
    }
    
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        debugLog("📐 [\(instanceID)] DetailContainer.viewDidAppear - safeArea: \(view.safeAreaInsets), frame: \(view.frame)")
        
        // Apply appearance after window is available
        applyAppearance()
    }
    
    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        debugLog("📐 [\(instanceID)] DetailContainer.viewSafeAreaInsetsDidChange - safeArea: \(view.safeAreaInsets)")

        // Child VC's safe area updates after parent's
        // Delay to ensure safe area has propagated to child
        if activeChild === articlesVC {
            DispatchQueue.main.async { [weak self] in
                self?.articlesVC.invalidateLayoutForSafeAreaChange()
            }
        }
    }
    
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        debugLog("📐 [\(instanceID)] DetailContainer.viewDidLayoutSubviews - safeArea: \(view.safeAreaInsets), frame: \(view.frame)")
        if let child = activeChild {
            debugLog("📐 [\(instanceID)] DetailContainer.viewDidLayoutSubviews - child.view.frame: \(child.view.frame)")
        }
        // Skip during willTransition animation — self.traitCollection is still
        // the OLD value, so ensureCorrectChild would incorrectly switch back.
        if !isTransitioning {
            ensureCorrectChild()
        }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if traitCollection.horizontalSizeClass != previousTraitCollection?.horizontalSizeClass {
            ensureCorrectChild()
        }
    }

    private func subscribeToAppearanceChanges() {
        // Cross-window sync via NotificationCenter (when user changes appearance in-app)
        NotificationCenter.default.addObserver(
            forName: .appearanceModeDidChange,
            object: nil,
            queue: .main
        ) { [weak self] notif in
            guard let self else { return }
            let mode = notif.object as? AppearanceMode

            Task { @MainActor in
                guard let mode else { return }
                self.appearanceMode = mode
                self.applyAppearance()
                self.updateNavigationBar(for: self.traitCollection)
            }
        }

        // Settings.bundle sync: detect UserDefaults changes when returning from system Settings.
        // Settings.bundle writes to standard, so bridge the value to shared for Extension visibility.
        // Observe only `.standard` to avoid infinite loops from our own `.shared` writes.
        NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: UserDefaults.standard,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                let stored = UserDefaults.standard.appearanceMode
                guard stored != self.appearanceMode else { return }
                self.appearanceMode = stored
                UserDefaults.shared.setAppearanceModeStamped(stored)
                UserDefaults.standard.appearanceModeTimestamp = UserDefaults.shared.appearanceModeTimestamp
                self.applyAppearance()
                self.updateNavigationBar(for: self.traitCollection)
            }
        }
    }

    /// Detect changes to `articlesCapacity` from Settings.bundle and enforce immediately.
    /// Also bridges the value from `.standard` to `.shared` for Action Extension.
    private func subscribeToArticlesCapacityChanges() {
        // Observe only `.standard` — Settings.bundle writes there.
        // Using `object: nil` would also catch writes to `.shared`,
        // and the bridge line below writes to `.shared`, creating an
        // infinite notification loop that pins the CPU at 100%.
        NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: UserDefaults.standard,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                // Bridge to shared (Action Extension reads shared)
                UserDefaults.shared.articlesCapacity = UserDefaults.standard.articlesCapacity
                UserDefaults.shared.showLookupCount = UserDefaults.standard.showLookupCount
                UserDefaults.shared.showEnhanceDarkMode = UserDefaults.standard.showEnhanceDarkMode

                self.articlesVC.refreshEnhanceDarkModeVisibility()
                self.articleVC.refreshEnhanceDarkModeVisibility()

                let newLimit = UserDefaults.standard.articlesCapacity.limit
                guard newLimit != self.articlesCapacityLimit else { return }
                self.articlesCapacityLimit = newLimit
                self.enforceCapacity()
            }
        }
    }

    override func willTransition(to newCollection: UITraitCollection, with coordinator: UIViewControllerTransitionCoordinator) {
        super.willTransition(to: newCollection, with: coordinator)
        debugLog("📐 [\(instanceID)] DetailContainer.willTransition - from \(traitCollection.horizontalSizeClass.rawValue) to \(newCollection.horizontalSizeClass.rawValue)")

        isTransitioning = true

        coordinator.animate { _ in
            self.updateChildForTraits(newCollection)
            self.updateNavigationBar(for: newCollection)
        } completion: { _ in
            self.isTransitioning = false
            // Use self.traitCollection (the ACTUAL current traits, whether
            // the transition completed or was cancelled).
            self.ensureCorrectChild()
            // Safe area propagation only completes after the transition animation finishes.
            // Force layout rebuild here to ensure correct cell positioning.
            if self.traitCollection.horizontalSizeClass == .regular {
                debugLog("📐 [\(self.instanceID)] DetailContainer.willTransition completion - triggering layout rebuild")
                self.articlesVC.invalidateLayoutForSafeAreaChange()
            }
        }
    }
    
    private func subscribeToArticleMoved() {
        NotificationCenter.default.addObserver(
            forName: .articleMovedToNewScene,
            object: nil,
            queue: .main
        ) { [weak self] notif in
            guard let self else { return }
            // Extract Sendable values immediately
            let articleId = notif.userInfo?["articleId"] as? String
            let sourceSessionId = notif.userInfo?["sourceSessionId"] as? String
            
            Task { @MainActor in
                self.handleArticleMovedToNewScene(articleId: articleId, sourceSessionId: sourceSessionId)
            }
        }
    }

    /// React to DictMetadataService changes (e.g. user toggled enhanceDarkMode).
    /// Re-applies per-dict dark mode enhancement on all visible articles.
    private func subscribeToDictMetadataChanges() {
        DictMetadataService.shared.$revision
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.articlesVC.refreshDarkModeEnhance()
                self.articleVC.refreshDarkModeEnhance()
            }
            .store(in: &cancellables)
    }

    /// Handle notification when an article was dragged to a new window
    private func handleArticleMovedToNewScene(articleId: String?, sourceSessionId: String?) {
        guard let articleId, let sourceSessionId else {
            return
        }

        // Check if this is the source window
        guard let mySessionId = view.window?.windowScene?.session.persistentIdentifier,
              mySessionId == sourceSessionId else {
            return  // Not from this window, ignore
        }

        // Remove the article from this window
        if openPages.removePage(withID: articleId, id: { $0.id }) != nil {
            debugLog("📤 [\(instanceID)] Removed dragged article: \(articleId)")

            syncStateToActiveChild()

            if articles.isEmpty {
                onArticlesEmptied?()
            }
        }
    }
    

    // MARK: - Pending Article Subscriptions

    /// Watches dictionary `id` for the pending articles that wait on it until a
    /// check ends the wait. Each check looks at the object the service lists
    /// under `id` now, so a deleted, failed or re-imported dictionary is seen.
    private func subscribeToDict(id: String) {
        // A watch still in the table keeps its triggers, so it already covers `id`.
        guard pendingDictSubscriptions[id] == nil else { return }
        let listing = DictionaryService.shared.$allDictionaries
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.checkPendingDict(id: id) }
        // Records and iCloud imports change whether a missing dictionary is
        // still expected, without changing the list.
        let records = DictMetadataService.shared.$revision.dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.checkPendingDict(id: id) }
        let imports = CoreDataStack.shared.cloudKitImportCompletedPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.checkPendingDict(id: id) }
        pendingDictSubscriptions[id] = DictWatch(triggers: [listing, records, imports])
    }

    /// Decides for the pending articles of dictionary `id`, from the object
    /// the service lists under `id` now and that object's load state.
    private func checkPendingDict(id: String) {
        guard var watch = pendingDictSubscriptions[id] else { return }
        // Nothing waits on `id` any more (closed or already filled): stop watching.
        guard articles.contains(where: { $0.dictId == id && Self.isPending($0) }) else {
            pendingDictSubscriptions.removeValue(forKey: id)
            return
        }
        // Read now, after the main-queue hop: the list and state are current.
        let dict = DictionaryService.shared.dict(id: id)
        if dict == nil || dict !== watch.bound {
            // Added, removed or replaced: follow the object listed now.
            watch.bound = dict
            watch.loadState = dict?.$state.dropFirst()
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.checkPendingDict(id: id) }
            pendingDictSubscriptions[id] = watch
        }
        let action = PendingPageSource.decide(
            source: dict.map { Self.readiness(of: $0.state) },
            expected: dict == nil && isDictExpected(id: id))
        debugLog("⏳ [\(instanceID)] Pending on \(id): \(action)")
        guard action != .keepWaiting else { return }
        // Removed before acting, so that a watch armed meanwhile (for example
        // from onArticlesEmptied) is not swallowed.
        pendingDictSubscriptions.removeValue(forKey: id)
        switch action {
        case .resolve:
            if let dict { handleDictLoaded(dict) }
        case .giveUp:
            markLoadFailed(dictId: id)
        case .sourceGone:
            endWaitForGoneDict(dictId: id)
        case .keepWaiting:
            break
        }
    }

    /// How far a listed dictionary has come, as the pending-article decision
    /// reads it.
    private nonisolated static func readiness(of state: MDictLoadState) -> PendingPageSource.Readiness {
        switch state {
        case .loaded:
            return .ready
        case .unloaded, .loading, .metadataLoaded:
            return .opening
        case .error:
            // Nothing loads a failed dictionary again by itself.
            return .failed
        }
    }

    /// Whether a dictionary the service does not list may still join it: the
    /// library has not been read yet, or, with iCloud sync on, its files are
    /// downloading or can still come (its record says they are in iCloud or
    /// will be uploaded), or its complete folder may be adopted again when its
    /// record comes back after an iCloud reset. Offline, nothing else arrives.
    private func isDictExpected(id: String) -> Bool {
        guard DictionaryService.shared.hasListedDictionaries else { return true }
        guard SyncModeService.shared.isCloudSyncEnabled,
              SourcePathRules.isUsableSourceID(id) else { return false }
        let records = DictMetadataService.shared
        if records.downloadingDictIds.contains(id) { return true }
        if let record = records.find(dictId: id) {
            switch CloudSyncStatus(rawValue: record.cloudSyncStatus) {
            case .synced?, .pending?, .error?: return true
            case .tooLarge?, nil: return false
            }
        }
        let stack = CoreDataStack.shared
        return (stack.isMirroringResetSuspected || stack.lastSuccessfulImportEnd == nil)
            && DictionaryStorageService.shared.hasCompleteDictionary(id: id)
    }

    /// Stops watching dictionaries for pending articles. Called on the
    /// container a layout transfer leaves: the next transfer back replaces its
    /// articles and watches again (restoreArticles), and a container that is
    /// not shown must not close articles or fire onArticlesEmptied meanwhile.
    func stopWatchingDictionaries() { pendingDictSubscriptions.removeAll() }

    /// Dictionary `dictId` is not listed and not expected, so its pending
    /// articles stop waiting. One the user opened in this session stays and
    /// says the dictionary is not imported; re-opening it looks it up again.
    /// One restored from the saved scene closes: the user has not asked for
    /// it in this session, so there is nothing to answer.
    private func endWaitForGoneDict(dictId: String) {
        // The closures run while `openPages` is being changed: they must
        // not read `articles`, `currentCompactIndex` or `openPages`.
        let marked = openPages.resolvePending(
            id: { $0.id },
            isPending: { Self.isPending($0) },
            resolve: { article in
                guard article.dictId == dictId, article.origin == .opened else { return nil }
                var gone = article
                gone.contentState = .unavailable
                return .missing(gone)
            },
            onStep: { step in
                if case .markedMissing(_, let pending) = step {
                    debugLog("📭 Dictionary not imported: \(pending.word) in \(dictId)")
                }
            })
        if marked { syncStateToActiveChild() }
        // What still waits on `dictId` was restored.
        removeOrphanedArticles(dictId: dictId)
    }

    /// A dictionary whose load ended in an error does not load again by itself;
    /// its pending articles stop waiting and say so. Re-opening one looks it up again.
    private func markLoadFailed(dictId: String) {
        // The closures run while `openPages` is being changed: they must
        // not read `articles`, `currentCompactIndex` or `openPages`.
        let changed = openPages.resolvePending(
            id: { $0.id },
            isPending: { Self.isPending($0) },
            resolve: { article in
                guard article.dictId == dictId else { return nil }
                var failed = article
                failed.contentState = .loadFailed
                return .missing(failed)
            },
            onStep: { step in
                if case .markedMissing(_, let pending) = step {
                    debugLog("⚠️ Dictionary failed to load: \(pending.word) in \(dictId)")
                }
            })
        if changed { syncStateToActiveChild() }
    }

    /// Remove pending articles whose dictionary no longer exists (e.g. deleted after session save).
    private func removeOrphanedArticles(dictId: String) {
        let removed = openPages.removePages { $0.dictId == dictId && Self.isPending($0) }
        guard !removed.isEmpty else { return }

        for article in removed.reversed() {
            debugLog("🗑️ Removing orphaned article: \(article.word) (dict \(dictId) not imported)")
        }

        syncStateToActiveChild()

        if articles.isEmpty {
            onArticlesEmptied?()
        }
    }

    /// When a subscribed dictionary loads, update its pending articles
    private func handleDictLoaded(_ dict: MDict) {
        if fillPendingArticles(from: { $0.dictId == dict.id ? dict : nil }) {
            syncStateToActiveChild()
        }
    }
    
    /// Load pending articles if their dictionaries are already loaded
    /// Called on viewDidLoad to handle cases where dict loaded before this VC
    private func loadPendingArticlesIfReady() {
        let loaded = fillPendingArticles(from: { article in
            guard let dict = DictionaryService.shared.dict(id: article.dictId),
                  dict.state == .loaded else { return nil }
            return dict
        })
        if loaded {
            syncStateToActiveChild()
        }
    }

    /// Looks up every pending article whose dictionary `dictionary` gives
    /// (loaded) and fills it with the result, or marks it not found. An
    /// article a fallback found under another key takes that key's id; when
    /// an article with that id is already shown, the pending one is dropped
    /// instead (as `handleEntryLink` does) so that no two articles share an
    /// id. Returns whether any article changed.
    private func fillPendingArticles(from dictionary: (ArticleDisplayItem) -> MDict?) -> Bool {
        // Set by the resolver for the page it was just asked about; the step
        // for that page is reported before the resolver runs again.
        var sourceID = ""
        // The closures run while `openPages` is being changed: they must
        // not read `articles`, `currentCompactIndex` or `openPages`.
        return openPages.resolvePending(
            id: { $0.id },
            isPending: { Self.isPending($0) },
            resolve: { article in
                guard let dict = dictionary(article) else { return nil }
                sourceID = dict.id
                if let entry = dict.lookup(article.word) {
                    return .found(article.filled(with: entry))
                }
                var missing = article
                missing.contentState = .notFound
                return .missing(missing)
            },
            onStep: { step in
                switch step {
                case .dropped(_, let pending, let resolved):
                    debugLog("📖 Pending article \(pending.word) found \(resolved.word), already shown; dropped")
                case .filled(_, let pending, _):
                    debugLog("📖 Loaded pending article: \(pending.word) from \(sourceID)")
                case .markedMissing(_, let pending):
                    debugLog("⚠️ Word not found: \(pending.word) in \(sourceID)")
                }
            }
        )
    }
    
    // MARK: - Child Management
    
    private func updateChildForTraits(_ traits: UITraitCollection) {
        let shouldUseArticlesVC = traits.horizontalSizeClass == .regular
        let targetChild = shouldUseArticlesVC ? articlesVC : articleVC

        debugLog("📐 [\(instanceID)] DetailContainer.updateChildForTraits - shouldUseArticlesVC: \(shouldUseArticlesVC), current activeChild: \(activeChild == nil ? "nil" : (activeChild === articlesVC ? "articlesVC" : "articleVC"))")
        debugLog("📐 [\(instanceID)] DetailContainer.updateChildForTraits - my safeArea: \(view.safeAreaInsets), my frame: \(view.frame)")

        guard targetChild !== activeChild else {
            print("[\(instanceID)] 🔄 → Already correct child, skipping")
            return
        }

        // Capture state from outgoing child before removing
        if activeChild === articleVC {
            // Switching from compact → regular: capture current page index
            currentCompactIndex = articleVC.currentPageIndex
        } else if activeChild === articlesVC {
            // Switching from regular → compact: capture visible article index
            currentCompactIndex = articlesVC.visibleArticleIndex ?? 0
        }

        // Remove old child
        if let old = activeChild {
            old.willMove(toParent: nil)
            old.view.removeFromSuperview()
            old.removeFromParent()
        }
        
        // Add new child
        addChild(targetChild)
        targetChild.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(targetChild.view)
        NSLayoutConstraint.activate([
            // ORIGINAL: view.topAnchor
            targetChild.view.topAnchor.constraint(equalTo: view.topAnchor),
            targetChild.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            targetChild.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            targetChild.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        targetChild.didMove(toParent: self)
        activeChild = targetChild
        debugLog("📐 [\(instanceID)] DetailContainer.updateChildForTraits - after install, child.view.frame: \(targetChild.view.frame)")

        // Sync state to new child
        syncStateToActiveChild()
    }
    
    private func syncStateToActiveChild() {
        let childName = activeChild === articlesVC ? "articlesVC" : activeChild === articleVC ? "articleVC" : "nil"
        debugLog("🔄 [\(instanceID)] syncStateToActiveChild: \(articles.count) articles, activeChild=\(childName), compactIdx=\(currentCompactIndex)")
        if activeChild === articlesVC {
            articlesVC.configure(articles: articles, animated: false)
            articlesVC.applyLayout(layoutMode, animated: false)
        } else {
            articleVC.configure(articles: articles, currentIndex: currentCompactIndex)
        }
    }
    
    /// Defensive check: correct child VC if trait change animation was skipped or interrupted.
    /// O(1) pointer comparison in the normal case.
    private func ensureCorrectChild() {
        let shouldUseArticlesVC = traitCollection.horizontalSizeClass == .regular
        let targetChild: UIViewController = shouldUseArticlesVC ? articlesVC : articleVC
        guard targetChild !== activeChild else { return }

        debugLog("⚠️ [\(instanceID)] ensureCorrectChild: MISMATCH — expected \(shouldUseArticlesVC ? "articlesVC" : "articleVC"), correcting")
        updateChildForTraits(traitCollection)
        updateNavigationBar(for: traitCollection)
    }

    // MARK: - Navigation Bar

    private func updateNavigationBar(for traits: UITraitCollection) {
        let isRegular = traits.horizontalSizeClass == .regular
        
        navigationItem.title = nil
        navigationItem.titleView = nil
        navigationItem.largeTitleDisplayMode = .never
        
        if isRegular {
            setupRegularNavigationBar()
            if #available(iOS 16, *) {
                setupSearchBar(placeholder: L10n.Detail.keywordsPlaceholder)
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
                        title: L10n.Detail.layout,
                        image: .init(systemName: "rectangle.and.text.magnifyingglass"),
                        menu: layoutMenu
                    ),
                    items: [.init(customView: layoutSegment)]
                ),
                .optionalGroup(
                    customizationIdentifier: "appearance",
                    representativeItem: .init(
                        title: L10n.Detail.appearance,
                        image: appearanceMode.icon,
                        menu: appearanceMode.menu { [weak self] m in self?.setAppearanceMode(m) }
                    ),
                    items: [.init(customView: appearanceMode.segmentedControl(target: self, action: #selector(appearanceChanged)))]
                ),
            ]

            let sliderContainer = makeZoomSliderContainer()
            let sliderItem = UIBarButtonItem(customView: sliderContainer)

            let zRep = UIBarButtonItem(title: L10n.Detail.zoom, image: .init(systemName: "textformat.size"), menu: currentZoomMenu)
            zoomRepresentativeItem = zRep

            navigationItem.centerItemGroups = [
                .fixedGroup(
                    representativeItem: zRep,
                    items: [sliderItem]
                ),
            ]
            
            navigationItem.trailingItemGroups = []

        } else {
            // iOS 15: Best effort with standard items
            navigationItem.leftBarButtonItems = [
                .init(customView: layoutSegment),
                .init(customView: appearanceMode.segmentedControl(target: self, action: #selector(appearanceChanged))),
            ]

            let zIn15 = UIBarButtonItem(title: L10n.Detail.zoomIn, image: .init(systemName: "plus.magnifyingglass"), primaryAction: UIAction { [weak self] _ in self?.zoomIn() })
            zIn15.isEnabled = zoom.canZoomIn
            let zReset15 = UIBarButtonItem(title: L10n.Detail.reset, image: .init(systemName: "1.magnifyingglass"), primaryAction: UIAction { [weak self] _ in self?.resetZoom() })
            zReset15.isEnabled = !zoom.isDefault
            let zOut15 = UIBarButtonItem(title: L10n.Detail.zoomOut, image: .init(systemName: "minus.magnifyingglass"), primaryAction: UIAction { [weak self] _ in self?.zoomOut() })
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
                        title: L10n.Detail.appearance,
                        image: appearanceMode.icon,
                        menu: appearanceMode.menu { [weak self] m in self?.setAppearanceMode(m) }
                    ),
                    items: [.init(customView: appearanceMode.segmentedControl(target: self, action: #selector(appearanceChanged)))]
                ),
                {
                    let sliderContainer = self.makeZoomSliderContainer()
                    let sliderItem = UIBarButtonItem(customView: sliderContainer)
                    let zRep = UIBarButtonItem(title: L10n.Detail.currentLevel(self.zoom.displayString), image: .init(systemName: "textformat.size"), menu: self.currentZoomMenu)
                    self.zoomRepresentativeItem = zRep
                    return .optionalGroup(customizationIdentifier: "zoom", representativeItem: zRep, items: [sliderItem])
                }(),
            ]
        } else {
            navigationItem.leftBarButtonItems = []
            let zMenu = UIBarButtonItem(title: L10n.Detail.zoom, image: .init(systemName: "textformat.size"), menu: currentZoomMenu)
            zoomRepresentativeItem = zMenu
            navigationItem.rightBarButtonItems = [
                zMenu,
                .init(title: L10n.Detail.appearance, image: .init(systemName: "circle.lefthalf.filled"),
                      menu: appearanceMode.menu { [weak self] m in self?.setAppearanceMode(m) }),
            ]
        }
    }
    
    private func setupSearchBar(placeholder: String) {
        searchController.delegate = self
        searchController.searchResultsUpdater = self
        searchController.searchBar.autocapitalizationType = .none
        searchController.searchBar.placeholder = placeholder

        navigationItem.searchController = searchController
        if #available(iOS 26, *) {
            navigationItem.preferredSearchBarPlacement = .integratedButton
        } else if #available(iOS 16, *) {
            navigationItem.preferredSearchBarPlacement = .inline
        }
    }

    // MARK: - Articles Capacity

    private func logEviction(_ evicted: Int) {
        guard evicted > 0 else { return }
        debugLog("📦 [\(instanceID)] Evicted \(evicted) oldest articles (capacity: \(articlesCapacityLimit))")
    }

    private nonisolated static func isPending(_ article: ArticleDisplayItem) -> Bool {
        if case .pending = article.contentState { return true }
        return false
    }

    /// Called when the capacity setting changes to a lower value.
    /// Trims excess articles, adjusts compact index, and syncs to active child.
    private func enforceCapacity() {
        let evicted = openPages.enforceLimit()
        guard evicted > 0 else { return }
        logEviction(evicted)
        syncStateToActiveChild()
        if articles.isEmpty {
            onArticlesEmptied?()
        }
    }

    // MARK: - Public API (called by MainSplitVC)

    func pushArticle(_ article: ArticleDisplayItem, animated: Bool) {
        let pushed = openPages.push(
            article,
            id: { $0.id },
            phase: { Self.repushPhase(of: $0.contentState) },
            resetsCurrent: activeChild !== articlesVC)
        // The article that ends up in the list: the incoming one, or the
        // one already shown under the same id when that one knows more.
        let shown = pushed.shown
        markOpened(id: shown.id)
        // A pending article must always have its dictionary watched,
        // or nothing would ever fill it.
        if pushed.needsResolver {
            subscribeToDict(id: shown.dictId)
        }
        logEviction(pushed.evicted)

        // Update child
        if activeChild === articlesVC {
            articlesVC.configure(articles: articles, animated: animated)
            articlesVC.scrollToArticle(shown, animated: animated)
        } else {
            articleVC.configure(articles: articles, currentIndex: 0)
        }

        // Donate the activity for Siri Suggestions, Spotlight search, and Handoff.
        self.userActivity = shown.userActivity
    }

    /// The user asked for the open article `id` again: from now on it counts as
    /// opened in this session. It is at the front, because the push or move
    /// that precedes this just put it there and trimmed the list, so the
    /// replacement evicts nothing and leaves the current index alone.
    private func markOpened(id: String) {
        guard let front = articles.first, front.id == id, front.origin == .restored else { return }
        var opened = front
        opened.origin = .opened
        _ = openPages.insertAtFront(opened, id: { $0.id }, resetsCurrent: false)
    }

    private nonisolated static func repushPhase(of state: ArticleContentState) -> PageRepush.Phase {
        switch state {
        case .pending: return .waiting
        case .loaded: return .shown
        case .notFound, .unavailable, .loadFailed: return .missing
        }
    }

    func preloadArticle(_ article: ArticleDisplayItem) {
        guard openPages.preload(article) else { return }

        // If pending, subscribe to the dictionary's load state
        if case .pending = article.contentState {
            subscribeToDict(id: article.dictId)
        }
    }
    
    /// Clear all articles and cancel pending subscriptions.
    /// Called after a layout transfer so only the receiving side owns the data.
    func clearArticles() {
        openPages.clear()
        pendingDictSubscriptions.removeAll()
        if isViewLoaded {
            syncStateToActiveChild()
        }
        // Note: do NOT fire onArticlesEmptied — this is a transfer cleanup,
        // not a user-initiated close.  The nav stack should stay as-is.
    }

    /// Restore articles from state transfer (compact ↔ regular).
    /// Replaces all current articles and syncs to active child.
    func restoreArticles(_ newArticles: [ArticleDisplayItem], currentIndex: Int) {
        debugLog("🔄 [\(instanceID)] restoreArticles: \(newArticles.count) articles, currentIndex=\(currentIndex), isViewLoaded=\(isViewLoaded), activeChild=\(activeChild === articlesVC ? "articlesVC" : activeChild === articleVC ? "articleVC" : "nil")")

        // Cancel stale subscriptions from previous transfer
        pendingDictSubscriptions.removeAll()

        openPages.restore(newArticles, currentIndex: currentIndex)

        // Subscribe to pending dict loads — articles transferred from another
        // DetailContainer lose their Combine subscriptions, so we must re-subscribe.
        for article in articles {
            if case .pending = article.contentState {
                subscribeToDict(id: article.dictId)
            }
        }

        if isViewLoaded {
            loadPendingArticlesIfReady()
            syncStateToActiveChild()
        }
    }

    func closeArticle(_ article: ArticleDisplayItem) {
        guard openPages.close(article, tracksCurrent: activeChild !== articlesVC) != nil else { return }

        if activeChild === articlesVC {
            articlesVC.configure(articles: articles, animated: true)
        } else {
            articleVC.configure(articles: articles, currentIndex: currentCompactIndex)
        }

        if articles.isEmpty {
            onArticlesEmptied?()
        }
    }
    
    /// Set layout mode (for state restoration)
    func setLayoutMode(_ mode: ArticleLayoutMode) {
        layoutMode = mode
        // Will be applied when view loads
    }
    
    // MARK: - Actions
    
    @objc private func layoutChanged(_ sender: UISegmentedControl) {
        guard let mode = ArticleLayoutMode(rawValue: sender.selectedSegmentIndex) else { return }
        layoutMode = mode
        articlesVC.applyLayout(mode, animated: true)
    }
    
    @objc private func appearanceChanged(_ sender: UISegmentedControl) {
        appearanceMode = AppearanceMode(rawValue: sender.selectedSegmentIndex) ?? .system
        setAppearanceMode(appearanceMode)
    }

    /// Set appearance mode and broadcast to all windows.
    /// Dual-write: standard (Settings.bundle consistency) + shared (Extension visibility).
    /// Both sides are stamped so the merge logic in AppDelegate knows which is newer.
    private func setAppearanceMode(_ mode: AppearanceMode) {
        UserDefaults.shared.setAppearanceModeStamped(mode)
        UserDefaults.standard.appearanceMode = mode
        UserDefaults.standard.appearanceModeTimestamp = UserDefaults.shared.appearanceModeTimestamp
        NotificationCenter.default.post(name: .appearanceModeDidChange, object: mode)
    }
    
    private func applyAppearance() {
        view.window?.overrideUserInterfaceStyle = appearanceMode.userInterfaceStyle

        // Refresh nav bar to update representativeItem icon
        updateNavigationBar(for: traitCollection)
    }

    // MARK: - Zoom

    func zoomIn() {
        guard !articles.isEmpty else { return }
        zoom.zoomIn()
        applyZoom()
    }

    func zoomOut() {
        guard !articles.isEmpty else { return }
        zoom.zoomOut()
        applyZoom()
    }

    func resetZoom() {
        guard !articles.isEmpty else { return }
        zoom.reset()
        applyZoom()
    }

    private func applyZoom() {
        debugLog("🔍 Zoom level: \(zoom.displayString)")

        // Apply to child VCs
        articlesVC.setZoomLevel(zoom.current)
        articleVC.setZoomLevel(zoom.current)

        // Update zoom controls in-place (avoids rebuilding entire nav bar)
        if let idx = ZoomLevel.levels.firstIndex(of: zoom.current) {
            zoomSlider?.value = Float(idx)  // iOS 16+ slider
        }
        // iOS 15 fallback: dedicated buttons
        zoomOutItem?.isEnabled = zoom.canZoomOut
        zoomResetItem?.isEnabled = !zoom.isDefault
        zoomResetItem?.title = zoom.displayString
        zoomInItem?.isEnabled = zoom.canZoomIn
        zoomRepresentativeItem?.menu = currentZoomMenu
        // Compact representative shows current level in title
        if traitCollection.horizontalSizeClass != .regular {
            zoomRepresentativeItem?.title = L10n.Detail.currentLevel(zoom.displayString)
        }

        // Persist for next session (no-op when the toggle is off).
        // Regular and compact instances persist to separate keys so the
        // runtime independence between them survives across launches.
        UserDefaults.shared.persistZoomLevelIfEnabled(
            zoom.current, compact: isCompactLayoutInstance
        )
    }

    // MARK: - Zoom Slider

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

    // MARK: - Find in Page

    /// Whether the search bar (find/highlight) is currently active
    var isSearchActive: Bool { searchController.isActive }

    /// Dismiss the search bar (called by Esc smart dismiss)
    func dismissSearch() { searchController.isActive = false }

    // MARK: - Jump Search

    /// Look up selected text in the same dictionary — as typed, or with its
    /// full-width characters folded (titled "selection → key" then). If
    /// found, push as new article. If not found, fall back to the search
    /// bar via onJumpSearchFallback, whose related forms and suggestions
    /// cover inflections and spelling; a selection in a bilingual article
    /// is mostly a translation, which the reader's other fallbacks would
    /// map onto an unrelated headword.
    private func performJumpSearch(word: String, dictId: String) {
        guard let dict = DictionaryService.shared.dict(id: dictId),
              let article = DictionaryService.shared.lookup(word, in: dict, fallbacks: .width) else {
            // Not found in same dictionary → fall back to search bar
            onJumpSearchFallback?(word)
            return
        }
        // Found → push as new article
        pushArticle(article, animated: true)

        // Record lookup history under the key shown
        let ctx = lookupContext ?? (nil, "all")
        LookupHistoryService.shared.recordLookup(
            word: article.word, dictId: dictId,
            lookupContextDictId: ctx.dictId, lookupContextGroupId: ctx.groupId
        )
    }

    // MARK: - Keyboard Shortcut Handlers (called via responder chain from buildMenu)

    @objc func handleFindShortcut() {
        if activeChild === articlesVC {
            // Regular mode: toggle search bar
            if searchController.isActive {
                searchController.isActive = false
            } else {
                searchController.isActive = true
                searchController.searchBar.becomeFirstResponder()
            }
        } else if activeChild === articleVC {
            // Compact mode: toggle WKWebView find
            if #available(iOS 16.0, *) {
                articleVC.toggleFind()
            }
        }
    }

    @objc func previousPageShortcut() { navigatePage(direction: -1) }
    @objc func nextPageShortcut() { navigatePage(direction: 1) }

    private func navigatePage(direction: Int) {
        // Compact mode: page through ArticleVC's pager
        if activeChild === articleVC {
            let newIndex = articleVC.currentPageIndex + direction
            guard newIndex >= 0, newIndex < articles.count else { return }
            articleVC.navigateToPage(newIndex, animated: true)
            return
        }
        // Regular mode: scroll ArticlesVC in list layout
        guard layoutMode == .list, !articles.isEmpty else { return }
        let pageHeight = articlesVC.view.bounds.height
        guard pageHeight > 0 else { return }
        let currentPage = Int(round(articlesVC.currentScrollOffset.y / pageHeight))
        let targetPage = currentPage + direction
        guard targetPage >= 0, targetPage < articles.count else { return }
        articlesVC.scrollToItem(at: IndexPath(item: targetPage, section: 0), animated: true)
    }

    // MARK: - Appearance Toggle (⇧⌘A)

    /// Cycle appearance: light → system → dark → light
    func toggleAppearance() {
        let next: AppearanceMode
        switch appearanceMode {
        case .light: next = .system
        case .system: next = .dark
        case .dark: next = .light
        }
        setAppearanceMode(next)
    }

    // MARK: - Layout Switching (⌘1/2/3)

    /// Switch to a specific layout mode (called by keyboard shortcut)
    func switchLayout(to mode: ArticleLayoutMode) {
        guard mode != layoutMode else { return }
        layoutMode = mode
        articlesVC.applyLayout(mode, animated: true)
        updateNavigationBar(for: traitCollection)
    }

    // MARK: - canPerformAction

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        // Two DetailContainerVC instances exist per scene — the regular split
        // view's secondary column AND CompactTabBarController's
        // `lookupDetailContainer`.  Only the one matching the current layout
        // should claim shortcuts; otherwise the off-screen sibling intercepts
        // (Xcode logs show the handler fired but the user sees no UI response).
        let collapsed = splitViewController?.isCollapsed ?? false
        if isCompactLayoutInstance != collapsed {
            return false
        }
        // ⌘F: Find — iOS 16+, both regular and compact
        if action == #selector(handleFindShortcut) {
            if #available(iOS 16.0, *) {
                return true
            }
            return false
        }
        // ⌘[/]: Page nav — compact with multiple articles, or regular + list layout
        if action == #selector(previousPageShortcut) || action == #selector(nextPageShortcut) {
            if activeChild === articleVC && articles.count > 1 { return true }
            return traitCollection.horizontalSizeClass == .regular && layoutMode == .list
        }
        return super.canPerformAction(action, withSender: sender)
    }
}

// MARK: - ArticlesViewControllerDelegate

extension DetailContainerViewController: ArticlesViewControllerDelegate {
    func articlesViewController(_ vc: ArticlesViewController, didCloseArticle article: ArticleDisplayItem) {
        closeArticle(article)
    }
    
    func articlesViewController(_ vc: ArticlesViewController, didSelectArticle article: ArticleDisplayItem) {
        print("📖 Selected: \(article.word)")

        // Donate the activity for Siri Suggestions, Spotlight search, and Handoff.
        // Setting userActivity on the VC lets UIKit manage becomeCurrent/resignCurrent.
        self.userActivity = article.userActivity
    }
    
    func articlesViewController(_ vc: ArticlesViewController, didRequestFocusOn article: ArticleDisplayItem) {
        // Switch to columns
        layoutMode = .columns

        // Update child and nav bar
        articlesVC.configure(articles: articles, animated: false)
        articlesVC.applyLayout(.columns, animated: true)
        articlesVC.scrollToArticle(article, animated: true)
        updateNavigationBar(for: traitCollection)
    }

    func articlesViewController(_ vc: ArticlesViewController, didRequestJumpSearch word: String, inDict dictId: String) {
        performJumpSearch(word: word, dictId: dictId)
    }

    func articlesViewController(_ vc: ArticlesViewController, didRequestNewWindow article: ArticleDisplayItem) {
        let session = view.window?.windowScene?.session
        SceneDelegate.openNewWindow(for: article, sourceSession: session)
        closeArticle(article)
    }
}

// MARK: - ArticleCellDelegate (Entry Links)

extension DetailContainerViewController: ArticleCellDelegate, ArticleViewControllerDelegate {

    /// Handle a tapped cross-reference link.
    ///
    /// `fragment` is the in-page anchor id from `entry://word#anchor` URLs
    /// (nil for plain `entry://word`).  When set, after the target article
    /// is loaded / brought to front, we tell the active child to scroll
    /// its first page's WebView to that DOM id.  The page-view side handles
    /// the load-state subtleties (apply immediately if already loaded, or
    /// stash for didFinish if still loading).
    private func handleEntryLink(word: String, fragment: String?, dictId: String) {
        // The key the article shown for this link is of: the word itself,
        // or the key a lookup fallback matched (shown as "word → key").
        var shownWord = word
        let resetsCurrent = activeChild === articleVC
        let wantedID = "\(dictId):\(word)"
        // The article bringToFront would move (first match).
        let open = articles.first { $0.id == wantedID }
        let retries = open.map { linkRetries($0, dictId: dictId) } ?? false
        if let open, !retries,
           let evicted = openPages.bringToFront(withID: wantedID, id: { $0.id }, resetsCurrent: resetsCurrent) {
            logEviction(evicted)
            markOpened(id: wantedID)
            // A waiting article must have its dictionary watched; harmless when it is.
            if Self.isPending(open) { subscribeToDict(id: dictId) }
        } else {
            // Create new article - try to load content if dictionary is ready.
            // Use preferredTitle (userDisplayName → extractedTitle → metadata.title
            // → originalFileName → id) so dicts without an MDX header title
            // (e.g. some imported dictionaries) still get a human-readable name in the article header
            // instead of the SHA256 dictId.
            let dict = DictionaryService.shared.dict(id: dictId)
            // A dictionary that is not listed has no title here; an open article of it
            // (normally the one whose link was tapped) still carries its name.
            let dictName = dict?.preferredTitle
                ?? articles.first(where: { $0.dictId == dictId })?.dictName
                ?? dictId

            var article = ArticleDisplayItem.pending(word: word, dictId: dictId, dictName: dictName)
            if let dict = dict, let entry = dict.lookup(word) {
                article = article.filled(with: entry)
            } else {
                // Dictionary not loaded yet, subscribe to its load state
                subscribeToDict(id: dictId)
            }
            shownWord = article.word
            // A fallback may have found it under another key: the article it
            // retries must not stay behind under the word's id.
            if open != nil, article.id != wantedID {
                _ = openPages.removePage(withID: wantedID, id: { $0.id })
            }
            // A fallback may have matched a key that is already shown;
            // that article is replaced.
            logEviction(openPages.insertAtFront(article, id: { $0.id }, resetsCurrent: resetsCurrent))
        }

        if activeChild === articleVC {
            articleVC.configure(articles: articles, currentIndex: 0)
            articleVC.scrollFirstPage(toAnchor: fragment)
        } else {
            articlesVC.configure(articles: articles, animated: true)
            articlesVC.scrollToArticle(articles.first!, animated: true)
            articlesVC.scrollFirstCell(toAnchor: fragment)
        }

        // Record lookup history, under the key shown, using the current lookup context
        let ctx = lookupContext ?? (nil, "all")
        LookupHistoryService.shared.recordLookup(
            word: shownWord, dictId: dictId,
            lookupContextDictId: ctx.dictId, lookupContextGroupId: ctx.groupId
        )
    }

    /// Whether a link into dictionary `dictId` looks the open article `open`
    /// up again instead of moving it to the front. Only an article that shows
    /// nothing is retried, weighed like a request that arrives still waiting,
    /// as pushArticle weighs one.
    /// A not-imported article is always retried, so its dictionary is judged
    /// again: it fills, waits for a dictionary now on its way, or says not
    /// imported again one turn later. Any other is retried while its dictionary
    /// is listed, or is not listed but expected, where the pending copy waits
    /// for it and fills. For a dictionary that is neither, a retry could only
    /// replace it with a not-imported page, so the article keeps what it says.
    private func linkRetries(_ open: ArticleDisplayItem, dictId: String) -> Bool {
        let phase = Self.repushPhase(of: open.contentState)
        guard PageRepush.decide(open: phase, new: .waiting).choice == .takeNew else { return false }
        if open.contentState == .unavailable { return true }
        return DictionaryService.shared.dict(id: dictId) != nil || isDictExpected(id: dictId)
    }

    func articleCell(_ cell: ArticleCell, didTapEntryLink word: String, fragment: String?, inDict dictId: String) {
        debugLog("📖 Entry link (cell): \(word)\(fragment.map { "#\($0)" } ?? "") in \(dictId)")
        handleEntryLink(word: word, fragment: fragment, dictId: dictId)
    }

    func articleViewController(_ vc: ArticleViewController, didTapEntryLink word: String, fragment: String?, inDict dictId: String) {
        debugLog("📖 Entry link (vc): \(word)\(fragment.map { "#\($0)" } ?? "") in \(dictId)")
        handleEntryLink(word: word, fragment: fragment, dictId: dictId)
    }

    func articleViewController(_ vc: ArticleViewController, didRequestJumpSearch word: String, inDict dictId: String) {
        performJumpSearch(word: word, dictId: dictId)
    }

    func articleViewController(_ vc: ArticleViewController, didChangePage index: Int) {
        currentCompactIndex = index
        if index < articles.count {
            self.userActivity = articles[index].userActivity
        }
    }

    func articleViewController(_ vc: ArticleViewController, didCloseArticle article: ArticleDisplayItem) {
        closeArticle(article)
    }
}

extension DetailContainerViewController: UISearchControllerDelegate {
    
    func presentSearchController(_ searchController: UISearchController) {
        //Swift.debugPrint("UISearchControllerDelegate invoked method: \(#function).")
    }
    
    func willPresentSearchController(_ searchController: UISearchController) {
        //Swift.debugPrint("UISearchControllerDelegate invoked method: \(#function).")
    }
    
    func didPresentSearchController(_ searchController: UISearchController) {
        onSearchActivated?()
    }

    func willDismissSearchController(_ searchController: UISearchController) {
        // Clear find-in-page highlights when the search bar is dismissed
        if #available(iOS 16, *) {
            articlesVC.highlightKeywordInAllCells(nil)
        }
    }

    func didDismissSearchController(_ searchController: UISearchController) {
        onSearchDeactivated?()
    }
}

// MARK: - UISearchResultsUpdating (Regular mode - JS highlight)

extension DetailContainerViewController: UISearchResultsUpdating {
    func updateSearchResults(for searchController: UISearchController) {
        if #available(iOS 16, *) {
            let keyword = searchController.searchBar.text
            articlesVC.highlightKeywordInAllCells(keyword)
        }
    }
}
