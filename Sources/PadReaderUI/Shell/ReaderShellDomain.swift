//
//  ReaderShellDomain.swift
//  PadReaderUI
//
//  What the split shell asks of an app: the screens of both layouts, its
//  library as something to search in, the drafts its management screens
//  edit, and where an opened entry is recorded.
//
//  Why: the shell decides which screens show and in what order things
//  happen; what is on the screens, and what stands behind an id, is the
//  app's. One object answers all of it, so that the screens of a window
//  can share what they need to share, such as a search session.
//

#if os(iOS)
import Combine
import PadReaderCore
import UIKit

/// A place the split shell shows itself when its row in the sidebar or in
/// the list of the management tab is tapped. The columns also select the
/// sidebar's row for it.
public enum ReaderPlace: CaseIterable, Sendable {
    /// The entries the user saved.
    case savedEntries
    /// The entries the user opened before.
    case history
    /// The form that adds a source.
    case addSource
    /// The form that creates a collection.
    case newCollection
}

/// The app behind one window's split shell, which holds it strongly.
///
/// A window has two layouts, the columns and the compact one, and each has
/// screens of its own. So the sidebar, the query list, the two entry lists,
/// the pages and the management screens are asked for once for each. Those
/// of the columns come while the shell is created, the sidebar first, then
/// the query list, then the pages, and the others while its view loads; so
/// do those of the compact layout, also in a wide window; its sidebar and
/// its management screens may come later, when its own view loads. The
/// screens may share state that the domain keeps.
///
/// Then the shell sets the callbacks of these screens for what the user
/// taps, for the last page that closes and for what a management screen
/// reports. They replace any that were set in a `make` method.
@MainActor
public protocol ReaderShellDomain: AnyObject {

    // MARK: Screens

    /// The library sidebar.
    func makeSidebar() -> LibrarySidebarViewController
    /// A query list that has no session yet: `attachSession(to:isShared:)`
    /// follows.
    func makeQueryList() -> QueryListViewController
    /// - Parameter servesCompactLayout: Whether these are the pages of the
    ///   compact layout's query tab. False for the pages of the columns,
    ///   and for those the compact layout asks for each time an entry is
    ///   opened from its saved entries or its history.
    func makePageContainer(servesCompactLayout: Bool) -> PageContainerViewController
    func makeSavedEntryList() -> SavedEntryListViewController
    func makeHistoryList() -> HistoryListViewController
    /// The list of the compact layout's management tab: the destinations
    /// that have no tab of their own.
    func makeManagementList() -> DestinationListViewController
    /// Makes the management screens.
    var flows: any ReaderFlows { get }

    /// Gives `list` the session it searches with. An app whose query lists
    /// make their own does nothing here.
    ///
    /// The list of the columns gets the window's shared session as soon as
    /// it is made. The list of the compact layout gets one of its own when
    /// the layout's view loads, unless the columns have handed over to it
    /// by then, and the shared one each time they do.
    func attachSession(to list: QueryListViewController, isShared: Bool)

    // MARK: Tabs

    // What leads to a tab that is left out leaves the user in place; the
    // list of that tab is still made and read. An app that offers details
    // or forms, or adds sources from files, needs the management tab: they
    // are pushed there.

    /// The tabs of the compact layout, `ReaderTab.query` among them.
    var tabLayout: ReaderTabLayout { get }
    /// The title and the symbols of `tab`. Called once for each tab of the
    /// layout, and for the management tab also when it is left out.
    func makeTabBarItem(for tab: ReaderTab) -> UITabBarItem
    /// Whether the compact layout activates its query field without a tap:
    /// when it appears, when the app asks through
    /// `ReaderSplitViewController.focusQueryFieldAutomatically()`, and when
    /// a tap on the query tab leads back from its pages. Read each time.
    var focusesQueryFieldAutomatically: Bool { get }

    // MARK: Library

    // The sidebar lists nothing at all, its destinations included, until its
    // data source has a default collection. An app without collections of
    // its own lists that one, with every source in it.

    /// What a window searches in that does not know better; nil while the
    /// library has nothing to search.
    var initialSelection: (any ScopeSelection)? { get }
    /// Sends the initial selection whenever the library changes and has
    /// one, and the present one at once. A compact layout that finds
    /// nothing to search waits for the first value. It searches in that
    /// very value, a main-queue turn later, unless something was selected
    /// meanwhile.
    var initialSelectionUpdates: AnyPublisher<any ScopeSelection, Never> { get }
    /// The source or collection of `scope`, or nil when the library holds
    /// none with that id now.
    func selection(for scope: LookupScope) -> (any ScopeSelection)?
    /// The collection at `index` of those the sidebar lists. Asked by
    /// place, so that it is the right one also among collections that share
    /// an id.
    func selection(ofCollectionAt index: Int) -> (any ScopeSelection)?
    /// The source at `index` among the members of the collection at
    /// `collectionIndex`.
    func selection(ofSourceAt index: Int, inCollectionAt collectionIndex: Int) -> (any ScopeSelection)?

    // MARK: Sidebar

    /// The id of the destination for `place`, in the sidebar and in the
    /// list of the management tab, or nil when the app offers none.
    func destinationID(of place: ReaderPlace) -> String?

    // MARK: Management

    // An app whose users make no collections names no destination for
    // `ReaderPlace.newCollection` and leaves the drafts empty: the shell
    // then asks for no draft of a collection. The details of the default
    // collection still open the two collection screens, so such an app, too,
    // supplies `collectionManagement` or screens of its own for these roles.

    /// Starts editing the collection with this id, or a new one for nil.
    /// Called before the screens that edit it show.
    func beginDraft(ofCollection id: String?)
    /// The name the new collection starts with.
    var draftName: String { get }
    /// Drops everything that was begun and not saved. Called when the user
    /// leaves the management screens of the columns. Not called when one of
    /// them has added or edited a source or created a collection while the
    /// window is narrow.
    func discardDrafts()
    /// Drops the draft of a collection and nothing else: a source that is
    /// being added is kept. Called when the collection screen of the
    /// compact layout reports that it was dismissed, and when the user
    /// leaves the details of a source or a collection there, which are
    /// opened from its sidebar. Not called when the user goes back from the
    /// form of a new collection: that draft stays until the next one begins
    /// or `discardDrafts()` is called.
    func discardCollectionDraft()
    /// What the source screen shows for a file that was opened with the
    /// app, or nil when the app adds no sources from such a file. The slot
    /// does not name the file: the screen is handed it once it shows.
    func flowSlot(forIncomingFile url: URL) -> FlowSlot?

    // MARK: Records

    /// The user opened `page`, an entry of the source `sourceID`, from a
    /// list of either layout or through a link into the app. What is
    /// opened from within a page is reported to
    /// `PageContainerViewController.recordOpenedFromPage(_:inSource:scope:)`.
    ///
    /// - Parameter scope: What the query list searched in when the entry
    ///   was opened from it or through a link; nil when it was opened from
    ///   the saved entries or the history.
    func recordOpened(_ page: PageItem, inSource sourceID: String, scope: LookupScope?)
}

extension ReaderShellDomain {
    /// The shell's own place `destination` leads to, or nil when the app
    /// opens it.
    func place(of destination: SidebarDestination) -> ReaderPlace? {
        ReaderPlace.allCases.first { destinationID(of: $0) == destination.id }
    }
}
#endif
