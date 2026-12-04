//
//  DetailContainerViewController.swift
//  OpenMDict-iOS
//
//  OpenMDict's page container: PadReaderUI's PageContainerViewController
//  with OpenMDict's wording, grid and pager, the Settings.bundle values it
//  bridges to the App Group for the Action Extension, and where it records
//  history, stores appearance and zoom, opens windows and plays sounds.
//

import PadReaderCore
import PadReaderUI
import UIKit

final class DetailContainerViewController: PageContainerViewController {

    /// `pageProvider` is the scene's, shared with the shells and the
    /// window's other containers. `isCompactLayoutInstance` is true only for
    /// CompactTabBarController's lookup container: it starts at, and stores,
    /// the compact layout's zoom, and claims keyboard shortcuts while the
    /// split view is collapsed.
    init(pageProvider: any PageContentProvider, isCompactLayoutInstance: Bool = false) {
        super.init(provider: pageProvider, environment: OpenMDictPageEnvironment(),
                   pageLimit: UserDefaults.standard.articlesCapacity.limit,
                   appearance: UserDefaults.standard.appearanceMode,
                   strings: .openMDict,
                   servesCompactLayout: isCompactLayoutInstance)
        #if VERBOSE_LOGGING
        log = { message, file, line in debugLog(message, file: file, line: line) }
        #endif
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Current lookup context for recording entry-link and Jump Search
    /// lookups, as the history service takes it: (dictId, nil) for one
    /// dictionary, (nil, groupId) for a group or "all". Set by
    /// MainSplitViewController and CompactTabBarController on every word tap.
    var lookupContext: (dictId: String?, groupId: String?)? {
        get { lookupScope.map { (dictId: $0.sourceID, groupId: $0.collectionID) } }
        set { lookupScope = newValue.flatMap { LookupScope(sourceID: $0.dictId, collectionID: $0.groupId) } }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        subscribeToSettingsAppearance()
        subscribeToArticlesCapacityChanges()
    }

    private func subscribeToSettingsAppearance() {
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
                UserDefaults.shared.setAppearanceModeStamped(stored)
                UserDefaults.standard.appearanceModeTimestamp = UserDefaults.shared.appearanceModeTimestamp
                self.adoptAppearance(stored)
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

                self.refreshEnhanceDarkModeVisibility()

                let newLimit = UserDefaults.standard.articlesCapacity.limit
                guard newLimit != self.pageLimit else { return }
                self.pageLimit = newLimit
            }
        }
    }

    override func makeGrid(environment: any PageEnvironment) -> PageGridViewController {
        ArticlesViewController(pageEnvironment: environment)
    }

    override func makePager(environment: any PageEnvironment) -> PagePagerViewController {
        ArticleViewController(pageEnvironment: environment)
    }

    /// Records the article in history under the dictionary the link or
    /// selection was in. Without a search context it goes under every
    /// dictionary ("all").
    override func recordOpenedFromPage(_ page: PageItem, inSource sourceID: String,
                                       scope: LookupScope?) {
        let context: (dictId: String?, groupId: String?) =
            scope.map { (dictId: $0.sourceID, groupId: $0.collectionID) } ?? (nil, "all")
        LookupHistoryService.shared.recordLookup(
            word: page.word, dictId: sourceID,
            lookupContextDictId: context.dictId, lookupContextGroupId: context.groupId
        )
    }

    /// Dual-write: standard (Settings.bundle consistency) + shared (Extension
    /// visibility). Both sides are stamped so the merge logic in AppDelegate
    /// knows which is newer.
    override func persistAppearance(_ mode: AppearanceMode) {
        UserDefaults.shared.setAppearanceModeStamped(mode)
        UserDefaults.standard.appearanceMode = mode
        UserDefaults.standard.appearanceModeTimestamp = UserDefaults.shared.appearanceModeTimestamp
    }

    /// Persist for next session (no-op when the toggle is off). Regular and
    /// compact instances persist to separate keys so the runtime
    /// independence between them survives across launches.
    override func persistZoomLevel(_ level: Int) {
        UserDefaults.shared.persistZoomLevelIfEnabled(level, compact: servesCompactLayout)
    }

    override func openInNewWindow(_ page: PageItem) -> Bool {
        let session = view.window?.windowScene?.session
        SceneDelegate.openNewWindow(for: page, sourceSession: session)
        return true
    }

    /// Plays a `sound://` link from the article's dictionary; the link
    /// router hands back no other scheme.
    override func handleInterceptedLink(_ url: URL, scheme: String, on page: PageItem) {
        guard scheme == "sound" else { return }
        AudioService.shared.play(url: url, dictId: page.dictId)
    }
}
