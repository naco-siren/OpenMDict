//
//  ArticleHTMLRenderer.swift
//  OpenMDict-iOS
//
//  Shared HTML rendering for article content
//  Used by the pages of both layouts, the Action Extension, the tutorial
//  and the coach screens
//
//  PadReaderUI's PageHTMLRenderer owns the page templates. This file
//  supplies what is OpenMDict's own: the DOM ids, the homograph separator
//  CSS, the resource rewrite and the localized status text.
//

import PadReaderUI
import UIKit

/// Generates styled HTML for article display in WKWebView
enum ArticleHTMLRenderer {

    /// User override CSS selects on these ids, so they keep their
    /// `_omdict_` names.
    static let domIDs = PageDOMIDs(
        content: "_omdict_content",
        find: "_omdict_find",
        filterGraphics: "_omdict_svg",
        filterStyle: "_omdict_invert"
    )

    // MARK: - Article Content

    /// Render dictionary article HTML with styling
    static func renderArticle(
        html: String,
        dictId: String,
        traitCollection: UITraitCollection
    ) -> String {
        PageHTMLRenderer.page(
            html,
            style: style(traitCollection),
            styling: articleStyling(dictId: dictId, traitCollection: traitCollection)
        )
    }

    // MARK: - Loading State

    /// Render loading/pending state HTML
    static func renderPending(
        word: String,
        traitCollection: UITraitCollection
    ) -> String {
        PageHTMLRenderer.pendingPage(query: word, style: style(traitCollection), strings: statusStrings)
    }

    // MARK: - Not Found State

    /// Render not found state HTML
    static func renderNotFound(
        word: String,
        dictName: String,
        traitCollection: UITraitCollection
    ) -> String {
        PageHTMLRenderer.notFoundPage(
            query: word,
            sourceName: dictName,
            style: style(traitCollection),
            strings: statusStrings
        )
    }

    // MARK: - Empty State

    /// Render empty state HTML (no article selected)
    static func renderEmpty(traitCollection: UITraitCollection) -> String {
        """
        <!DOCTYPE html>
        <html>
        <head>
            <meta name="viewport" content="width=device-width, initial-scale=1.0">
            <style>
                body {
                    font-family: -apple-system, system-ui;
                    display: flex;
                    flex-direction: column;
                    align-items: center;
                    justify-content: center;
                    height: 80vh;
                    margin: 0;
                    color: \(cssColor(.tertiaryLabel, traitCollection));
                    background: transparent;
                }
                .icon { font-size: 64px; margin-bottom: 16px; }
                p { font-size: 17px; color: \(cssColor(.secondaryLabel, traitCollection)); }
            </style>
        </head>
        <body>
            <div class="icon">📖</div>
            <p>\(L10n.Articles.selectWord)</p>
        </body>
        </html>
        """
    }

    // MARK: - Helpers

    /// Convert UIColor to CSS rgba string
    static func cssColor(_ uiColor: UIColor, _ traitCollection: UITraitCollection) -> String {
        PageStyle.cssColor(uiColor, in: traitCollection)
    }

    /// System colours resolved for `traitCollection`, with OpenMDict's ids.
    private static func style(_ traitCollection: UITraitCollection) -> PageStyle {
        PageStyle(traitCollection: traitCollection, domIDs: domIDs)
    }

    /// The resource rewrite and the separator CSS of one article page. The
    /// separator colour depends on the trait collection, so this is built
    /// per call.
    private static func articleStyling(dictId: String, traitCollection: UITraitCollection) -> PageBodyStyling {
        // Two-pass rewrite:
        //   1. `rewriteResourcePaths` — relative URLs / `file://` → mdict://
        //   2. `percentEncodeEntryLinks` — pre-encode non-ASCII inside
        //      `entry://word#frag` so WebKit doesn't double-encode them
        //      when constructing the URL request (middle-dot bug).
        let transform: @Sendable (String) -> String = { html in
            let rewrittenHTML = HTMLResourceRewriter.rewriteResourcePaths(in: html, dictId: dictId)
            return HTMLResourceRewriter.percentEncodeEntryLinks(in: rewrittenHTML)
        }
        // Indented as a rule inside the page's <style> block; the trailing
        // empty line ends the block with a line break.
        let separatorCSS = """
                /* Between the articles of a word that has several records
                   (homographs, case variants) — MDictReader.homographSeparator.
                   Only app-owned class names here: rules for generic names
                   (.pos, .def, …) would restyle every dictionary's own markup. */
                hr.omdict-homograph-separator {
                    border: none;
                    border-top: 1px solid \(cssColor(.separator, traitCollection));
                    margin: 16px 0;
                }

        """
        return PageBodyStyling(transform: transform, extraCSS: separatorCSS)
    }

    /// Localized status text; the renderer passes the word and the
    /// dictionary name in already escaped.
    private static let statusStrings = PageStatusStrings(
        loading: { L10n.Articles.loadingWord($0) },
        notFoundTitle: { L10n.Articles.notFoundTitle($0) },
        notFoundMessage: { L10n.Articles.notFoundSubtitle(dictName: $0) },
        notFoundSymbol: "🔍"
    )
}
