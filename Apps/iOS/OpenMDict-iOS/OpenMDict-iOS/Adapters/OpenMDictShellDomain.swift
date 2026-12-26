//
//  OpenMDictShellDomain.swift
//  OpenMDict-iOS
//
//  OpenMDict behind one window: the screens of the split shell, the
//  dictionaries and groups it searches, the sessions its management
//  screens edit, and the lookup history.
//

import Combine
import OpenMDictKit
import PadReaderCore
import PadReaderUI
import UIKit

/// One per window. It keeps what the window's screens share: the search
/// session and the page provider.
final class OpenMDictShellDomain: ReaderShellDomain {

    let flows: any ReaderFlows

    /// The session of the columns' word list. The compact layout's list
    /// takes it over with the window's state.
    private(set) lazy var searchSession = DictionaryService.shared.createSpellingLookupSession()

    /// Answers every page container of the window.
    private lazy var pages = OpenMDictPageProvider()

    init(flows: any ReaderFlows) {
        self.flows = flows
    }

    // MARK: - Screens

    func makeSidebar() -> LibrarySidebarViewController {
        DictionaryListViewController()
    }

    func makeQueryList() -> QueryListViewController {
        WordListViewController()
    }

    /// The compact layout's word list searches with a session of its own
    /// until the columns first hand over to it.
    func attachSession(to list: QueryListViewController, isShared: Bool) {
        (list as? WordListViewController)?.searchSession =
            isShared ? searchSession : DictionaryService.shared.createSpellingLookupSession()
    }

    func makePageContainer(servesCompactLayout: Bool) -> PageContainerViewController {
        DetailContainerViewController(pageProvider: pages, isCompactLayoutInstance: servesCompactLayout)
    }

    func makeSavedEntryList() -> SavedEntryListViewController {
        BookmarkListViewController()
    }

    func makeHistoryList() -> HistoryListViewController {
        LookupHistoryListViewController()
    }

    func makeManagementList() -> DestinationListViewController {
        CompactManagementViewController()
    }

    // MARK: - Tabs

    let tabLayout = ReaderTabLayout(tabs: [.query, .savedEntries, .history, .management])

    /// Where the system has no filled symbol the tab keeps the plain one.
    func makeTabBarItem(for tab: ReaderTab) -> UITabBarItem {
        let (title, symbol) = switch tab {
        case .query: (L10n.TabBar.lookup, "character.book.closed")
        case .savedEntries: (L10n.TabBar.bookmarks, "bookmark")
        case .history: (L10n.TabBar.history, "clock.arrow.circlepath")
        case .management: (L10n.TabBar.management, "gearshape.2")
        }
        return UITabBarItem(title: title, image: UIImage(systemName: symbol),
                            selectedImage: UIImage(systemName: symbol + ".fill"))
    }

    /// The switch in the app's Settings; AppDelegate registers its default.
    var focusesQueryFieldAutomatically: Bool {
        UserDefaults.standard.bool(forKey: "searchAutoFocus")
    }

    // MARK: - Library

    var initialSelection: (any ScopeSelection)? {
        DictionaryService.shared.defaultGroup.map(OpenMDictScope.group)
    }

    /// The "all" group, which has every dictionary. The groups are read
    /// from disk, or arrive from iCloud, after launch.
    var initialSelectionUpdates: AnyPublisher<any ScopeSelection, Never> {
        DictionaryService.shared.$groups
            .compactMap { $0.first { $0.isDefault }.map(OpenMDictScope.group) }
            .eraseToAnyPublisher()
    }

    func selection(for scope: LookupScope) -> (any ScopeSelection)? {
        switch scope {
        case .collection(let id): DictionaryService.shared.group(id: id).map(OpenMDictScope.group)
        case .source(let id): DictionaryService.shared.dict(id: id).map(OpenMDictScope.dictionary)
        }
    }

    func selection(ofCollectionAt index: Int) -> (any ScopeSelection)? {
        let groups = DictionaryService.shared.groups
        return groups.indices.contains(index) ? OpenMDictScope.group(groups[index]) : nil
    }

    func selection(ofSourceAt index: Int, inCollectionAt collectionIndex: Int) -> (any ScopeSelection)? {
        let groups = DictionaryService.shared.groups
        guard groups.indices.contains(collectionIndex) else { return nil }
        let dicts = groups[collectionIndex].items
        return dicts.indices.contains(index) ? OpenMDictScope.dictionary(dicts[index]) : nil
    }

    // MARK: - Sidebar

    func destinationID(of place: ReaderPlace) -> String? {
        let destination: OpenMDictDestination = switch place {
        case .savedEntries: .bookmarks
        case .history: .lookupHistory
        case .addSource: .importDictionary
        case .newCollection: .addGroup
        }
        return destination.rawValue
    }

    // MARK: - Management

    func beginDraft(ofCollection id: String?) {
        let session = DictionaryService.shared.groupSession
        if let id {
            session.beginManaging(groupId: id)
        } else {
            session.beginCreate()
        }
    }

    var draftName: String {
        DictionaryService.shared.groupSession.pendingName ?? L10n.GroupInfo.newGroup
    }

    func discardDrafts() {
        DictionaryService.shared.importSession.reset()
        discardCollectionDraft()
    }

    func discardCollectionDraft() {
        DictionaryService.shared.groupSession.reset()
    }

    /// A dictionary is imported from its .mdx file.
    func flowSlot(forIncomingFile url: URL) -> FlowSlot? {
        url.pathExtension.lowercased() == "mdx" ? .addSource() : nil
    }

    // MARK: - Records

    func recordOpened(_ page: PageItem, inSource sourceID: String, scope: LookupScope?) {
        LookupHistoryService.shared.recordLookup(
            word: page.word, dictId: sourceID,
            lookupContextDictId: scope?.sourceID, lookupContextGroupId: scope?.collectionID
        )
    }
}
