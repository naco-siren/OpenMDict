//
//  PageCell.swift
//  PadReaderUI
//
//  A page among others in a collection view: a page view filling the cell,
//  used by the columns, grid and list layouts. The cell builds its page
//  view on its first configure, from the environment it is given, and
//  keeps it across reuse, so a cell holds one web view however often it is
//  reused. The cell wires no callbacks of the page view; its owner wires
//  them after each configure, because reuse clears them.
//

#if os(iOS)
import PadReaderCore
import UIKit

@MainActor
public final class PageCell: UICollectionViewCell {

    /// The cell's page view; nil until the first configure.
    public private(set) var pageView: PageView?
    /// The page shown; nil before the first configure and after reuse.
    private var currentPage: PageItem?
    private var environment: (any PageEnvironment)?

    public override init(frame: CGRect) {
        super.init(frame: frame)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Shows `page` as one of the pages laid out in `layoutMode`, loading
    /// its content only when the page or its content changed. The page view
    /// is built from the first configure's environment and is not rebuilt;
    /// annotations and documents come from the latest configure's
    /// environment. Pass the same environment every time so the two agree.
    /// The cell does not apply the source's enhance strength; its owner calls
    /// `setDarkModeEnhance(strength:)`, typically as the cell is displayed.
    public func configure(_ page: PageItem, layoutMode: PageLayoutMode, environment: any PageEnvironment) {
        let pageView: PageView
        if let existing = self.pageView {
            pageView = existing
        } else {
            pageView = .filling(contentView, configuration: environment.pageViewConfiguration(for: .pageCell))
            self.pageView = pageView
        }
        let pageChanged = currentPage?.id != page.id
        let contentChanged = currentPage?.content != page.content
        currentPage = page
        self.environment = environment

        let annotations = environment.annotations
        pageView.configure(title: page.displayTitle, sourceTitle: page.sourceTitle,
                           sourceID: page.entry.sourceID, isBookmarked: annotations.isBookmarked(page.entry))
        pageView.setOpenCount(annotations.openCount(for: page.entry))

        // In the grid the pages are previews: they neither scroll nor take
        // touches, and finding in one page does not apply.
        let isGrid = layoutMode == .grid
        pageView.webView.scrollView.isScrollEnabled = !isGrid
        pageView.setFindInPageHidden(isGrid)
        pageView.setWebViewInteractive(!isGrid)

        if pageChanged || contentChanged {
            PageContentLoader.load(page, into: pageView, traitCollection: traitCollection, environment: environment)
        }
        pageView.setGridLayout(isGrid)
    }

    public override func prepareForReuse() {
        super.prepareForReuse()
        pageView?.prepareForReuse()
        currentPage = nil
    }

    public override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        // The documents carry colours resolved for one appearance.
        if traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) {
            reloadPage()
        }
    }

    /// Sets the bookmark button from the annotations.
    public func refreshBookmarkState() {
        guard let page = currentPage, let environment, let pageView else { return }
        pageView.setBookmarked(environment.annotations.isBookmarked(page.entry))
    }

    /// Sets the open-count row from the annotations.
    public func refreshOpenCount() {
        guard let page = currentPage, let environment, let pageView else { return }
        pageView.setOpenCount(environment.annotations.openCount(for: page.entry))
    }

    /// Loads the current page's content again.
    public func reloadPage() {
        guard let page = currentPage, let environment, let pageView else { return }
        PageContentLoader.load(page, into: pageView, traitCollection: traitCollection, environment: environment)
    }

    public func setZoomLevel(_ level: Int) { pageView?.setZoomLevel(level) }
    public func setDarkModeEnhance(strength: EnhanceDarkModeStrength?) { pageView?.setDarkModeEnhance(strength: strength) }
    public func scroll(toAnchor anchorID: String?) { pageView?.scroll(toAnchor: anchorID) }
    /// `point` is in the cell's coordinates; the page view fills the cell,
    /// so it is passed on unchanged.
    public func isPointInHeader(_ point: CGPoint) -> Bool { pageView?.isPointInHeader(point) ?? false }
    public func setWebViewInteractive(_ interactive: Bool) { pageView?.setWebViewInteractive(interactive) }
    public func highlightKeyword(_ keyword: String?) { pageView?.highlightKeyword(keyword) }
    @available(iOS 16.0, *)
    public func presentFind() { pageView?.presentFind() }
    @available(iOS 16.0, *)
    public func dismissFind() { pageView?.dismissFind() }
}

extension PageView {
    /// A page view built from `configuration` and pinned to every edge of
    /// `contentView`, as a page cell's only content.
    static func filling(_ contentView: UIView, configuration: Configuration) -> PageView {
        let pageView = PageView(configuration: configuration)
        pageView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(pageView)
        NSLayoutConstraint.activate([
            pageView.topAnchor.constraint(equalTo: contentView.topAnchor),
            pageView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            pageView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            pageView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
        ])
        return pageView
    }
}
#endif
