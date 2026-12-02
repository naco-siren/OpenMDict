//
//  PagerPageCell.swift
//  PadReaderUI
//
//  One page of a horizontal pager. The pager recycles its cells, so the
//  number of live web views is bounded by the cells it keeps, not by the
//  number of pages. A cell builds its page view once, on its first
//  configure, and keeps it across reuse. The cell wires no callbacks of the
//  page view; its owner wires them after each configure, because reuse
//  clears them.
//

#if os(iOS)
import PadReaderCore
import UIKit

@MainActor
public final class PagerPageCell: UICollectionViewCell {

    /// The cell's page view; nil until the first configure.
    public private(set) var pageView: PageView?
    /// The page shown; nil before the first configure and after reuse.
    private var currentPage: PageItem?
    private var environment: (any PageEnvironment)?

    public override init(frame: CGRect) {
        super.init(frame: frame)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Shows `page`, loading its content only when the page or its content
    /// changed. The page view is built from the first configure's environment
    /// and is not rebuilt; annotations and documents come from the latest
    /// configure's environment. Pass the same environment every time so the
    /// two agree.
    public func configure(_ page: PageItem, environment: any PageEnvironment) {
        let pageView: PageView
        if let existing = self.pageView {
            pageView = existing
        } else {
            pageView = .filling(contentView, configuration: environment.pageViewConfiguration(for: .pagerPageCell))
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
        // A pager page is configured as it comes into view, so it applies
        // its source's enhance strength here.
        pageView.setDarkModeEnhance(strength: annotations.enhanceStrength(forSource: page.entry.sourceID))

        if pageChanged || contentChanged {
            PageContentLoader.load(page, into: pageView, traitCollection: traitCollection, environment: environment)
        }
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

    public func setZoomLevel(_ level: Int) { pageView?.setZoomLevel(level) }
    public func setDarkModeEnhance(strength: EnhanceDarkModeStrength?) { pageView?.setDarkModeEnhance(strength: strength) }
    public func scroll(toAnchor anchorID: String?) { pageView?.scroll(toAnchor: anchorID) }
    @available(iOS 16.0, *)
    public func presentFind() { pageView?.presentFind() }
    @available(iOS 16.0, *)
    public func dismissFind() { pageView?.dismissFind() }
    public var isFindNavigatorVisible: Bool { pageView?.isFindNavigatorVisible ?? false }

    /// Loads the current page's content again.
    private func reloadPage() {
        guard let page = currentPage, let environment, let pageView else { return }
        PageContentLoader.load(page, into: pageView, traitCollection: traitCollection, environment: environment)
    }
}
#endif
