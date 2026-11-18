//
//  PageLoading.swift
//  PadReaderUI
//
//  Loads a page's HTML into a web view as UTF-8.
//
//  Why not `loadHTMLString(_:baseURL:)`. That call does not reliably honour
//  the page's own `<meta charset>` declaration on iOS: the bytes can be read
//  as Latin-1, which turns every non-ASCII character into two or three wrong
//  ones (a middle dot `·` shows up in the document as `Â·`). Text that looks
//  slightly off is the mild outcome; links whose target is spelled with such
//  characters stop resolving. Handing WebKit the bytes together with an
//  explicit encoding name leaves nothing to guess.
//
//  Why a base URL is always given. WebKit needs one to resolve the page's
//  relative references. A page that belongs to a content source is loaded
//  against that source's base URL (see
//  `WebResourceSchemeHandler.baseURL(forSource:)`); a page that has none is
//  loaded against `about:blank`, which gives it an opaque origin and
//  resolves nothing.
//

import Foundation
import WebKit

/// Exactly what `WKWebView.loadPage(html:baseURL:)` hands to the web view.
struct PageLoadRequest: Equatable, Sendable {
    /// The HTML encoded as UTF-8.
    let data: Data
    /// Always `text/html`.
    let mimeType: String
    /// Always `utf-8`.
    let characterEncodingName: String
    /// The caller's base URL, or `about:blank` when the caller gave none.
    let baseURL: URL

    init(html: String, baseURL: URL?) {
        self.data = html.data(using: .utf8) ?? Data()
        self.mimeType = "text/html"
        self.characterEncodingName = "utf-8"
        self.baseURL = baseURL ?? URL(string: "about:blank")!
    }
}

extension WKWebView {

    /// Starts loading `html` as the web view's page, decoded as UTF-8
    /// whatever the page itself declares.
    ///
    /// The string is encoded as UTF-8 and passed to
    /// `load(_:mimeType:characterEncodingName:baseURL:)` with the type
    /// `text/html` and the encoding name `utf-8`.
    ///
    /// - Parameters:
    ///   - html: The complete document.
    ///   - baseURL: What the page's relative references resolve against.
    ///     Used as given; `nil` loads the page against `about:blank`.
    public func loadPage(html: String, baseURL: URL?) {
        let request = PageLoadRequest(html: html, baseURL: baseURL)
        load(
            request.data,
            mimeType: request.mimeType,
            characterEncodingName: request.characterEncodingName,
            baseURL: request.baseURL
        )
    }
}
