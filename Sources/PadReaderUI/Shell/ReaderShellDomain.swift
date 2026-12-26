//
//  ReaderShellDomain.swift
//  PadReaderUI
//
//  What the split shell asks of an app: the screens of its columns, its
//  library as something to search in, the drafts its management screens
//  edit, and where an opened entry is recorded.
//
//  Why: the shell decides which screens show and in what order things
//  happen; what is on the screens, and what stands behind an id, is the
//  app's. One object answers all of it, so that the screens of a window
//  can share what they need to share, such as a search session.
//

#if os(iOS)
import PadReaderCore
import UIKit

/// A place the split shell shows itself when the sidebar's row for it is
/// tapped, and whose row it selects.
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
/// Each `make` method is called once per window: the first three while the
/// shell is created, the sidebar first, then the query list, then the pages;
/// the others while its view loads. The screens may share state that the
/// domain keeps.
///
/// Then the shell sets the callbacks of these screens for what the user
/// taps, for the last page that closes and for what a management screen
/// reports. They replace any that were set in a `make` method. The callbacks
/// of the compact layout's own list and pages are the layout's to set.
@MainActor
public protocol ReaderShellDomain: AnyObject {

    // MARK: Screens

    /// The library sidebar.
    func makeSidebar() -> LibrarySidebarViewController
    /// The query list of the columns. The compact layout has its own.
    func makeQueryList() -> QueryListViewController
    /// The pages of the columns. The compact layout has its own.
    func makePageContainer() -> PageContainerViewController
    func makeSavedEntryList() -> SavedEntryListViewController
    func makeHistoryList() -> HistoryListViewController
    func makeCompactLayout() -> any ReaderCompactLayout
    /// Makes the management screens.
    var flows: any ReaderFlows { get }

    // MARK: Library

    // The sidebar lists nothing at all, its destinations included, until its
    // data source has a default collection. An app without collections of
    // its own lists that one, with every source in it.

    /// What a window searches in that does not know better; nil while the
    /// library has nothing to search.
    var initialSelection: (any ScopeSelection)? { get }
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

    /// The id of the sidebar's destination for `place`, or nil when the
    /// app offers none.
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
    /// leaves the management screens. Not called when one of them has added
    /// or edited a source or created a collection while the window is
    /// narrow.
    func discardDrafts()
    /// What the source screen shows for a file that was opened with the
    /// app, or nil when the app adds no sources from such a file. The slot
    /// does not name the file: the screen is handed it once it shows.
    func flowSlot(forIncomingFile url: URL) -> FlowSlot?

    // MARK: Records

    /// The user opened `page`, an entry of the source `sourceID`, from a
    /// list of the shell's columns or through a link into the app. What is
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
