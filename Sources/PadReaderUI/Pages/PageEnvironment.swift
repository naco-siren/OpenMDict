//
//  PageEnvironment.swift
//  PadReaderUI
//
//  What page cells and the content loader take from the app: what it
//  records about an entry, the HTML of each state of a page, the address a
//  page is shown under, the placeholder over a page whose source is
//  missing, and the page view each kind of cell builds. A cell receives the
//  environment in every configure call and reads nothing from anywhere
//  else, so screens with different environments can run side by side.
//

#if os(iOS)
import PadReaderCore
import UIKit

/// The kind of cell a page view is built for. An app usually gives each
/// kind its own header and controls.
public enum PageCellKind: Hashable, Sendable {
    /// `PageCell`: one page among others in a collection view, in any
    /// `PageLayoutMode` (columns, grid or list).
    case pageCell
    /// `PagerPageCell`: one page at a time, filling a horizontal pager.
    case pagerPageCell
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

/// What the app records about entries and sources. Cells read the bookmark
/// and the open count on every configure and refresh. A cell of a pager
/// also reads the source's enhance strength when it is configured. A cell
/// among others in a collection view does not apply the strength; its
/// owner calls `setDarkModeEnhance(strength:)`, typically as the cell is
/// displayed. Answers are read synchronously, so they should be cheap.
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
}

/// What page cells and the content loader take from the app. Cells hold
/// the environment strongly, so an environment that refers to its owner
/// holds it weakly.
@MainActor
public protocol PageEnvironment {
    /// What the app records about the entry a page shows.
    var annotations: any PageAnnotations { get }

    /// The page view a cell of `kind` builds. A cell asks once, on its
    /// first configure, and keeps that page view for its lifetime. Cells
    /// of one kind can share one web view configuration: build it once and
    /// return it from every call.
    func pageViewConfiguration(for kind: PageCellKind) -> PageView.Configuration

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
}
#endif
