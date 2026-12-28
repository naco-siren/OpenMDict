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

    init() {
        super.init(title: L10n.TabBar.management)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var destinations: [SidebarDestination] { OpenMDictDestination.forManagementTab }

    override func sceneDidActivate() {
        debugLog("🪄 management didBecomeActive → \(AICoach.diagnosticSummary)")
    }
}
