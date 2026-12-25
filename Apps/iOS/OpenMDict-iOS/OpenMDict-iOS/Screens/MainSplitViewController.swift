//
//  MainSplitViewController.swift
//  OpenMDict-iOS
//
//  The root of a window: PadReaderUI's split shell over OpenMDict's
//  dictionaries, with the app's setup flow, its other modal screens, and
//  the actions of the menu bar that AppDelegate builds.
//

import UIKit
import OpenMDictKit
import PadReaderCore
import PadReaderUI

final class MainSplitViewController: ReaderSplitViewController {

    private let library: OpenMDictShellDomain

    /// The compact layout, shown while the split view is collapsed.
    var compactTabBarController: CompactTabBarController? {
        compactLayout as? CompactTabBarController
    }

    // MARK: - Initialization

    init(
        initialArticles: [ArticleDisplayItem] = [],
        initialGroupId: String = "",
        initialLayoutMode: Int = 0,
        flows: any ReaderFlows = OpenMDictFlows()
    ) {
        library = OpenMDictShellDomain(flows: flows)
        super.init(domain: library, restoring: SceneState(
            pages: initialArticles, collectionID: initialGroupId, layoutMode: initialLayoutMode))
        #if VERBOSE_LOGGING
        log = { message, file, line in debugLog(message, file: file, line: line) }
        #endif
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Destinations

    /// Bookmarks, history and the two forms are the shell's own.
    override func openDestination(_ destination: SidebarDestination) {
        switch OpenMDictDestination(rawValue: destination.id) {
        case .aiCoach: showAICoachPOC()
        case .managePresets: presentPresetManager()
        case .newUserGuide: showNewUserGuide()
        case .iCloudTroubleshoot: showTroubleshootingScreen()
        case .changeAppIcon: showAppIconChooser()
        case .articleIndex: showArticleIndexOverview()
        // Offered in DEBUG builds only.
        case .articleEmbedPOC: showArticleEmbedPOC()
        case .settings: openSettingsShortcut()
        case .bookmarks, .lookupHistory, .addGroup, .importDictionary, nil: break
        }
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
    override func offerSetup() {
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
            library.searchSession.setContext(.none)
            searchInInitialScope()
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
            sidebar.reloadData()
            // Reload search context so newly imported dicts appear in word list
            library.searchSession.setContext(.none)
            searchInInitialScope()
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
        // After nuclear reset: tear down all extra scenes, replace root with a fresh MainSplitVC.
        troubleshootVC.onResetComplete = { [weak self] in
            SceneDelegate.installFreshRoot(in: self?.view.window)
        }

        let nav = UINavigationController(rootViewController: troubleshootVC)
        if traitCollection.horizontalSizeClass == .regular {
            nav.modalPresentationStyle = .formSheet
        } else {
            nav.modalPresentationStyle = .pageSheet
        }
        present(nav, animated: true)
    }

    // MARK: - Opening from the Scene

    func select(dictionaryId dictId: String) {
        search(in: .source(dictId))
    }

    func select(groupId: String) {
        search(in: .collection(groupId))
    }

    /// Focus search bar and type the given word to trigger lookup.
    /// Used by URL Scheme, Siri Suggestions (lookupWord), Share Extension, etc.
    func focusSearchAndLookup(word: String) {
        search(for: word)
    }

    /// Open an external .mdx file for import.
    func importMDXFile(url: URL) {
        openIncomingFile(url)
    }

    func showArticle(_ article: ArticleDisplayItem, animated: Bool) {
        showPage(article, animated: animated)
    }

    // MARK: - Keyboard Shortcut Handlers (registered via AppDelegate.buildMenu)

    // MARK: Query Category

    @objc func focusLookupShortcut() { focusQueryField() }

    @objc func selectAllDictionaries() { searchInCollection(at: 0) }
    @objc func selectGroup1() { searchInCollection(at: 1) }
    @objc func selectGroup2() { searchInCollection(at: 2) }
    @objc func selectGroup3() { searchInCollection(at: 3) }
    @objc func selectGroup4() { searchInCollection(at: 4) }
    @objc func selectGroup5() { searchInCollection(at: 5) }
    @objc func selectGroup6() { searchInCollection(at: 6) }
    @objc func selectGroup7() { searchInCollection(at: 7) }
    @objc func selectGroup8() { searchInCollection(at: 8) }
    @objc func selectGroup9() { searchInCollection(at: 9) }

    @objc func selectDictionary1() { searchInSource(at: 0) }
    @objc func selectDictionary2() { searchInSource(at: 1) }
    @objc func selectDictionary3() { searchInSource(at: 2) }
    @objc func selectDictionary4() { searchInSource(at: 3) }
    @objc func selectDictionary5() { searchInSource(at: 4) }
    @objc func selectDictionary6() { searchInSource(at: 5) }
    @objc func selectDictionary7() { searchInSource(at: 6) }
    @objc func selectDictionary8() { searchInSource(at: 7) }
    @objc func selectDictionary9() { searchInSource(at: 8) }

    // MARK: View Category

    @objc func switchToColumnsLayout() { setPageLayout(.columns) }
    @objc func switchToGridLayout() { setPageLayout(.grid) }
    @objc func switchToListLayout() { setPageLayout(.list) }

    @objc func zoomInShortcut() { zoomIn() }
    @objc func zoomOutShortcut() { zoomOut() }
    @objc func actualSizeShortcut() { resetZoom() }

    @objc func toggleAppearanceShortcut() { toggleAppearance() }

    // MARK: Bookmarks & History Category

    @objc func showBookmarksShortcut() { showSavedEntries() }
    @objc func showHistoryShortcut() { showHistory() }

    // MARK: Window Category

    /// Closes the most recent article. Without articles it closes the
    /// window, unless it is the only one.
    @objc func closeArticleShortcut() {
        guard !closeFrontPage() else { return }
        if UIApplication.shared.openSessions.count > 1,
           let session = view.window?.windowScene?.session {
            UIApplication.shared.requestSceneSessionDestruction(
                session, options: nil, errorHandler: nil
            )
        }
    }

    @objc func newWindowShortcut() {
        UIApplication.shared.requestSceneSessionActivation(
            nil, userActivity: nil, options: nil, errorHandler: nil
        )
    }

    @objc func dismissShortcut() { dismissSearchOrModal() }

    // MARK: Context Cycling (⌥⌘[/])

    @objc func previousContextShortcut() { searchInNeighbour(.previous) }
    @objc func nextContextShortcut() { searchInNeighbour(.next) }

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

    /// The shell answers for the shortcuts `shortcutCommand(for:)` names,
    /// and for every action while a modal owns the screen (AI coach, setup,
    /// etc.), so that background actions don't steal focus from the modal's
    /// text input. The rest is UIKit's.
    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        isEnabled(shortcutCommand(for: action)) ?? super.canPerformAction(action, withSender: sender)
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

    // MARK: - State Restoration

    func currentStateActivity() -> NSUserActivity? {
        let state = sceneState
        return ArticleDisplayItem.sceneStateActivity(
            articles: state.pages,
            groupId: state.collectionID,
            layoutMode: state.layoutMode
        )
    }
}
