//
//  CompactManagementViewController.swift
//  OpenMDict-iOS
//
//  Root view controller for the Management tab in compact (iPhone) layout:
//  PadReaderUI's destination list with the places of the sidebar's
//  management section that have no tab of their own.
//
//  Dictionary and group browsing is handled by the sidebar overlay
//  (DictionaryListViewController) opened from the Lookup tab.
//

import PadReaderUI
import UIKit

class CompactManagementViewController: DestinationListViewController {

    // MARK: - Callbacks

    /// "Import Dictionary" tapped
    var onImportSelected: (() -> Void)?

    /// "Add New Group" tapped
    var onAddGroupSelected: (() -> Void)?

    /// "Download Presets" tapped
    var onDownloadPresetsSelected: (() -> Void)?

    /// "New User Guide" tapped
    var onNewUserGuideSelected: (() -> Void)?

    /// "App Icon" tapped
    var onChangeAppIconSelected: (() -> Void)?

    /// "iCloud Troubleshooting" tapped
    var onTroubleshootSelected: (() -> Void)?

    /// "AI Coach" tapped (iOS 26+, only visible when AICoach.isVisible)
    var onAICoachSelected: (() -> Void)?

    /// The article-embedding throughput test, offered in DEBUG builds only.
    var onArticleEmbedPOCSelected: (() -> Void)?

    /// "Article Search Indexing" tapped (iOS 26+ only)
    var onArticleIndexSelected: (() -> Void)?

    /// "App Settings" tapped
    var onAppSettingsSelected: (() -> Void)?

    // MARK: - Lifecycle

    init() {
        super.init(title: L10n.TabBar.management)
        onSelect = { [weak self] in self?.open($0) }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var destinations: [SidebarDestination] { OpenMDictDestination.forManagementTab }

    override func sceneDidActivate() {
        debugLog("🪄 management didBecomeActive → \(AICoach.diagnosticSummary)")
    }

    private func open(_ destination: SidebarDestination) {
        guard let place = OpenMDictDestination(rawValue: destination.id) else { return }
        switch place {
        case .importDictionary: onImportSelected?()
        case .addGroup: onAddGroupSelected?()
        case .managePresets: onDownloadPresetsSelected?()
        case .newUserGuide: onNewUserGuideSelected?()
        case .changeAppIcon: onChangeAppIconSelected?()
        case .iCloudTroubleshoot: onTroubleshootSelected?()
        case .aiCoach: onAICoachSelected?()
        case .articleEmbedPOC: onArticleEmbedPOCSelected?()
        case .articleIndex: onArticleIndexSelected?()
        case .settings: onAppSettingsSelected?()
        case .bookmarks, .lookupHistory: break
        }
    }
}
