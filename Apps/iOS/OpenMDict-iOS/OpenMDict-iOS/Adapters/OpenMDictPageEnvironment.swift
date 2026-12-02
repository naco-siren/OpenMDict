//
//  OpenMDictPageEnvironment.swift
//  OpenMDict-iOS
//
//  What PadReaderUI's page cells take from OpenMDict: an article's
//  bookmark, lookup count and dark enhancement, its HTML from
//  ArticleHTMLRenderer under an mdict://<dictId>/ base URL, and the page
//  view of each cell kind.
//

import PadReaderCore
import PadReaderUI
import UIKit
import WebKit

struct OpenMDictPageEnvironment: PageEnvironment {

    var annotations: any PageAnnotations { OpenMDictPageAnnotations() }

    /// One configuration per cell kind, built when the first cell of that
    /// kind is configured and shared by every cell of that kind.
    private static let collectionWebViewConfiguration: WKWebViewConfiguration =
        MDictSchemeHandler.shared.makeConfiguration()
    private static let pagerWebViewConfiguration: WKWebViewConfiguration =
        MDictSchemeHandler.shared.makeConfiguration()

    func pageViewConfiguration(for kind: PageCellKind) -> PageView.Configuration {
        switch kind {
        case .pageCell: .regularCell(webViewConfig: Self.collectionWebViewConfiguration)
        case .pagerPageCell: .compactPager(webViewConfig: Self.pagerWebViewConfiguration)
        }
    }

    func pendingHTML(for page: PageItem, traitCollection: UITraitCollection) -> String {
        ArticleHTMLRenderer.renderPending(word: page.word, traitCollection: traitCollection)
    }

    /// ArticleHTMLRenderer takes no style sheet of the page's own, so `css`
    /// is not used.
    func loadedHTML(_ html: String, css: String?, for page: PageItem,
                    traitCollection: UITraitCollection) -> String {
        ArticleHTMLRenderer.renderArticle(html: html, dictId: page.dictId, traitCollection: traitCollection)
    }

    func notFoundHTML(for page: PageItem, traitCollection: UITraitCollection) -> String {
        ArticleHTMLRenderer.renderNotFound(word: page.word, dictName: page.dictName, traitCollection: traitCollection)
    }

    /// An mdict://<dictId>/ base URL makes the document's origin match its
    /// resources. `@font-face` fonts are a CORS-enabled fetch: served from
    /// mdict://<dictId>, they would be cross-origin to an about:blank
    /// document and WebKit would refuse to apply them. CSS and images are
    /// not CORS-restricted, so the base URL matters only for fonts. The URL
    /// is built by interpolation rather than
    /// `WebResourceSchemeHandler.baseURL(forSource:)`, which gives nil for
    /// an id that cannot be a URL host, so every dictionary keeps its fonts.
    func baseURL(for page: PageItem) -> URL? {
        URL(string: "\(MDictSchemeHandler.scheme)://\(page.dictId)/")
    }

    func statusOverlay(for page: PageItem) -> PageStatusOverlay {
        let status = ArticleStatusPlaceholder(page)
        return PageStatusOverlay(symbol: status.symbol, message: status.message)
    }
}

/// Bookmarks, lookup counts and per-dictionary dark enhancement. Calls only
/// the app's own wrappers on the stores, so this file needs no
/// `import PadReaderData`; a PadReaderData member would need that import.
struct OpenMDictPageAnnotations: PageAnnotations {

    func isBookmarked(_ entry: EntryReference) -> Bool {
        BookmarkService.shared.isBookmarked(word: entry.key, dictId: entry.sourceID)
    }

    /// nil while the Settings toggle is off, without reading the history,
    /// and nil for an article never looked up.
    func openCount(for entry: EntryReference) -> Int? {
        guard UserDefaults.shared.showLookupCount else { return nil }
        let count = LookupHistoryService.shared.totalLookupCount(word: entry.key, dictId: entry.sourceID)
        return count > 0 ? count : nil
    }

    /// Read from Core Data; nil when the dictionary's enhancement is off.
    func enhanceStrength(forSource sourceID: String) -> EnhanceDarkModeStrength? {
        guard let meta = DictMetadataService.shared.find(dictId: sourceID),
              meta.enhanceDarkMode else { return nil }
        return EnhanceDarkModeStrength(rawValue: meta.enhanceDarkModeStrength) ?? .standard
    }
}
