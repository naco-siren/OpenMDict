//
//  AppDelegate.swift
//  OpenMDict-iOS
//

import UIKit
import PadReaderUI
import OpenMDictKit   // re-exports OpenMDict.SidecarWriteMode for the bootstrap call

@main
class AppDelegate: UIResponder, UIApplicationDelegate {

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        // Register Settings.bundle defaults for standard (Settings.app reads/writes here)
        // and shared (Extension reads/writes here) suites.
        let defaults: [String: Any] = [
            "appearanceMode": 1,    // .system
            "searchResultVolume": 2, // .normal (Default)
            "articlesCapacity": 1,  // .standard (Default)
            "searchAutoFocus": true,
            "dictionaryLoadOrder": 1,  // .auto (tiered lexicographic)
            "showLookupCount": true,
            "showEnhanceDarkMode": true,
            "rememberZoomLevel": true,
            // (AI Coach has no Settings.bundle toggle anymore — it's gated
            // purely on iOS 26+ and triaged in-app. No default to register.)
        ]
        UserDefaults.standard.register(defaults: defaults)
        UserDefaults.shared.register(defaults: defaults)

        // Bridge Settings.bundle values from standard to shared (Action Extension reads shared).
        UserDefaults.shared.articlesCapacity = UserDefaults.standard.articlesCapacity
        UserDefaults.shared.showLookupCount = UserDefaults.standard.showLookupCount
        UserDefaults.shared.showEnhanceDarkMode = UserDefaults.standard.showEnhanceDarkMode
        UserDefaults.shared.rememberZoomLevel = UserDefaults.standard.rememberZoomLevel

        // Merge appearance mode between standard (Settings.bundle) and shared (Extension).
        // Both may have changed while the app was killed:
        //   - Extension writes to shared with a timestamp via setAppearanceModeStamped()
        //   - Settings.app writes to standard without any timestamp
        //   - Main app dual-writes both and stamps shared
        //
        // On launch, compare shared's timestamp against the last time main app synced.
        // If shared is newer → Extension wrote after our last sync → shared wins.
        // Otherwise → standard wins (Settings.app change or no change).
        let lastSyncTime = UserDefaults.standard.appearanceModeTimestamp  // our last dual-write
        let sharedStamp  = UserDefaults.shared.appearanceModeTimestamp
        if sharedStamp > lastSyncTime {
            // Extension wrote after main app's last sync → shared wins
            let mode = UserDefaults.shared.appearanceMode
            UserDefaults.standard.appearanceMode = mode
            UserDefaults.standard.appearanceModeTimestamp = sharedStamp
        } else {
            // Standard wins (Settings.app changed, or both are in sync)
            let mode = UserDefaults.standard.appearanceMode
            UserDefaults.shared.setAppearanceModeStamped(mode)
            UserDefaults.standard.appearanceModeTimestamp = UserDefaults.shared.appearanceModeTimestamp
        }

        // Bootstrap the OpenMDict sidecar index cache. Must run before any
        // MDictReader is constructed so the parsers can use the fast path
        // on first dictionary load.
        //
        // `.batched` mode queues slow-path sidecar writes rather than
        // dispatching them immediately — this concentrates all CPU on
        // parsing during the initial bulk load. `DictionaryService.loadAll
        // Dictionaries()` drains the queue and switches to `.immediate`
        // once loading is done.
        DictionaryService.shared.bootstrapSidecarCache(writeMode: .batched)

        // Initialize persistent store — CloudKit enabled only when user opted in.
        let syncMode = SyncModeService.shared.currentMode
        CoreDataStack.shared.setup(enableCloudKit: syncMode == .cloudSync)

        // Install the remote-change preprocessor.
        // Checks for a nuclear reset signal (from another device) before
        // running dedup.  If a signal is found, performs a passive reset
        // and skips dedup entirely.
        iCloudResetOrchestrator.shared.installPreprocessor()

        // Register for remote notifications (CloudKit uses silent push for sync)
        application.registerForRemoteNotifications()

        // Initialize dictionary service — defer when sync mode is undecided
        // (first install).  SetupViewController will call setup() after the
        // user chooses cloud sync or offline.
        if syncMode != .notDecided {
            DictionaryService.shared.setup()
        }

        // Check for an unprocessed nuclear reset signal from another device.
        // Handles the case where this device was offline/killed when the
        // nuke happened.  The check is async and non-blocking — if a signal
        // is found, it performs a passive reset and posts a notification
        // that SceneDelegate observes to reset the UI.
        if syncMode == .cloudSync {
            Task {
                await iCloudResetOrchestrator.shared.checkAndHandlePassiveReset()
            }
        }

        // M14 POC: prewarm the Foundation Models session if the AI Coach
        // feature is both supported AND enabled by the user. Prewarm is
        // fire-and-forget and cuts first-generation latency by ~40%; it
        // compiles only on iOS 26+ SDK because it touches FoundationModels.
        if #available(iOS 26, *), AICoach.isGenerationReady {
            AICoachService.shared.prewarm()
        }

        // iPadOS 26+: the menu bar comes from this handler, not from
        // buildMenu(with:).
        ReaderMainMenu.install { .openMDict }

        // M15: register the background article-embedding indexing task.
        // Must run during launch — Apple requires a handler for every
        // BGTaskSchedulerPermittedIdentifiers entry before launch returns.
        // register() / scheduleIfNeeded() self-gate on iOS 26 + feature
        // availability, so this is safe on all deployment targets.
        ArticleIndexBackgroundScheduler.shared.register()

        return true
    }

    // MARK: - Remote Notifications (CloudKit Sync)

    func application(
        _ application: UIApplication,
        didReceiveRemoteNotification userInfo: [AnyHashable: Any],
        fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
    ) {
        // NSPersistentCloudKitContainer handles CloudKit push internally.
        // We just need to call the completion handler.
        completionHandler(.newData)
    }

    // MARK: - UISceneSession Lifecycle

    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        return UISceneConfiguration(name: "Default Configuration", sessionRole: connectingSceneSession.role)
    }

    func application(
        _ application: UIApplication,
        didDiscardSceneSessions sceneSessions: Set<UISceneSession>
    ) {
        // Clean up resources for discarded scenes
    }

    // MARK: - Menu Builder (iPad Keyboard Shortcut HUD)

    /// iOS 15–25: the system calls this to build the keyboard shortcut HUD / menu bar.
    override func buildMenu(with builder: UIMenuBuilder) {
        super.buildMenu(with: builder)
        ReaderMainMenu.openMDict.build(with: builder)
    }
}
