//
//  PageContentLoader.swift
//  PadReaderUI
//
//  Puts a page's content into a page view. Whoever shows a page loads it
//  through here, so each state of a page looks the same in every layout.
//

#if os(iOS)
import PadReaderCore
import UIKit

@MainActor
public enum PageContentLoader {

    /// Loads `page`'s content into `pageView` and sets the overlay over it.
    ///
    /// - A pending page shows the environment's pending document under the
    ///   loading overlay.
    /// - Loaded content is shown under `environment.baseURL(for:)`.
    /// - A page whose source has no entry under its key shows the
    ///   not-found document.
    /// - A page whose source is missing or could not be opened shows the
    ///   pending document under the environment's status overlay.
    ///
    /// The pending, not-found and status documents are shown under
    /// `about:blank`. Every document is loaded with the markup of the page
    /// view's configuration. Both overlays are titled with the page's title,
    /// or its key when it has none. `traitCollection` goes to the
    /// environment, so the documents' colours match the appearance the page
    /// is shown in.
    public static func load(_ page: PageItem, into pageView: PageView,
                            traitCollection: UITraitCollection,
                            environment: any PageEnvironment) {
        switch page.content {
        case .pending:
            pageView.loadHTMLContent(environment.pendingHTML(for: page, traitCollection: traitCollection))
            // The loading overlay is never put over another overlay, and a
            // status overlay may be up when a page waits again.
            pageView.removePendingOverlay()
            pageView.showPendingOverlay(title: overlayTitle(of: page), sourceTitle: page.sourceTitle)
        case .loaded(let html, let css):
            pageView.removePendingOverlay()
            let document = environment.loadedHTML(html, css: css, for: page, traitCollection: traitCollection)
            pageView.loadHTMLContent(document, baseURL: environment.baseURL(for: page))
        case .notFound:
            pageView.removePendingOverlay()
            pageView.loadHTMLContent(environment.notFoundHTML(for: page, traitCollection: traitCollection))
        case .unavailable, .loadFailed:
            let overlay = environment.statusOverlay(for: page)
            pageView.loadHTMLContent(environment.pendingHTML(for: page, traitCollection: traitCollection))
            pageView.showStatusOverlay(symbol: overlay.symbol, title: overlayTitle(of: page), message: overlay.message)
        }
    }

    /// The overlays name the entry being fetched, so they show its title or
    /// key without the "asked → " prefix of the header's display title.
    static func overlayTitle(of page: PageItem) -> String {
        page.title ?? page.entry.key
    }
}
#endif
