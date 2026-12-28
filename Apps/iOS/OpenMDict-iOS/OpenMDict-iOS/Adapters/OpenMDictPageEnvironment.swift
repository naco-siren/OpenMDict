//
//  OpenMDictPageEnvironment.swift
//  OpenMDict-iOS
//
//  What PadReaderUI's page grid, pager and their cells take from OpenMDict:
//  an article's bookmark, lookup count and dark enhancement and the changes
//  the user makes to them, its HTML from ArticleHTMLRenderer under an
//  mdict://<dictId>/ base URL, the page view of each collection, the
//  Handoff activity a dragged article carries, the persisted zoom, and
//  whether the app shows more than one window.
//

import Combine
import PadReaderCore
import PadReaderData
import PadReaderUI
import UIKit
import WebKit

struct OpenMDictPageEnvironment: PageEnvironment {

    var annotations: any PageAnnotations { OpenMDictPageAnnotations() }

    /// One configuration per collection, built when the first cell of that
    /// collection is configured and shared by every cell of it.
    private static let collectionWebViewConfiguration: WKWebViewConfiguration =
        MDictSchemeHandler.shared.makeConfiguration()
    private static let pagerWebViewConfiguration: WKWebViewConfiguration =
        MDictSchemeHandler.shared.makeConfiguration()

    func pageViewConfiguration(for kind: PageCollectionKind) -> PageView.Configuration {
        switch kind {
        case .grid: .regularCell(webViewConfig: Self.collectionWebViewConfiguration)
        case .pager: .compactPager(webViewConfig: Self.pagerWebViewConfiguration)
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

    /// The article's Handoff and Spotlight activity, which a new window
    /// opens. The dragging window's session goes under "sourceSessionId",
    /// which SceneDelegate passes on so that window closes the article.
    func activity(for page: PageItem, draggedFromSession sessionID: String?) -> NSUserActivity {
        let activity = page.userActivity
        if let sessionID {
            activity.userInfo?["sourceSessionId"] = sessionID
        }
        return activity
    }

    /// The persisted zoom of the matching layout: the pager is the compact
    /// layout's, the grid the regular one's.
    func initialZoomLevel(for kind: PageCollectionKind) -> Int {
        switch kind {
        case .grid: UserDefaults.shared.initialZoomLevel(compact: false)
        case .pager: UserDefaults.shared.initialZoomLevel(compact: true)
        }
    }

    var supportsMultipleWindows: Bool { UIApplication.shared.supportsMultipleScenes }
}

/// Bookmarks and their trophy counts, lookup counts and per-dictionary dark
/// enhancement, through the app's services. The change publishers are the
/// stores' `revision`, a PadReaderData member, hence that import.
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

    @discardableResult
    func toggleBookmark(_ entry: EntryReference) -> Bool {
        BookmarkService.shared.toggleBookmark(word: entry.key, dictId: entry.sourceID)
    }

    /// Bumps the trophy counters of the dictionary and of every group
    /// holding it.
    func didBookmark(_ entry: EntryReference) {
        BookmarkCountService.shared.incrementAll(dictId: entry.sourceID)
    }

    func setEnhanceStrength(_ strength: EnhanceDarkModeStrength?, forSource sourceID: String) {
        DictMetadataService.shared.updateEnhanceDarkModeStrength(dictId: sourceID, strength: strength)
    }

    /// `revision` publishes its value on subscription, which is not a change.
    var bookmarkChanges: AnyPublisher<Void, Never> {
        BookmarkService.shared.$revision.dropFirst().map { _ in }.eraseToAnyPublisher()
    }

    var openCountChanges: AnyPublisher<Void, Never> {
        LookupHistoryService.shared.$revision.dropFirst().map { _ in }.eraseToAnyPublisher()
    }

    var enhanceStrengthChanges: AnyPublisher<Void, Never> {
        DictMetadataService.shared.$revision.dropFirst().map { _ in }.eraseToAnyPublisher()
    }
}
