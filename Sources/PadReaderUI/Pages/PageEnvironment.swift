//
//  PageEnvironment.swift
//  PadReaderUI
//
//  What the page grid, the pager, their cells, the content loader and the
//  page container take from the app: what it records about an entry and
//  the changes the user makes to it, the HTML of each state of a page, the
//  address a page is shown under, the placeholder over a page whose source
//  is missing, the page view each kind of collection builds, the activity
//  a dragged page carries and a page container donates, the zoom step
//  pages start at, and whether the app shows more than one window. A page
//  container, grid or pager receives the environment when it is created,
//  and a grid or pager hands it to its cells in every configure call.
//  Nothing is read from anywhere else, so screens with different
//  environments can run side by side.
//

#if os(iOS)
import Combine
import PadReaderCore
import UIKit

/// Which collection a page view is built for. An app usually gives each
/// its own header and controls.
public enum PageCollectionKind: Hashable, Sendable {
    /// Pages shown by `PageGridViewController`, in any `PageLayoutMode` (columns, grid or list).
    case grid
    /// Pages shown one at a time by `PagePagerViewController`. The pager
    /// does not act on the page view's `.newWindowButton` or
    /// `.dragInteraction` features, so a pager configuration leaves them
    /// out.
    case pager
}

/// The placeholder over a page whose source is missing or could not be
/// opened. The page's title is shown above `message`.
public struct PageStatusOverlay: Equatable, Sendable {
    /// An SF Symbol name.
    public var symbol: String
    /// The line under the title.
    public var message: String

    public init(symbol: String, message: String) {
        self.symbol = symbol
        self.message = message
    }
}

/// What the app records about entries and sources, and the changes the
/// user makes to it from a page. The bookmark is read when a page is
/// configured, when its context menu opens, and again after
/// `bookmarkChanges` emits; the open count when a page is configured and
/// after `openCountChanges` emits. The source's enhance strength is read
/// when a page is configured or displayed, after `enhanceStrengthChanges`
/// emits, and when a page's context menu opens. Answers are read
/// synchronously, so they should be cheap. The publishers report every
/// change, whoever makes it; a grid or pager subscribes when its view
/// loads and receives on the main queue, so visible pages stay current.
@MainActor
public protocol PageAnnotations {
    /// Whether the entry is bookmarked; sets the header's bookmark button.
    func isBookmarked(_ entry: EntryReference) -> Bool
    /// How many times the entry has been opened, for the open-count row;
    /// nil hides the row. Return nil, not 0, for an entry never opened:
    /// 0 is shown as a count.
    func openCount(for entry: EntryReference) -> Int?
    /// How strongly the source's pages are recoloured in dark appearance;
    /// nil when they are not.
    func enhanceStrength(forSource sourceID: String) -> EnhanceDarkModeStrength?

    /// Adds a bookmark on `entry`, or removes the one it has. Returns true
    /// when it adds one.
    @discardableResult
    func toggleBookmark(_ entry: EntryReference) -> Bool
    /// Called after the user adds a bookmark from a page's controls, for an
    /// app that counts the bookmarks made; it may also be called when the
    /// store already had one.
    func didBookmark(_ entry: EntryReference)
    /// Sets how strongly the source's pages are recoloured in dark
    /// appearance; nil turns the recolouring off.
    func setEnhanceStrength(_ strength: EnhanceDarkModeStrength?, forSource sourceID: String)

    /// Emits after each change to the bookmarks, never on subscription.
    var bookmarkChanges: AnyPublisher<Void, Never> { get }
    /// Emits after each change that can alter an open count, never on
    /// subscription.
    var openCountChanges: AnyPublisher<Void, Never> { get }
    /// Emits after each change that can alter a source's enhance strength,
    /// never on subscription.
    var enhanceStrengthChanges: AnyPublisher<Void, Never> { get }
}

/// What the page grid, the pager, their cells, the content loader and the
/// page container take from the app. They hold the environment strongly,
/// so an environment that refers to its owner holds it weakly.
@MainActor
public protocol PageEnvironment {
    /// What the app records about the entry a page shows.
    var annotations: any PageAnnotations { get }

    /// The page view each cell of a `kind` collection builds. A cell asks
    /// once, on its first configure, and keeps that page view for its
    /// lifetime. Cells of one kind can share one web view configuration:
    /// build it once and return it from every call.
    func pageViewConfiguration(for kind: PageCollectionKind) -> PageView.Configuration

    /// The document shown while the page waits for its source, and under a
    /// status overlay. `traitCollection` is that of the view showing the
    /// page, so colours resolve for the appearance it shows.
    func pendingHTML(for page: PageItem, traitCollection: UITraitCollection) -> String
    /// The document for loaded content. `html` and `css` are the two halves
    /// of the page's `.loaded` content. `traitCollection` as above.
    func loadedHTML(_ html: String, css: String?, for page: PageItem,
                    traitCollection: UITraitCollection) -> String
    /// The document shown when the source has no entry under the page's
    /// key. `traitCollection` as above.
    func notFoundHTML(for page: PageItem, traitCollection: UITraitCollection) -> String
    /// The address loaded content is shown under. Relative references in
    /// the page resolve against it, and a page shown under its source's
    /// resource address is same-origin with the source's files, which
    /// `@font-face` needs because fonts are fetched with CORS. nil shows
    /// the page under `about:blank`. The pending, not-found and status
    /// documents are always shown under `about:blank`.
    func baseURL(for page: PageItem) -> URL?
    /// The placeholder for a page whose content is `.unavailable` or
    /// `.loadFailed`.
    func statusOverlay(for page: PageItem) -> PageStatusOverlay

    /// The activity for a page: carried by a page dragged out of the grid,
    /// with `sessionID` the persistent identifier of the dragging window's
    /// scene session (nil when the grid is in no window scene), and donated
    /// by a page container for the page it shows, with `sessionID` nil. An
    /// app that closes the page in the dragging window once another opens
    /// it records the id in the activity.
    func activity(for page: PageItem, draggedFromSession sessionID: String?) -> NSUserActivity
    /// The zoom step pages in a `kind` collection start at. A page
    /// container asks once for the zoom step it starts at (`.pager` for a
    /// container serving the compact layout, else `.grid`); a grid or pager
    /// asks at most once, and not when `setZoomLevel(_:)` comes first.
    func initialZoomLevel(for kind: PageCollectionKind) -> Int
    /// Whether the app can show more than one window. The grid's context
    /// menu offers to open a page in a new window only then; it is read
    /// each time the menu opens.
    var supportsMultipleWindows: Bool { get }
}
#endif
