//
//  MainSplitViewController.swift
//  OpenMDict-iOS
//
//  The root of a window: PadReaderUI's split shell over OpenMDict's
//  dictionaries, with the app's setup flow, its other modal screens, and
//  the app's own commands in the menu bar.
//

import UIKit
import OpenMDictKit
import PadReaderCore
import PadReaderUI

final class MainSplitViewController: ReaderSplitViewController {

    private let library: OpenMDictShellDomain

    /// Runs once after the view has appeared for the first time.
    /// Set by SceneDelegate for work that needs to know whether the layout is
    /// compact or regular, which is not settled while the scene connects.
    var onFirstAppearance: (() -> Void)?

    // MARK: - Initialization

    init(restoring state: SceneState) {
        library = OpenMDictShellDomain(flows: OpenMDictFlows())
        super.init(domain: library, restoring: state)
        #if VERBOSE_LOGGING
        log = { message, file, line in debugLog(message, file: file, line: line) }
        #endif
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Lifecycle

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)

        if let work = onFirstAppearance {
            onFirstAppearance = nil
            DispatchQueue.main.async { work() }
        }
    }

    // MARK: - Destinations

    /// Bookmarks, history and the two forms are the shell's own. `stack` is
    /// the Management tab's when the row was tapped in the compact layout.
    override func openDestination(_ destination: SidebarDestination, pushingOn stack: UINavigationController?) {
        switch OpenMDictDestination(rawValue: destination.id) {
        case .aiCoach: showAICoachPOC()
        case .managePresets: presentPresetManager(reloadsWhenDone: stack == nil)
        case .newUserGuide: showNewUserGuide(on: stack)
        case .iCloudTroubleshoot: showTroubleshootingScreen(for: stack?.tabBarController ?? self)
        case .changeAppIcon: presentSheet(AppIconChooserViewController())
        case .articleIndex: presentSheet(ArticleIndexOverviewViewController())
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
    ///
    /// - Parameter reloadsWhenDone: Whether the columns show the result.
    ///   The compact layout goes on with what it searches.
    private func presentPresetManager(reloadsWhenDone: Bool) {
        let setupVC = SetupViewController(mode: .management)

        if traitCollection.horizontalSizeClass == .regular {
            setupVC.modalPresentationStyle = .formSheet
            setupVC.preferredContentSize = CGSize(width: 540, height: 620)
        } else {
            setupVC.modalPresentationStyle = .pageSheet
        }

        setupVC.onComplete = { [weak self] in
            guard let self, reloadsWhenDone else { return }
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

    /// Pushed on `stack` in the compact layout, a sheet over the columns.
    private func showNewUserGuide(on stack: UINavigationController?) {
        let listVC = TutorialFeatureListViewController()
        if let stack {
            stack.pushViewController(listVC, animated: true)
        } else {
            presentSheet(listVC)
        }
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

    /// - Parameter layout: The layout that asked. The reset starts over in
    ///   its window, and in none once the window shows the other layout.
    private func showTroubleshootingScreen(for layout: UIViewController) {
        let troubleshootVC = iCloudTroubleshootingViewController()
        // After nuclear reset: tear down all extra scenes, replace root with a fresh MainSplitVC.
        troubleshootVC.onResetComplete = { [weak layout] in
            SceneDelegate.installFreshRoot(in: layout?.view.window)
        }

        presentSheet(troubleshootVC)
    }

    // MARK: - Sheets

    /// Presents `root` in a navigation controller, as a card in a wide
    /// window and as a sheet in a narrow one.
    private func presentSheet(_ root: UIViewController) {
        let nav = UINavigationController(rootViewController: root)
        nav.modalPresentationStyle = traitCollection.horizontalSizeClass == .regular
            ? .formSheet : .pageSheet
        present(nav, animated: true)
    }

    // MARK: - Menu Commands (offered by OpenMDictMenu)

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

    @objc func openSettingsShortcut() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }

    @objc func importPresetsShortcut() {
        presentPresetManager(reloadsWhenDone: true)
    }
}
