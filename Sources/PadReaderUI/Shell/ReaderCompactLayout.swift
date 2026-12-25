//
//  ReaderCompactLayout.swift
//  PadReaderUI
//
//  The narrow layout of a window as the split shell sees it, and what the
//  two layouts hand each other when the window changes width.
//
//  Why: while a window is narrow the split view shows one controller of
//  its own in place of the columns, with its own query list, its own pages
//  and its own way around them. The shell says what should happen; which
//  tab that is, and what is pushed on it or popped, is the layout's.
//

#if os(iOS)
import PadReaderCore
import UIKit

/// What one layout of a window hands to the other.
public struct ReaderHandOff {
    /// What the window searches in; nil when nothing is chosen yet.
    public let selection: (any ScopeSelection)?
    /// The open pages, front first.
    public let pages: [PageItem]
    /// The index of the page the reader is on.
    public let currentPageIndex: Int
    /// What is in front, as a tab; nil when a tab bar has nothing selected.
    public let tab: ReaderTab?

    public init(selection: (any ScopeSelection)?, pages: [PageItem], currentPageIndex: Int, tab: ReaderTab?) {
        self.selection = selection
        self.pages = pages
        self.currentPageIndex = currentPageIndex
        self.tab = tab
    }
}

/// The layout a window has while it is narrow.
///
/// The split shell reads `queryList` and `pageContainer` while its own view
/// loads, also in a wide window. It calls the rest while the window is
/// narrow, but for the change of width itself: `takeOver(_:)` comes just
/// before the layout shows, or once a window has appeared narrow, and either
/// way it can come before the view loads. `handOver()` comes just before the
/// layout leaves the screen, or just after when UIKit reports the change
/// late, and also whenever the state of a narrow window is saved.
///
/// A window that starts narrow without open pages hands nothing over, not
/// even what it searches in. The layout then picks what to search first by
/// itself, and waits for it while the library is empty.
@MainActor
public protocol ReaderCompactLayout: UIViewController {
    /// The layout's own query list. The shell follows its field.
    var queryList: QueryListViewController { get }
    /// The layout's own pages. The shell follows their search and sends the
    /// commands for pages there.
    var pageContainer: PageContainerViewController { get }

    // MARK: Change of width

    /// Replaces everything the layout shows with `state`, also with an
    /// empty list of pages, and selects its tab.
    func takeOver(_ state: ReaderHandOff)
    /// What the layout shows now. Only reads.
    func handOver() -> ReaderHandOff

    // MARK: Query

    /// Whether the query list is what the user sees, not a page over it or
    /// another tab.
    var isQueryListFrontmost: Bool { get }
    /// Goes back to the query list where it lives, without bringing that
    /// place in front.
    func showQueryList()
    /// Searches in `selection`, with the query list in front.
    func search(in selection: any ScopeSelection)
    /// Brings the query list in front and activates its field, with `text`
    /// in it when there is one.
    func focusQueryField(typing text: String?)

    // MARK: Pages

    /// Opens an entry in front, as the query list does for a tapped row,
    /// and records it.
    func openEntry(_ opening: QueryOpening)
    /// Opens a page in front. Records nothing.
    func showPage(_ page: PageItem, animated: Bool)

    // MARK: Other places

    /// Brings the saved entries in front, read again.
    func showSavedEntries()
    /// Brings the history in front, read again.
    func showHistory()
    /// Brings the management screen for `slot` in front and hands it the
    /// file.
    func openIncomingFile(_ url: URL, in slot: FlowSlot)
}
#endif
