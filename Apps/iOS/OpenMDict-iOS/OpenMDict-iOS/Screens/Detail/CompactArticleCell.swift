//
//  CompactArticleCell.swift
//  OpenMDict-iOS
//
//  Collection view cell for the compact-mode horizontal article pager
//  (ArticleViewController).  Thin shell wrapping a shared ArticlePageView
//  configured with the `.compactPager` feature set (64pt header, full-bleed,
//  close button, no drag / new-window).
//
//  Deliberately mirrors ArticleCell (regular mode) so the compact pager gets
//  the same cell recycling + WKWebView reuse.  The old manual pager
//  (UIScrollView + rebuildPages) instead built one live WKWebView per article
//  and tore them all down + recreated them on every push; discarded webviews
//  were mid-navigation and got pinned by WebKit::NavigationState, leaking
//  unboundedly until the app OOM-crashed (`NSISVariable couldNotInstantiate`).
//  Recycling caps the live cell/WKWebView working set to the visible window.
//

import PadReaderCore
import PadReaderUI
import UIKit
import WebKit

final class CompactArticleCell: UICollectionViewCell {

    // MARK: - Page View

    private(set) var pageView: ArticlePageView!

    // MARK: - State

    private(set) var currentArticle: ArticleDisplayItem?
    private let pageEnvironment = OpenMDictPageEnvironment()

    // MARK: - Shared WKWebViewConfiguration

    private static let sharedWebViewConfiguration: WKWebViewConfiguration =
        MDictSchemeHandler.shared.makeConfiguration()

    // MARK: - Init

    override init(frame: CGRect) {
        super.init(frame: frame)

        let config = ArticlePageView.Configuration.compactPager(
            webViewConfig: Self.sharedWebViewConfiguration
        )
        pageView = ArticlePageView(configuration: config)
        pageView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(pageView)

        NSLayoutConstraint.activate([
            pageView.topAnchor.constraint(equalTo: contentView.topAnchor),
            pageView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            pageView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            pageView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: - Configuration

    /// Configure the cell's display state for `article`, (re)loading its HTML
    /// only when the article identity or content state changed.  Callbacks
    /// (entry-link, close, bookmark, …) are wired by the owning VC's cell
    /// registration closure, which has the article + VC in scope.
    func configure(with article: ArticleDisplayItem) {
        let articleChanged = (currentArticle?.id != article.id)
        let contentStateChanged = (currentArticle?.contentState != article.contentState)
        currentArticle = article

        let annotations = pageEnvironment.annotations
        pageView.configure(word: article.displayWord, dictName: article.dictName,
                           dictId: article.dictId, isBookmarked: annotations.isBookmarked(article.entry))
        pageView.setOpenCount(annotations.openCount(for: article.entry))

        pageView.setDarkModeEnhance(strength: annotations.enhanceStrength(forSource: article.dictId))

        if articleChanged || contentStateChanged {
            PageContentLoader.load(article, into: pageView, traitCollection: traitCollection, environment: pageEnvironment)
        }
    }

    // MARK: - Lifecycle

    override func prepareForReuse() {
        super.prepareForReuse()
        pageView.prepareForReuse()
        currentArticle = nil
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) {
            forceReloadWebView()
        }
    }

    // MARK: - Public Methods (proxies to pageView)

    func setZoomLevel(_ level: Int) {
        pageView.setZoomLevel(level)
    }

    func setDarkModeEnhance(strength: EnhanceDarkModeStrength?) {
        pageView.setDarkModeEnhance(strength: strength)
    }

    /// Scroll the inner WebView to an in-page anchor (cross-reference target).
    func scrollToAnchor(_ anchor: String?) {
        pageView.scrollToAnchor(anchor)
    }

    /// Refresh only the bookmark icon state from persistence.
    func refreshBookmarkState() {
        guard let article = currentArticle else { return }
        pageView.setBookmarked(pageEnvironment.annotations.isBookmarked(article.entry))
    }

    /// Refresh only the lookup count label from persistence.
    func refreshLookupCount() {
        guard let article = currentArticle else { return }
        pageView.setOpenCount(pageEnvironment.annotations.openCount(for: article.entry))
    }

    /// Re-render the current article's HTML (e.g. on light/dark appearance change).
    func forceReloadWebView() {
        guard let article = currentArticle else { return }
        PageContentLoader.load(article, into: pageView, traitCollection: traitCollection, environment: pageEnvironment)
    }

    @available(iOS 16.0, *)
    func presentFind() { pageView.presentFind() }

    @available(iOS 16.0, *)
    func dismissFind() { pageView.dismissFind() }

    var isFindNavigatorVisible: Bool { pageView.isFindNavigatorVisible }
}
