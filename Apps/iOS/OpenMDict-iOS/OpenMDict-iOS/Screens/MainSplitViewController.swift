//
//  MainSplitViewController.swift
//  OpenMDict-iOS
//
//  Triple column split view controller with dual-mode support:
//  - Lookup Mode: WordList + DetailContainer (default)
//  - Management Mode: DictInfo (import/edit dictionary)
//

import UIKit
import OpenMDictKit
import PadReaderCore
import PadReaderUI

// MARK: - App Mode

enum AppMode {
    case lookup      // Default: word search and article display
    case management  // Dictionary management and import
}

// MARK: - MainSplitViewController

class MainSplitViewController: UISplitViewController {

    // MARK: - Child Controllers

    private let dictionaryListVC = DictionaryListViewController()
    private let wordListVC = WordListViewController()
    private let detailContainer: DetailContainerViewController
    /// Builds the management screens. The factory never memoizes, so each
    /// screen is resolved once into a lazy var below; the secondary-swap
    /// guard in `configureColumns` relies on that identity.
    private let flows: any ReaderFlows

    private lazy var dictInfoVC: any ManagementFlow = flows.resolveFlow(.sourceInfo, presentation: .column)
    private lazy var dictResourceEditorVC: any ManagementFlow = flows.resolveFlow(.attachments, presentation: .column)
    private lazy var groupInfoVC: any ManagementFlow = flows.resolveFlow(.collectionInfo, presentation: .column)
    private lazy var groupDictEditorVC: any ManagementFlow = flows.resolveFlow(.collectionMembers, presentation: .column)
    private lazy var bookmarkListVC = BookmarkListViewController()
    private lazy var lookupHistoryListVC = LookupHistoryListViewController()

    /// The scene's page provider: builds the article a word, bookmark or
    /// history tap opens and answers every page container of the window.
    private let pageProvider: OpenMDictPageProvider

    /// The compact layout's tabs. Both layouts name a tab through it.
    private let tabLayout = ReaderTabLayout.openMDict

    /// Compact layout: UITabBarController shown when the split view collapses.
    private(set) lazy var compactTabBarController = CompactTabBarController(
        flows: flows, pageProvider: pageProvider, tabs: tabLayout)

    // MARK: - State

    private(set) var currentMode: AppMode = .lookup
    private let searchSession = DictionaryService.shared.createSpellingLookupSession()
    private var initialGroupId: String = ""
    private var currentGroup: MDicts?
    private var currentDict: MDict?

    /// Tracks which layout currently owns the articles (single source of truth).
    /// Prevents stale `viewDidAppear` re-triggers from overwriting compact articles
    /// with the regular detailContainer's stale copy.
    private enum ActiveLayout { case regular, compact }
    private var activeLayout: ActiveLayout = .regular

    /// Tracks which search bar should receive keyboard input: the word
    /// list's (`.queryField`) or the detail container's (`.pageSearch`).
    ///
    /// The arguments of its mutating calls are evaluated while it is being
    /// changed. They read the two search views only, never `keyboardFocus`
    /// itself, which would be an overlapping access.
    private var keyboardFocus = KeyboardFocusRouter()

    /// Detail container currently visible to the user.
    /// In compact mode the regular `detailContainer` is off-screen — the visible
    /// instance lives inside `compactTabBarController.lookupDetailContainer`.
    /// Keyboard-shortcut handlers must operate on the visible one, otherwise
    /// they fire on an off-screen VC (logs but no UI response).
    private var activeDetailContainer: DetailContainerViewController {
        isCollapsed ? compactTabBarController.lookupDetailContainer : detailContainer
    }

    /// Word list currently visible to the user (same compact/regular split as
    /// `activeDetailContainer`).
    private var activeWordListVC: WordListViewController {
        isCollapsed ? compactTabBarController.lookupWordListVC : wordListVC
    }

    /// Loading modal for long-running operations
    private weak var loadingVC: LoadingViewController?

    /// Prevents presenting setup multiple times (e.g., on multi-window restore)
    private var hasAttemptedSetup = false

    /// Set by SceneDelegate when the scene was created by a user-initiated action
    /// (open in new window, drag & drop, handoff) rather than cold start / state restoration.
    /// Consumed on first compact entry to keep articles visible instead of popping to root.
    var isUserInitiatedScene = false
    
    // MARK: - Constants
    
    private enum ColumnWidth {
        static let lookupFraction: CGFloat = 0.25
        static let lookupMin: CGFloat = 250
        static let managementFraction: CGFloat = 0.40
        static let managementMin: CGFloat = 400
    }
    
    // MARK: - Initialization
    
    init(
        initialArticles: [ArticleDisplayItem] = [],
        initialGroupId: String = "",
        initialLayoutMode: Int = 0,
        flows: any ReaderFlows = OpenMDictFlows()
    ) {
        self.flows = flows
        let pageProvider = OpenMDictPageProvider()
        self.pageProvider = pageProvider
        detailContainer = DetailContainerViewController(pageProvider: pageProvider)
        super.init(style: .tripleColumn)
        
        self.initialGroupId = initialGroupId
        
        for article in initialArticles {
            detailContainer.preloadPage(article)
        }
        
        if let mode = ArticleLayoutMode(rawValue: initialLayoutMode) {
            detailContainer.setLayoutMode(mode)
        }
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    // MARK: - Lifecycle
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        delegate = self
        
        setupSplitView()
        setupChildControllers()
        setupSidebarCallbacks()
        setupManagementCallbacks()
        setupBookmarkCallbacks()
        setupLookupHistoryCallbacks()
        applyInitialSelection()
    }
    
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)

        // Check for first-install setup (before article restoration)
        presentSetupIfNeeded()

        if isCollapsed {
            // iPhone / compact: articles were preloaded into the regular detailContainer
            // during init(), but compact tab bar is actually displayed.  Transfer once,
            // then mark activeLayout = .compact so subsequent viewDidAppear calls
            // (e.g. after modal dismiss) don't overwrite compact's live articles
            // with the stale detailContainer copy.
            if activeLayout == .regular {
                if !detailContainer.allPages.isEmpty {
                    transferStateToCompact()
                }
                activeLayout = .compact

                // Cold start / state restoration: pop to lookup screen so the user
                // sees the word list, not the previously viewed articles.
                // But for user-initiated scenes (open in new window, drag, handoff),
                // keep the articles visible — that's the whole point of the action.
                if !isUserInitiatedScene {
                    compactTabBarController.lookupNav.popToRootViewController(animated: false)
                }
                isUserInitiatedScene = false  // consumed

                debugLog("📱 viewDidAppear: activeLayout → compact (transferred \(detailContainer.allPages.count) articles)")
            }
        } else if !detailContainer.allPages.isEmpty {
            debugLog("📱 viewDidAppear: showing secondary with \(detailContainer.allPages.count) articles")
            show(.secondary)
        }
    }
    
    override func willTransition(to newCollection: UITraitCollection, with coordinator: UIViewControllerTransitionCoordinator) {
        super.willTransition(to: newCollection, with: coordinator)

        // When a .compact column is registered, UIKit does NOT call
        // splitViewControllerWillCollapse / splitViewControllerDidExpand.
        // Detect the collapse/expand here via horizontal size class change
        // and transfer state between the two DetailContainerVC instances.
        let wasRegular = traitCollection.horizontalSizeClass == .regular
        let willBeCompact = newCollection.horizontalSizeClass == .compact

        if wasRegular && willBeCompact && activeLayout == .regular {
            resetKeyboardStateForLayoutTransition()
            transferStateToCompact()
            activeLayout = .compact
            // Keep articles visible — the user was viewing them in regular mode
            // and the window simply got narrower (rotation, new window opened, etc.).
            debugLog("📱 willTransition: regular → compact, transferred state to compact tab bar")
        }

        let wasCompact = traitCollection.horizontalSizeClass == .compact
        let willBeRegular = newCollection.horizontalSizeClass == .regular

        if wasCompact && willBeRegular && activeLayout == .compact {
            resetKeyboardStateForLayoutTransition()
            transferStateFromCompact()
            activeLayout = .regular
            debugLog("📱 willTransition: compact → regular, transferred state from compact tab bar")
        }
    }

    /// Reset keyboard/responder state on layout transition.
    ///
    /// Without this, a search bar that was active in the outgoing layout leaves
    /// `keyboardFocus` stuck on `.queryField` / `.pageSearch` (the dismiss
    /// callback doesn't always fire when UIKit yanks the view away), and the
    /// stale first responder can also break UIPress dispatch — both of which
    /// kill the pressesBegan auto-focus until the user manually re-focuses
    /// (e.g. Cmd+L).
    private func resetKeyboardStateForLayoutTransition() {
        view.window?.endEditing(true)
        keyboardFocus.reset()
    }
    
    // MARK: - Setup
    
    private func setupSplitView() {
        preferredDisplayMode = .twoDisplaceSecondary
        preferredSplitBehavior = .displace
        primaryBackgroundStyle = .none
        preferredPrimaryColumnWidthFraction = 0.35
        minimumPrimaryColumnWidth = 300
        preferredSupplementaryColumnWidthFraction = ColumnWidth.lookupFraction
        minimumSupplementaryColumnWidth = ColumnWidth.lookupMin
        navigationItem.backButtonDisplayMode = .minimal
        presentsWithGesture = true
        view.backgroundColor = .systemGroupedBackground
    }
    
    private func setupChildControllers() {
        wordListVC.searchSession = searchSession
        setViewController(dictionaryListVC, for: .primary)
        setViewController(wordListVC, for: .supplementary)
        setViewController(detailContainer, for: .secondary)
        setViewController(compactTabBarController, for: .compact)
    }
    
    private func setupSidebarCallbacks() {
        dictionaryListVC.onGroupSelected = { [weak self] group in
            guard let self else { return }
            exitToLookupModeIfNeeded()
            select(group: group)
        }
        
        dictionaryListVC.onDictionarySelected = { [weak self] dict in
            guard let self else { return }
            exitToLookupModeIfNeeded()
            select(dictionary: dict)
        }
        
        dictionaryListVC.onImportDictionarySelected = { [weak self] in
            self?.enterManagementMode(for: .importNew)
        }
        
        dictionaryListVC.onDictionaryInfoSelected = { [weak self] dictId in
            self?.enterManagementMode(for: .editDict(dictId: dictId))
        }
        
        dictionaryListVC.onGroupInfoSelected = { [weak self] groupId in
            let group = DictionaryService.shared.group(id: groupId)
            if group?.isDefault == true {
                self?.enterManagementMode(for: .viewDefaultGroup(groupId: groupId))
            } else {
                self?.enterManagementMode(for: .editGroup(groupId: groupId))
            }
        }
        
        dictionaryListVC.onAddGroupSelected = { [weak self] in
            self?.enterManagementMode(for: .createGroup)
        }

        dictionaryListVC.onBookmarksSelected = { [weak self] in
            self?.showBookmarksList()
        }

        dictionaryListVC.onLookupHistorySelected = { [weak self] in
            self?.showLookupHistoryList()
        }

        dictionaryListVC.onManagePresetsSelected = { [weak self] in
            self?.presentPresetManager()
        }

        dictionaryListVC.onNewUserGuideSelected = { [weak self] in
            self?.showNewUserGuide()
        }

        dictionaryListVC.onChangeAppIconSelected = { [weak self] in
            self?.showAppIconChooser()
        }

        dictionaryListVC.onArticleIndexSelected = { [weak self] in
            self?.showArticleIndexOverview()
        }

        dictionaryListVC.onTroubleshootSelected = { [weak self] in
            self?.showTroubleshootingScreen()
        }

        dictionaryListVC.onAICoachSelected = { [weak self] in
            self?.showAICoachPOC()
        }

        // The article-embedding throughput test. OpenMDictDestination
        // offers its row in DEBUG builds only; in release this handler is
        // never called, but registering it unconditionally avoids
        // #if DEBUG'ing the callback wiring too.
        dictionaryListVC.onArticleEmbedPOCSelected = { [weak self] in
            self?.showArticleEmbedPOC()
        }

        wordListVC.onWordSelected = { [weak self] word in
            self?.select(word: word)
        }

        wordListVC.onViewAllHistory = { [weak self] in
            self?.showLookupHistoryList()
        }
        
        detailContainer.onPagesEmptied = { [weak self] in
            guard let self, isCollapsed else { return }
            show(.supplementary)
        }

        detailContainer.onJumpSearchFallback = { [weak self] word in
            self?.focusSearchAndLookup(word: word)
        }

        // Keyboard target routing callbacks (regular layout's VCs)
        wordListVC.onSearchActivated = { [weak self] in
            self?.wordListSearchDidActivate()
        }
        wordListVC.onSearchDeactivated = { [weak self] in
            self?.wordListSearchDidDeactivate()
        }
        detailContainer.onSearchActivated = { [weak self] in
            self?.detailSearchDidActivate()
        }
        detailContainer.onSearchDeactivated = { [weak self] in
            self?.detailSearchDidDeactivate()
        }
        // Same wiring for compact layout's VCs — without this, compact's
        // search bars never update `keyboardFocus`, leaving auto-focus and
        // dismiss shortcuts stuck on a stale state.
        compactTabBarController.lookupWordListVC.onSearchActivated = { [weak self] in
            self?.wordListSearchDidActivate()
        }
        compactTabBarController.lookupWordListVC.onSearchDeactivated = { [weak self] in
            self?.wordListSearchDidDeactivate()
        }
        compactTabBarController.lookupDetailContainer.onSearchActivated = { [weak self] in
            self?.detailSearchDidActivate()
        }
        compactTabBarController.lookupDetailContainer.onSearchDeactivated = { [weak self] in
            self?.detailSearchDidDeactivate()
        }
    }
    
    private func setupManagementCallbacks() {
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

    // MARK: Dictionary Management Outcomes

    private func handleSourceInfoOutcome(_ outcome: FlowOutcome) {
        switch outcome {
        case .dismissed:
            exitToLookupMode()

        case .showSecondary(let slot):
            guard isCollapsed else { return }
            dictResourceEditorVC.present(slot)
            show(.secondary)

        case .prepareSecondary(let slot):
            // Update third column to show resource editor for pending import
            // This works in both regular (columns visible) and compact (user taps Manage Resources) modes
            dictResourceEditorVC.present(slot)
            debugLog("📄 MDX selected: resource editor ready for \((slot.targetID ?? "").prefix(8))...")

        case .workStarted(let message):
            loadingVC = showLoadingModal(message: message)
            debugLog("📦 Import started: showing loading modal")

        case .workFailed:
            hideLoadingModal(loadingVC)
            loadingVC = nil
            debugLog("❌ Import failed: hiding loading modal")

        case .sourceAdded(let dictId):
            // Hide loading modal first
            hideLoadingModal(loadingVC) { [weak self] in
                guard let self else { return }

                dictionaryListVC.reloadData()

                if isCollapsed {
                    // Compact mode: update state
                    currentMode = .lookup
                    dictionaryListVC.appMode = .lookup
                    dictionaryListVC.setNeedsUpdateAllCells()
                    dictionaryListVC.deselectManagementItems()

                    // Select the new dictionary in sidebar
                    if let dict = DictionaryService.shared.dict(id: dictId) {
                        currentDict = dict
                        currentGroup = nil
                        dictionaryListVC.setActiveDictionary(dict)
                        wordListVC.loadWords(for: dict)
                    }

                    // Navigate back to sidebar, then swap columns back to lookup mode
                    show(.primary)
                    configureColumns(for: .lookup)
                    debugLog("🔍 Import complete (compact): navigated to sidebar")
                } else {
                    // Regular mode: normal flow
                    select(dictionaryId: dictId)
                    debugLog("🔍 Import complete (regular): select new dictionary")
                }
            }
            loadingVC = nil

        case .sourceEdited(let dictId):
            if isCollapsed {
                // Compact mode: update state
                currentMode = .lookup
                dictionaryListVC.appMode = .lookup
                dictionaryListVC.setNeedsUpdateAllCells()
                dictionaryListVC.deselectManagementItems()

                // Select the edited dictionary in sidebar
                if let dict = DictionaryService.shared.dict(id: dictId) {
                    currentDict = dict
                    currentGroup = nil
                    dictionaryListVC.setActiveDictionary(dict)
                    wordListVC.loadWords(for: dict)
                }

                // Navigate back to sidebar, then swap columns back to lookup mode
                show(.primary)
                configureColumns(for: .lookup)
                debugLog("📝 Edit complete (compact): navigated to sidebar")
            } else {
                // Regular mode: exit to lookup and select
                select(dictionaryId: dictId)
                debugLog("📝 Edit complete (regular): selected dictionary")
            }

        case .sourceDeleted:
            dictionaryListVC.reloadData()
            exitToLookupMode()

        default:
            break
        }
    }

    /// The resource editor reports nothing; only a placeholder in its place
    /// reports `.dismissed`.
    private func handleAttachmentsOutcome(_ outcome: FlowOutcome) {
        if case .dismissed = outcome {
            exitToLookupMode()
        }
    }

    // MARK: Group Management Outcomes

    private func handleCollectionInfoOutcome(_ outcome: FlowOutcome) {
        switch outcome {
        case .dismissed:
            dictionaryListVC.reloadData()
            exitToLookupMode()

        case .showSecondary:
            guard isCollapsed else { return }
            // enterManagementMode has already presented the members editor
            // with the slot for the current mode, so this only navigates.
            // Presenting the slot again would replace a creating editor
            // with one managing a group that does not exist yet.
            show(.secondary)

        case .collectionCreated(let groupId):
            dictionaryListVC.reloadData()

            if isCollapsed {
                currentMode = .lookup
                dictionaryListVC.appMode = .lookup
                dictionaryListVC.setNeedsUpdateAllCells()

                // Select the new group
                if let group = DictionaryService.shared.group(id: groupId) {
                    select(group: group)
                }

                show(.primary)
                configureColumns(for: .lookup)
                debugLog("📂 Create group complete (compact)")
            } else {
                // Regular: select the new group
                if let group = DictionaryService.shared.group(id: groupId) {
                    exitToLookupModeIfNeeded()
                    select(group: group)
                }
                debugLog("📂 Create group complete (regular)")
            }

        case .collectionChanged:
            dictionaryListVC.reloadData()
            debugLog("📝 Group changed: sidebar refreshed")

        case .collectionDeleted:
            dictionaryListVC.reloadData()
            exitToLookupMode()

        default:
            break
        }
    }

    /// The group dictionary editor reports nothing; only a placeholder in
    /// its place reports `.dismissed`.
    private func handleCollectionMembersOutcome(_ outcome: FlowOutcome) {
        if case .dismissed = outcome {
            exitToLookupMode()
        }
    }

    private func applyInitialSelection() {
        let group: MDicts?
        if initialGroupId.isEmpty {
            group = DictionaryService.shared.defaultGroup
        } else {
            group = DictionaryService.shared.group(id: initialGroupId)
                ?? DictionaryService.shared.defaultGroup
        }
        
        guard let group else {
            debugLog("⚠️ No default group found")
            return
        }
        
        currentGroup = group
        currentDict = nil
        wordListVC.loadWords(for: group)
        dictionaryListVC.setActiveGroup(group)
    }
    
    // MARK: - Setup Flow

    /// Present the setup/onboarding flow when needed.
    ///
    /// Two modes:
    ///   1. **First install** (`syncMode == .notDecided`):
    ///      Full flow — welcome → sync chooser → picker/cloudProgress.
    ///   2. **Picker only** (`syncMode` already decided, but no dictionaries):
    ///      Sync mode is locked in; just show the preset picker so the user
    ///      can download dictionaries.  Reuses `.management` mode but kept
    ///      non-dismissible (`isModalInPresentation = true`).
    private func presentSetupIfNeeded() {
        guard !hasAttemptedSetup else { return }
        hasAttemptedSetup = true

        let syncMode = SyncModeService.shared.currentMode
        // Not just the metadata table: during a CloudKit mirroring reset it
        // is empty for a while although every dictionary is still on disk.
        let hasDicts = DictionaryService.shared.hasAnyDictionariesForSetup

        let needsSetup = syncMode == .notDecided || !hasDicts

        guard needsSetup else {
            debugLog("📱 Setup not needed: syncMode=\(syncMode.rawValue), hasDicts=true")
            return
        }

        // Sync mode already persisted → only the preset picker is needed.
        let isPickerOnly = syncMode != .notDecided && !hasDicts

        debugLog("📱 Setup needed: syncMode=\(syncMode.rawValue), hasDicts=\(hasDicts), pickerOnly=\(isPickerOnly)")

        let setupVC = SetupViewController(mode: isPickerOnly ? .management : .firstInstall)
        setupVC.isCancellable = false
        // iPad (regular): formSheet card; iPhone (compact): pageSheet for picker-only, fullScreen for first install
        if traitCollection.horizontalSizeClass == .regular {
            setupVC.modalPresentationStyle = .formSheet
            setupVC.preferredContentSize = CGSize(width: 540, height: 620)
        } else {
            setupVC.modalPresentationStyle = isPickerOnly ? .pageSheet : .fullScreen
        }
        // Non-dismissible in both modes — user must pick at least one dictionary.
        setupVC.isModalInPresentation = true

        setupVC.onComplete = { [weak self] in
            guard let self else { return }
            // Reset search context first so the Combine pipeline's
            // removeDuplicates() sees a change when we set the new group
            // (old group and new group share the same id "all").
            searchSession.setContext(.none)
            applyInitialSelection()
            debugLog("📱 Setup complete: dictionaries loaded")
        }

        present(setupVC, animated: true)
    }

    // MARK: - Preset Dictionary Management

    /// Present the preset dictionary management flow as a modal.
    /// Reuses SetupViewController in .management mode (picker → progress).
    private func presentPresetManager() {
        let setupVC = SetupViewController(mode: .management)

        if traitCollection.horizontalSizeClass == .regular {
            setupVC.modalPresentationStyle = .formSheet
            setupVC.preferredContentSize = CGSize(width: 540, height: 620)
        } else {
            setupVC.modalPresentationStyle = .pageSheet
        }

        setupVC.onComplete = { [weak self] in
            guard let self else { return }
            // Refresh sidebar to show newly imported dictionaries
            dictionaryListVC.reloadData()
            // Reload search context so newly imported dicts appear in word list
            searchSession.setContext(.none)
            applyInitialSelection()
            debugLog("📚 Preset management complete: dictionaries refreshed")
        }

        present(setupVC, animated: true)
    }

    // MARK: - New User Guide

    private func showNewUserGuide() {
        let listVC = TutorialFeatureListViewController()
        let nav = UINavigationController(rootViewController: listVC)
        nav.modalPresentationStyle = traitCollection.horizontalSizeClass == .regular
            ? .formSheet : .pageSheet
        present(nav, animated: true)
    }

    // MARK: - App Icon Chooser

    private func showAppIconChooser() {
        let chooserVC = AppIconChooserViewController()
        let nav = UINavigationController(rootViewController: chooserVC)
        nav.modalPresentationStyle = traitCollection.horizontalSizeClass == .regular
            ? .formSheet : .pageSheet
        present(nav, animated: true)
    }

    // MARK: - M15 Article Search Indexing

    private func showArticleIndexOverview() {
        let vc = ArticleIndexOverviewViewController()
        let nav = UINavigationController(rootViewController: vc)
        nav.modalPresentationStyle = traitCollection.horizontalSizeClass == .regular
            ? .formSheet : .pageSheet
        present(nav, animated: true)
    }

    // MARK: - AI Coach POC (M14)

    /// Present the AI Coach flashcard POC.
    ///
    /// Gate is `isVisible` (not `isGenerationReady`): if the row is showing
    /// in the sidebar, tapping it should always open the modal. The POC VC
    /// itself surfaces a friendly "not ready" message via
    /// `AICoach.unavailableDescription` if the on-device model isn't
    /// actually available — that's better UX than silently doing nothing.
    private func showAICoachPOC() {
        guard AICoach.isVisible else { return }
        if #available(iOS 26, *) {
            presentAICoach(from: self)
        }
    }

    // MARK: - M15 Phase 3.0.5 Body-Embed POC

    /// Present the article-embedding throughput POC fullscreen. Wired only
    /// in DEBUG (the sidebar row that triggers this is gated by
    /// `#if DEBUG` in OpenMDictDestination).
    private func showArticleEmbedPOC() {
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

    // MARK: - iCloud Troubleshooting

    private func showTroubleshootingScreen() {
        let troubleshootVC = iCloudTroubleshootingViewController()
        troubleshootVC.onResetComplete = { [weak self] in
            self?.handlePostReset()
        }

        let nav = UINavigationController(rootViewController: troubleshootVC)
        if traitCollection.horizontalSizeClass == .regular {
            nav.modalPresentationStyle = .formSheet
        } else {
            nav.modalPresentationStyle = .pageSheet
        }
        present(nav, animated: true)
    }

    /// After nuclear reset: tear down all extra scenes, replace root with a fresh MainSplitVC.
    private func handlePostReset() {
        guard let windowScene = view.window?.windowScene else { return }

        // Destroy all other scenes (multi-window support)
        for session in UIApplication.shared.openSessions where session.scene !== windowScene {
            UIApplication.shared.requestSceneSessionDestruction(session, options: nil)
        }

        // Replace root view controller to get a clean state
        let freshSplitVC = MainSplitViewController(
            initialArticles: [],
            initialGroupId: "",
            initialLayoutMode: 0
        )
        view.window?.rootViewController = freshSplitVC
    }

    // MARK: - Selection

    func select(group: MDicts) {
        currentGroup = group
        currentDict = nil

        if isCollapsed {
            // Compact mode: route to compact tab bar's lookup tab
            compactTabBarController.currentGroup = group
            compactTabBarController.currentDict = nil
            compactTabBarController.selectReaderTab(.query)
            compactTabBarController.lookupNav.popToRootViewController(animated: false)
            compactTabBarController.lookupWordListVC.loadWords(for: group)
            return
        }

        // Exit bookmarks/history column if needed
        if currentColumnTarget == .bookmarks || currentColumnTarget == .lookupHistory {
            configureColumns(for: .lookup)
        }
        wordListVC.loadWords(for: group)
        dictionaryListVC.setActiveGroup(group)
        show(.supplementary)
    }

    func select(dictionary dict: MDict) {
        currentGroup = nil
        currentDict = dict

        if isCollapsed {
            // Compact mode: route to compact tab bar's lookup tab
            compactTabBarController.currentGroup = nil
            compactTabBarController.currentDict = dict
            compactTabBarController.selectReaderTab(.query)
            compactTabBarController.lookupNav.popToRootViewController(animated: false)
            compactTabBarController.lookupWordListVC.loadWords(for: dict)
            return
        }

        // Exit bookmarks/history column if needed
        if currentColumnTarget == .bookmarks || currentColumnTarget == .lookupHistory {
            configureColumns(for: .lookup)
        }
        wordListVC.loadWords(for: dict)
        dictionaryListVC.setActiveDictionary(dict)
        show(.supplementary)
    }
    
    func select(dictionaryId dictId: String) {
        guard let dict = DictionaryService.shared.dict(id: dictId) else {
            debugLog("⚠️ Dictionary not found: \(dictId), falling back to default group")
            if let defaultGroup = DictionaryService.shared.defaultGroup {
                exitToLookupModeIfNeeded()
                select(group: defaultGroup)
            }
            return
        }
        exitToLookupModeIfNeeded()
        select(dictionary: dict)
    }

    func select(groupId: String) {
        guard let group = DictionaryService.shared.group(id: groupId) else {
            debugLog("⚠️ Group not found: \(groupId), falling back to default group")
            if let defaultGroup = DictionaryService.shared.defaultGroup {
                exitToLookupModeIfNeeded()
                select(group: defaultGroup)
            }
            return
        }
        exitToLookupModeIfNeeded()
        select(group: group)
    }

    /// Focus search bar and type the given word to trigger lookup.
    /// Used by URL Scheme, Siri Suggestions (lookupWord), Share Extension, etc.
    func focusSearchAndLookup(word: String) {
        if isCollapsed {
            // Compact mode: route to compact tab bar's lookup tab
            compactTabBarController.selectReaderTab(.query)
            compactTabBarController.lookupNav.popToRootViewController(animated: false)
            compactTabBarController.lookupWordListVC.focusSearchBar(withInitialText: word)
            return
        }
        exitToLookupModeIfNeeded()
        show(.supplementary)
        wordListVC.focusSearchBar(withInitialText: word)
    }

    /// Open an external .mdx file for import.
    /// Enters management/import mode and pre-fills the selected file.
    func importMDXFile(url: URL) {
        if isCollapsed {
            // Compact mode: switch to Management tab and start import
            compactTabBarController.selectReaderTab(.management)
            compactTabBarController.managementVC.onImportSelected?()
            // DictInfoVC is now on the management nav stack; hand it the file
            DispatchQueue.main.async { [weak self] in
                self?.compactTabBarController.dictInfoVC.handleIncomingFile(url)
            }
            return
        }
        enterManagementMode(for: .importNew)
        dictInfoVC.handleIncomingFile(url)
    }

    func select(word: WordDisplayItem) {
        if isCollapsed {
            // Compact mode: route to compact tab bar's lookup tab
            compactTabBarController.selectReaderTab(.query)
            compactTabBarController.handleWordSelected(word)
            return
        }

        let article = pageProvider.page(
            for: EntryReference(sourceID: word.dictId, key: word.word),
            sourceTitle: word.dictName)

        showArticle(article, animated: true)

        // Record lookup history with current search context
        let (ctxDictId, ctxGroupId): (String?, String?) = switch wordListVC.searchSession?.currentContext {
        case .dictionary(let d): (d.id, nil)
        case .group(let g):      (nil, g.id)
        case .none?, nil:        (nil, "all")   // SearchContext.none or no session
        }
        detailContainer.lookupContext = (dictId: ctxDictId, groupId: ctxGroupId)
        LookupHistoryService.shared.recordLookup(
            word: article.word, dictId: word.dictId,
            lookupContextDictId: ctxDictId, lookupContextGroupId: ctxGroupId
        )
    }

    func showArticle(_ article: ArticleDisplayItem, animated: Bool) {
        if isCollapsed {
            // Compact mode: show article in lookup tab's detail container
            compactTabBarController.selectReaderTab(.query)
            let lookupDetail = compactTabBarController.lookupDetailContainer
            let lookupNav = compactTabBarController.lookupNav
            if lookupDetail.parent == nil || lookupNav.viewControllers.last !== lookupDetail {
                lookupDetail.openPage(article, animated: false)
                lookupNav.pushViewController(lookupDetail, animated: animated)
            } else {
                lookupDetail.openPage(article, animated: animated)
            }
            return
        }
        detailContainer.openPage(article, animated: animated)
        show(.secondary)
    }

    // MARK: - Bookmarks

    private func showBookmarksList() {
        // Exit management mode if needed, but stay in lookup mode
        exitToLookupModeIfNeeded()

        configureColumns(for: .bookmarks)
        bookmarkListVC.reload()
        dictionaryListVC.selectBookmarksItem()
        show(.supplementary)
        debugLog("🔖 Showing bookmarks list")
    }

    private func setupBookmarkCallbacks() {
        bookmarkListVC.onBookmarkSelected = { [weak self] bookmark in
            guard let self else { return }
            guard bookmark.isDictAvailable else { return }  // Dict not on this device
            let article = pageProvider.page(
                for: EntryReference(sourceID: bookmark.dictId, key: bookmark.word),
                sourceTitle: bookmark.dictName)
            showArticle(article, animated: true)

            // Record lookup so count stays accurate
            // (bookmarkListVC auto-reloads via $revision subscription)
            LookupHistoryService.shared.recordLookup(
                word: article.word, dictId: bookmark.dictId,
                lookupContextDictId: nil, lookupContextGroupId: nil
            )
        }
    }

    // MARK: - Lookup History

    private func showLookupHistoryList() {
        // Exit management mode if needed, but stay in lookup mode
        exitToLookupModeIfNeeded()

        configureColumns(for: .lookupHistory)
        lookupHistoryListVC.reload()
        dictionaryListVC.selectLookupHistoryItem()
        show(.supplementary)
        debugLog("🕐 Showing lookup history list")
    }

    private func setupLookupHistoryCallbacks() {
        lookupHistoryListVC.onHistorySelected = { [weak self] historyItem in
            guard let self else { return }
            guard historyItem.isDictAvailable else { return }  // Dict not on this device
            let article = pageProvider.page(
                for: EntryReference(sourceID: historyItem.dictId, key: historyItem.word),
                sourceTitle: historyItem.dictName)
            showArticle(article, animated: true)

            // Record lookup so history stays accurate
            // (lookupHistoryListVC auto-reloads via $revision subscription)
            LookupHistoryService.shared.recordLookup(
                word: article.word, dictId: historyItem.dictId,
                lookupContextDictId: nil, lookupContextGroupId: nil
            )
        }
    }

    // MARK: - Mode Management
    
    private enum ManagementAction {
        case importNew
        case editDict(dictId: String)
        case editGroup(groupId: String)
        case createGroup
        case viewDefaultGroup(groupId: String)
    }
    
    private func enterManagementMode(for action: ManagementAction) {
        if currentMode != .management {
            currentMode = .management
            dictionaryListVC.appMode = .management
            dictionaryListVC.setNeedsUpdateAllCells()
            debugLog("📚 Entered Management mode")
        }
        
        switch action {
        case .importNew:
            configureColumns(for: .managementDict)
            dictInfoVC.present(.addSource())
            dictResourceEditorVC.present(.empty(.attachments))
            dictionaryListVC.selectMgmtImportItem()
        case .editDict(let dictId):
            configureColumns(for: .managementDict)
            dictInfoVC.present(.sourceDetail(dictId))
            dictResourceEditorVC.present(.attachments(dictId))
            // editDict is triggered via info button — no persistent sidebar selection
        case .editGroup(let groupId):
            let session = DictionaryService.shared.groupSession
            session.beginManaging(groupId: groupId)
            configureColumns(for: .managementGroup)
            groupInfoVC.present(.collectionDetail(groupId))
            groupDictEditorVC.present(.collectionMembers(groupId))
            // editGroup is triggered via info button — no persistent sidebar selection
        case .createGroup:
            let session = DictionaryService.shared.groupSession
            session.beginCreate()
            configureColumns(for: .managementGroup)
            groupInfoVC.present(.newCollection(pendingName: session.pendingName ?? L10n.GroupInfo.newGroup))
            groupDictEditorVC.present(.newCollectionMembers)
            dictionaryListVC.selectMgmtAddGroupItem()
        case .viewDefaultGroup(let groupId):
            configureColumns(for: .managementGroup)
            groupInfoVC.present(.defaultCollectionDetail(groupId))
            groupDictEditorVC.present(.collectionMemberOrder(groupId))
            // viewDefaultGroup is triggered via info button — no persistent sidebar selection
        }
        
        show(.supplementary)
    }
    
    private func exitToLookupModeIfNeeded() {
        guard currentMode == .management else { return }
        exitToLookupMode()
    }
    
    private func exitToLookupMode() {
        guard currentMode != .lookup else { return }
        currentMode = .lookup
        
        // Reset any active sessions (discard unpersisted state)
        DictionaryService.shared.importSession.reset()
        DictionaryService.shared.groupSession.reset()
        
        // Reset management VCs to empty state
        groupInfoVC.present(.empty(.collectionInfo))
        groupDictEditorVC.present(.empty(.collectionMembers))
        
        dictionaryListVC.appMode = .lookup
        dictionaryListVC.setNeedsUpdateAllCells()
        
        if isCollapsed {
            // Compact mode: pop to sidebar FIRST, then reconfigure columns.
            // Doing it the other way (configureColumns first) corrupts the internal
            // navigation stack because setViewController(nil) detaches the currently-
            // visible VC without popping it.
            show(.primary)
            configureColumns(for: .lookup)
        } else {
            // Regular mode: reconfigure columns (side-by-side), show word list
            configureColumns(for: .lookup)
            show(.supplementary)
        }
        
        dictionaryListVC.deselectManagementItems()
        
        debugLog("🔍 Exited to Lookup mode")
    }
    
    private enum ColumnTarget {
        case lookup
        case bookmarks
        case lookupHistory
        case managementDict
        case managementGroup
    }
    
    private var currentColumnTarget: ColumnTarget = .lookup
    
    private func configureColumns(for target: ColumnTarget) {
        guard target != currentColumnTarget else { return }

        let previousTarget = currentColumnTarget
        currentColumnTarget = target

        // Determine new VCs
        let newSupplementary: UIViewController
        let newSecondary: UIViewController

        switch target {
        case .lookup:
            preferredSupplementaryColumnWidthFraction = ColumnWidth.lookupFraction
            minimumSupplementaryColumnWidth = ColumnWidth.lookupMin
            newSupplementary = wordListVC
            newSecondary = detailContainer
        case .bookmarks:
            preferredSupplementaryColumnWidthFraction = ColumnWidth.lookupFraction
            minimumSupplementaryColumnWidth = ColumnWidth.lookupMin
            newSupplementary = bookmarkListVC
            newSecondary = detailContainer
        case .lookupHistory:
            preferredSupplementaryColumnWidthFraction = ColumnWidth.lookupFraction
            minimumSupplementaryColumnWidth = ColumnWidth.lookupMin
            newSupplementary = lookupHistoryListVC
            newSecondary = detailContainer
        case .managementDict:
            preferredSupplementaryColumnWidthFraction = ColumnWidth.managementFraction
            minimumSupplementaryColumnWidth = ColumnWidth.managementMin
            newSupplementary = dictInfoVC
            newSecondary = dictResourceEditorVC
        case .managementGroup:
            preferredSupplementaryColumnWidthFraction = ColumnWidth.managementFraction
            minimumSupplementaryColumnWidth = ColumnWidth.managementMin
            newSupplementary = groupInfoVC
            newSecondary = groupDictEditorVC
        }

        // Swap supplementary — always changes between column targets.
        setViewController(nil, for: .supplementary)
        setViewController(newSupplementary, for: .supplementary)

        // Swap secondary — only if the VC actually changes.
        // On iPadOS 18, nil-then-re-set of a VC whose navigationItem has a
        // searchController (detailContainer on iOS 16+) crashes: the auto-
        // wrapped UINavigationController is destroyed and recreated, but the
        // searchController still references the old nav bar, triggering
        // "top item belongs to a different navigation bar" in layoutSubviews.
        // Skipping the redundant swap keeps the wrapper nav controller alive.
        let previousSecondary: UIViewController? = {
            switch previousTarget {
            case .lookup, .bookmarks, .lookupHistory: return detailContainer
            case .managementDict: return dictResourceEditorVC
            case .managementGroup: return groupDictEditorVC
            }
        }()

        if newSecondary !== previousSecondary {
            setViewController(nil, for: .secondary)
            setViewController(newSecondary, for: .secondary)
        }
    }
    
    // MARK: - Keyboard Shortcut Handlers (registered via AppDelegate.buildMenu)

    // MARK: Query Category

    @objc func focusLookupShortcut() {
        exitToLookupModeIfNeeded()
        if isCollapsed {
            // Compact mode: switch to Lookup tab and pop to word list.
            compactTabBarController.selectReaderTab(.query)
            compactTabBarController.lookupNav.popToRootViewController(animated: false)
            compactTabBarController.lookupWordListVC.focusSearchBar()
            return
        }
        if currentColumnTarget != .lookup {
            configureColumns(for: .lookup)
        }
        show(.supplementary)
        wordListVC.focusSearchBar()
    }

    @objc func selectAllDictionaries() { selectNthGroup(0) }
    @objc func selectGroup1() { selectNthGroup(1) }
    @objc func selectGroup2() { selectNthGroup(2) }
    @objc func selectGroup3() { selectNthGroup(3) }
    @objc func selectGroup4() { selectNthGroup(4) }
    @objc func selectGroup5() { selectNthGroup(5) }
    @objc func selectGroup6() { selectNthGroup(6) }
    @objc func selectGroup7() { selectNthGroup(7) }
    @objc func selectGroup8() { selectNthGroup(8) }
    @objc func selectGroup9() { selectNthGroup(9) }

    private func selectNthGroup(_ index: Int) {
        let groups = DictionaryService.shared.groups
        guard index < groups.count else { return }
        exitToLookupModeIfNeeded()
        select(group: groups[index])
    }

    @objc func selectDictionary1() { selectNthDictionaryInDefaultGroup(0) }
    @objc func selectDictionary2() { selectNthDictionaryInDefaultGroup(1) }
    @objc func selectDictionary3() { selectNthDictionaryInDefaultGroup(2) }
    @objc func selectDictionary4() { selectNthDictionaryInDefaultGroup(3) }
    @objc func selectDictionary5() { selectNthDictionaryInDefaultGroup(4) }
    @objc func selectDictionary6() { selectNthDictionaryInDefaultGroup(5) }
    @objc func selectDictionary7() { selectNthDictionaryInDefaultGroup(6) }
    @objc func selectDictionary8() { selectNthDictionaryInDefaultGroup(7) }
    @objc func selectDictionary9() { selectNthDictionaryInDefaultGroup(8) }

    private func selectNthDictionaryInDefaultGroup(_ index: Int) {
        guard let defaultGroup = DictionaryService.shared.defaultGroup,
              index < defaultGroup.items.count else { return }
        exitToLookupModeIfNeeded()
        select(dictionary: defaultGroup.items[index])
    }

    // MARK: View Category

    // Layout switching (Columns/Grid/List) only applies in regular mode — compact
    // always shows a single-article pager.  canPerformAction disables these in
    // compact, but guard the handlers too in case they're invoked directly.
    @objc func switchToColumnsLayout() {
        guard !isCollapsed else { return }
        detailContainer.switchLayout(to: .columns)
    }
    @objc func switchToGridLayout() {
        guard !isCollapsed else { return }
        detailContainer.switchLayout(to: .grid)
    }
    @objc func switchToListLayout() {
        guard !isCollapsed else { return }
        detailContainer.switchLayout(to: .list)
    }

    @objc func zoomInShortcut() { activeDetailContainer.zoomIn() }
    @objc func zoomOutShortcut() { activeDetailContainer.zoomOut() }
    @objc func actualSizeShortcut() { activeDetailContainer.resetZoom() }

    @objc func toggleAppearanceShortcut() { activeDetailContainer.toggleAppearance() }

    // MARK: Bookmarks & History Category

    @objc func showBookmarksShortcut() {
        if isCollapsed {
            compactTabBarController.selectReaderTab(.savedEntries)
            compactTabBarController.bookmarkListVC.reload()
        } else {
            showBookmarksList()
        }
    }

    @objc func showHistoryShortcut() {
        if isCollapsed {
            compactTabBarController.selectReaderTab(.history)
            compactTabBarController.historyListVC.reload()
        } else {
            showLookupHistoryList()
        }
    }

    // MARK: Window Category

    @objc func closeArticleShortcut() {
        let articles = activeDetailContainer.allPages
        guard !articles.isEmpty else {
            // No articles — in multi-window scenario, close the window
            if UIApplication.shared.openSessions.count > 1,
               let session = view.window?.windowScene?.session {
                UIApplication.shared.requestSceneSessionDestruction(
                    session, options: nil, errorHandler: nil
                )
            }
            return
        }
        activeDetailContainer.closePage(articles[0])  // Close most recent (index 0)
    }

    @objc func newWindowShortcut() {
        UIApplication.shared.requestSceneSessionActivation(
            nil, userActivity: nil, options: nil, errorHandler: nil
        )
    }

    @objc func dismissShortcut() {
        // Dismiss whichever search bar is the current keyboard target
        let effects = keyboardFocus.dismissEffects()
        guard effects.isEmpty else {
            perform(effects)
            return
        }
        // Fallback: dismiss modal if present
        if let presented = presentedViewController {
            presented.dismiss(animated: true)
            return
        }
    }

    // MARK: Context Cycling (⌥⌘[/])

    @objc func previousContextShortcut() { cycleContext(.previous) }
    @objc func nextContextShortcut() { cycleContext(.next) }

    private func cycleContext(_ direction: ScopeCycle.Direction) {
        exitToLookupModeIfNeeded()
        let groups = DictionaryService.shared.groups
        // Group mode wins over dictionary mode when both are set.
        let scope: LookupScope? = currentGroup.map { .collection($0.id) } ?? currentDict.map { .source($0.id) }
        let step = ScopeCycle.step(
            from: scope,
            direction,
            in: groups.map { SourceCollection(id: $0.id, name: $0.name, isDefault: $0.isDefault, sourceIDs: $0.items.map(\.id)) }
        )
        switch step.kind {
        case .stay:
            // No groups at all
            break
        case .collection:
            // Group mode: cycle within the groups array
            select(group: groups[step.collectionIndex])
        case .source:
            // Dictionary mode: cycle within the containing group's dictionary list
            select(dictionary: groups[step.collectionIndex].items[step.sourceIndex])
        case .fallback:
            // No context, or one the groups no longer have — select default group
            if let dg = DictionaryService.shared.defaultGroup { select(group: dg) }
        }
    }

    // MARK: Utilities Category

    @objc func openSettingsShortcut() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }

    @objc func importPresetsShortcut() {
        presentPresetManager()
    }

    // MARK: canPerformAction

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        // The rule suppresses all of our shortcuts while a modal owns the
        // screen (AI coach, settings sheet, etc.) so background actions don't
        // fire and steal focus from the modal's text input. It answers for the
        // commands `shortcutCommand(for:)` names and leaves the rest to UIKit.
        ShortcutAvailability.isEnabled(
            shortcutCommand(for: action),
            isModalShown: presentedViewController != nil,
            isCompact: isCollapsed,
            collectionCount: DictionaryService.shared.groups.count,
            sourceCount: DictionaryService.shared.defaultGroup?.items.count ?? 0
        ) ?? super.canPerformAction(action, withSender: sender)
    }

    /// The shortcut whose availability depends on the layout or on the
    /// library, if `action` is one.
    private func shortcutCommand(for action: Selector) -> ShortcutAvailability.Command? {
        // Layout switching only applies in regular mode — compact uses a pager.
        let layoutSelectors: [Selector] = [
            #selector(switchToColumnsLayout),
            #selector(switchToGridLayout),
            #selector(switchToListLayout),
        ]
        if layoutSelectors.contains(action) {
            return .setPageLayout
        }

        // ⌥⌘`: Select "All Dictionaries" — always available
        if action == #selector(selectAllDictionaries) {
            return .selectFirstCollection
        }

        // ⌥⌘1~9: User group selection — index 1…9 (groups[1]…groups[9])
        let groupSelectors: [Selector] = [
            #selector(selectGroup1), #selector(selectGroup2), #selector(selectGroup3),
            #selector(selectGroup4), #selector(selectGroup5), #selector(selectGroup6),
            #selector(selectGroup7), #selector(selectGroup8), #selector(selectGroup9),
        ]
        if let idx = groupSelectors.firstIndex(of: action) {
            return .selectCollection(at: idx + 1)
        }

        // ⌃⌥⌘N: Dictionary selection — only enable if dict exists at that index in default group
        let dictSelectors: [Selector] = [
            #selector(selectDictionary1), #selector(selectDictionary2), #selector(selectDictionary3),
            #selector(selectDictionary4), #selector(selectDictionary5), #selector(selectDictionary6),
            #selector(selectDictionary7), #selector(selectDictionary8), #selector(selectDictionary9),
        ]
        if let idx = dictSelectors.firstIndex(of: action) {
            return .selectSource(at: idx)
        }

        return nil
    }

    // MARK: - Keyboard Target Routing

    /// WordListVC search bar gained focus (tap / Cmd+L / pressesBegan auto-focus).
    /// Rule 2.1: lookup > find-in-page — always dismiss Detail search.
    func wordListSearchDidActivate() {
        perform(keyboardFocus.queryFieldDidActivate(
            pageSearchIsActive: activeDetailContainer.isSearchActive))
    }

    /// DetailContainerVC search bar gained focus (Cmd+F / tap).
    /// Rule 2.2: if WordList search is active but empty, dismiss it;
    /// if it has text, keep it (user may return to modify query).
    func detailSearchDidActivate() {
        perform(keyboardFocus.pageSearchDidActivate(
            queryFieldIsActive: activeWordListVC.isSearchBarActive,
            queryFieldHasText: activeWordListVC.hasSearchText))
    }

    /// WordList search bar dismissed.
    ///
    /// Intent-driven: we know it's wordList that just deactivated, so we don't
    /// have to poll `UISearchController.isActive` (which flips asynchronously
    /// and can't be trusted from this callback).  Only act if wordList was the
    /// current target; otherwise the dismiss was a cascade triggered by detail
    /// activating and the user is now intent on detail — don't disturb it.
    func wordListSearchDidDeactivate() {
        // If wordList WAS the target, the user dismissed it (Esc / Cancel
        // button / tap outside): fall back to detail if it's active,
        // otherwise to neither field.
        keyboardFocus.queryFieldDidDeactivate(
            pageSearchIsActive: activeDetailContainer.isSearchActive)
    }

    /// Detail search bar dismissed.
    ///
    /// Two paths land here:
    /// 1. **Cascade dismiss** triggered by `wordListSearchDidActivate` (user
    ///    just pressed Cmd+L while detail was active).  The focus is
    ///    already `.queryField`.  We must NOT change it — but the wordList
    ///    search bar may not yet be first responder (becomeFirstResponder in
    ///    `focusSearchBar` can no-op during in-flight present-modal), so
    ///    schedule a refocus once the dismiss/present settle.
    /// 2. **User dismiss** of detail (Esc / Cancel button).  The focus
    ///    is still `.pageSearch`.  Recompute.
    ///
    /// Either way a refocus is scheduled when wordList has the focus
    /// afterwards, so subsequent letters land in its search bar instead of
    /// bubbling to pressesBegan auto-focus (which would reset the text each
    /// time).
    func detailSearchDidDeactivate() {
        perform(keyboardFocus.pageSearchDidDeactivate(
            queryFieldIsActive: activeWordListVC.isSearchBarActive))
    }

    /// Carries out what the keyboard focus rules ask for, in order.
    private func perform(_ effects: [KeyboardFocusRouter.Effect]) {
        for effect in effects {
            switch effect {
            case .dismissPageSearch:
                activeDetailContainer.dismissSearch()
            case .dismissQueryField:
                activeWordListVC.dismissSearchBar()
            case .scheduleQueryRefocus:
                scheduleWordListRefocusIfNeeded()
            }
        }
    }

    /// Defer the focus check by a runloop tick so it runs after the in-flight
    /// UISearchController present-modal animation has settled.  Calling
    /// `becomeFirstResponder` synchronously during the animation can race with
    /// UIKit's presentation pipeline and trigger "tried to present a view
    /// controller that is already being presented" on iPadOS 17.
    private func scheduleWordListRefocusIfNeeded() {
        DispatchQueue.main.async { [weak self] in
            guard let self,
                  self.keyboardFocus.wantsQueryRefocus(
                      queryFieldIsActive: self.activeWordListVC.isSearchBarActive,
                      queryFieldHasKeyboard: self.activeWordListVC.isSearchBarFirstResponder) else { return }
            self.activeWordListVC.refocusSearchBar()
        }
    }

    // MARK: Auto-focus Search on Typing

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        // The gate suppresses auto-focus while a modal owns the screen —
        // otherwise a letter typed into the AI coach (or any presented sheet)
        // gets stolen by the background word list search bar. It only lets
        // through letter keys without command/control/option modifiers, in
        // lookup mode, while no search bar is the keyboard target.
        let forbidden: UIKeyModifierFlags = [.command, .control, .alternate]
        let key = presses.first?.key
        guard let text = TypeToSearchGate.initialText(
            isModalShown: presentedViewController != nil,
            isBrowsing: currentMode == .lookup,
            focus: keyboardFocus.focus,
            characters: key?.charactersIgnoringModifiers,
            hasCommandModifier: key.map { !$0.modifierFlags.intersection(forbidden).isEmpty } ?? false,
            queryListIsFrontmost: isWordListFrontmost
        ) else {
            super.pressesBegan(presses, with: event)
            return
        }
        // Focus search bar and forward the first typed character
        if isCollapsed {
            compactTabBarController.lookupWordListVC.focusSearchBar(withInitialText: text)
        } else {
            exitToLookupModeIfNeeded()
            if currentColumnTarget != .lookup {
                configureColumns(for: .lookup)
            }
            show(.supplementary)
            wordListVC.focusSearchBar(withInitialText: text)
        }
    }

    /// Context guard for auto-focus — different in compact vs regular layout.
    private var isWordListFrontmost: Bool {
        if isCollapsed {
            // Compact: only intercept when Lookup tab is selected AND word list
            // is the top VC on its nav stack.  Otherwise letters could land while
            // the user is on Bookmarks/History/Management or inside an article.
            return compactTabBarController.selectedReaderTab == .query
                && compactTabBarController.lookupNav.topViewController === compactTabBarController.lookupWordListVC
        }
        return currentColumnTarget == .lookup
    }

    // MARK: - State Restoration

    func currentStateActivity() -> NSUserActivity? {
        // When collapsed, read articles from the compact tab bar's detail container
        let articles: [ArticleDisplayItem]
        let groupId: String

        if isCollapsed {
            let state = compactTabBarController.transferStateOut()
            articles = state.articles
            groupId = state.group?.id ?? ""
        } else {
            articles = detailContainer.allPages
            groupId = currentGroup?.id ?? ""
        }

        let layoutMode = detailContainer.currentLayoutMode.rawValue

        return ArticleDisplayItem.sceneStateActivity(
            articles: articles,
            groupId: groupId,
            layoutMode: layoutMode
        )
    }
}

// MARK: - UISplitViewControllerDelegate

extension MainSplitViewController: UISplitViewControllerDelegate {

    // When a .compact column is registered, UIKit does NOT call willCollapse/
    // willExpand (nor topColumnForCollapsingToProposedTopColumn).
    // Primary transfer path is willTransition(to:with:) above.

    // NOTE: When a .compact column is registered, UIKit does NOT call these
    // delegate methods.  The primary transfer path is willTransition(to:with:).
    // These are kept as fallbacks with activeLayout guards to prevent double-transfer.

    func splitViewControllerWillCollapse(_ svc: UISplitViewController) {
        guard activeLayout == .regular else { return }
        transferStateToCompact()
        activeLayout = .compact
        debugLog("📱 splitViewControllerWillCollapse: transferred state to compact tab bar")
    }

    func splitViewControllerDidExpand(_ svc: UISplitViewController) {
        guard activeLayout == .compact else { return }
        transferStateFromCompact()
        activeLayout = .regular
        debugLog("📱 splitViewControllerDidExpand: transferred state from compact tab bar")
    }
}

// MARK: - Compact State Transfer

extension MainSplitViewController {

    /// The compact tab that shows what the columns show now.
    private var tabForCurrentColumns: ReaderTab {
        switch currentColumnTarget {
        case .lookup:                        return .query
        case .bookmarks:                     return .savedEntries
        case .lookupHistory:                 return .history
        case .managementDict, .managementGroup: return .management
        }
    }

    /// Push current regular-mode state into the compact tab bar controller.
    /// The compact side's articles are fully overwritten (even with an empty array),
    /// so stale data from a previous collapse is always replaced.
    private func transferStateToCompact() {
        compactTabBarController.transferStateIn(
            group: currentGroup,
            dict: currentDict,
            searchSession: searchSession,
            articles: detailContainer.allPages,
            currentArticleIndex: detailContainer.currentPageIndex,
            tab: tabForCurrentColumns
        )
        detailContainer.stopWatchingSources()
    }

    /// Read state from the compact tab bar controller and apply to regular-mode VCs.
    /// The regular side's articles are fully overwritten by the compact side's current state.
    private func transferStateFromCompact() {
        let state = compactTabBarController.transferStateOut()

        // Restore group / dictionary selection
        if let group = state.group {
            currentGroup = group
            currentDict = nil
            wordListVC.loadWords(for: group)
            dictionaryListVC.setActiveGroup(group)
        } else if let dict = state.dict {
            currentGroup = nil
            currentDict = dict
            wordListVC.loadWords(for: dict)
            dictionaryListVC.setActiveDictionary(dict)
        }

        // Reset search bar to idle — transferring mid-search state across
        // UISearchControllers is unreliable, so we simply clear on transition.
        wordListVC.resetSearchState()

        // ALWAYS overwrite — ensures stale articles from a previous expand
        // are replaced, even when the compact side sends an empty array.
        detailContainer.restorePages(state.articles, currentIndex: state.currentArticleIndex)

        // Restore column target based on selected tab
        switch ReaderTabLayout.expandTarget(
            from: tabLayout.tab(at: state.selectedTab), columnsAreManaging: currentMode == .management) {
        case .savedEntries:
            if currentColumnTarget != .bookmarks {
                configureColumns(for: .bookmarks)
                bookmarkListVC.reload()
                dictionaryListVC.selectBookmarksItem()
            }
        case .history:
            if currentColumnTarget != .lookupHistory {
                configureColumns(for: .lookupHistory)
                lookupHistoryListVC.reload()
                dictionaryListVC.selectLookupHistoryItem()
            }
        case .management:
            // The management tab over columns that are managing: they stay.
            break
        case .query:
            // The lookup tab, and the management tab over columns that are
            // not managing.
            if currentColumnTarget != .lookup {
                configureColumns(for: .lookup)
            }
        }
        compactTabBarController.lookupDetailContainer.stopWatchingSources()
    }
}

// MARK: - Multi-Window Support

extension MainSplitViewController {
}
