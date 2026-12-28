//
//  OpenMDictDestinations.swift
//  OpenMDict-iOS
//
//  OpenMDict's places beside its dictionaries, in the one order the
//  sidebar's management section and the compact layout's Management tab
//  share, with the names and symbols both show.
//

import PadReaderUI

enum OpenMDictDestination: String {
    case aiCoach
    case bookmarks
    case lookupHistory
    case addGroup
    case importDictionary
    case managePresets
    case newUserGuide
    case iCloudTroubleshoot
    case changeAppIcon
    case articleIndex
    case settings
    /// DEBUG only: the article-embedding throughput test.
    case articleEmbedPOC

    /// The places offered now, in order.
    private static var offered: [OpenMDictDestination] {
        var offered: [OpenMDictDestination] = []
        // First, so that users find it first (iOS 26+).
        if AICoach.isVisible { offered.append(.aiCoach) }
        offered += [.bookmarks, .lookupHistory, .addGroup, .importDictionary, .managePresets,
                    .newUserGuide, .iCloudTroubleshoot, .changeAppIcon]
        // Article-content search indexing (iOS 26+).
        if ArticleIndexCoordinator.shared.isAvailable { offered.append(.articleIndex) }
        offered.append(.settings)
        #if DEBUG
        offered.append(.articleEmbedPOC)
        #endif
        return offered
    }

    /// The sidebar's management section.
    static var forSidebar: [SidebarDestination] { offered.map(\.row) }

    /// The compact layout's Management tab. Bookmarks and history have tabs
    /// of their own there.
    static var forManagementTab: [SidebarDestination] {
        offered.filter { $0 != .bookmarks && $0 != .lookupHistory }.map(\.row)
    }

    private var row: SidebarDestination {
        switch self {
        case .aiCoach:
            row(L10n.Sidebar.aiCoach, "apple.intelligence")
        case .bookmarks:
            row(L10n.Sidebar.bookmarks, "bookmark", staysSelected: true)
        case .lookupHistory:
            row(L10n.Sidebar.lookupHistory, "clock.arrow.circlepath", staysSelected: true)
        case .addGroup:
            row(L10n.Sidebar.addNewGroup, "folder.badge.plus", staysSelected: true, inlineSection: .collections)
        case .importDictionary:
            row(L10n.Sidebar.importDictionary, "plus.circle", staysSelected: true, inlineSection: .sources)
        case .managePresets:
            row(L10n.Sidebar.downloadPresets, "icloud.and.arrow.down")
        case .newUserGuide:
            row(L10n.Tutorial.title, "graduationcap")
        case .iCloudTroubleshoot:
            row(L10n.Troubleshoot.title, "key.icloud")
        case .changeAppIcon:
            row(L10n.AppIcon.title, "app.badge.checkmark")
        case .articleIndex:
            // An iOS 17 symbol; the row needs iOS 26.
            row(L10n.ArticleIndex.title, "mail.and.text.magnifyingglass")
        case .settings:
            row(L10n.Sidebar.appSettings, "gearshape", isOutsideApp: true)
        case .articleEmbedPOC:
            // An English label for a diagnostic that users never see.
            row("Article Embed POC", "waveform.path.ecg")
        }
    }

    private func row(
        _ title: String, _ symbol: String,
        staysSelected: Bool = false, inlineSection: LibrarySidebarSection? = nil,
        isOutsideApp: Bool = false
    ) -> SidebarDestination {
        SidebarDestination(id: rawValue, title: title, symbol: symbol,
                           staysSelected: staysSelected, inlineSection: inlineSection,
                           isOutsideApp: isOutsideApp)
    }
}
