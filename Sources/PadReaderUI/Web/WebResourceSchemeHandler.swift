//
//  WebResourceSchemeHandler.swift
//  PadReaderUI
//
//  Serves the files of content sources to `WKWebView` through a custom URL
//  scheme:
//
//      <scheme>://<source id>/<path inside the source>
//
//  Giving every source its own host makes each one a separate web origin,
//  so relative links, `@font-face`, `fetch` and `localStorage` behave as
//  they would for a site, and one source cannot read another's storage.
//
//  The handler knows nothing about where the bytes come from. A
//  `WebResourceProvider` supplied by the app resolves a (source, path) pair
//  to data — from a container file, a directory, a cache, or anything else.
//

import Foundation
import WebKit
import PadReaderCore

/// One file to hand to the web view.
public struct WebResourceResponse: Sendable {
    public var data: Data
    /// `nil` derives the type from the requested path's extension. May carry
    /// a charset parameter (`text/html; charset=shift_jis`); text without
    /// one is declared as UTF-8.
    public var mimeType: String?

    public init(data: Data, mimeType: String? = nil) {
        self.data = data
        self.mimeType = mimeType
    }
}

/// Resolves the files a web view requests from a content source.
@MainActor
public protocol WebResourceProvider: AnyObject {
    /// - Parameters:
    ///   - sourceID: The URL's host: which content source is being read.
    ///   - path: The percent-decoded path inside the source, without a
    ///     leading slash (e.g. `css/style.css`). It never has a `..`
    ///     component: the handler refuses such requests itself.
    /// - Returns: `nil` when the source has no such file.
    func resource(sourceID: String, path: String) -> WebResourceResponse?
}

public final class WebResourceSchemeHandler: NSObject, WKURLSchemeHandler {

    public let scheme: String
    private let provider: any WebResourceProvider

    /// - Parameters:
    ///   - scheme: The custom scheme this handler is registered for. Register
    ///     it with `WKWebViewConfiguration.setURLSchemeHandler(_:forURLScheme:)`
    ///     under the same name.
    ///   - provider: Retained for the lifetime of the handler.
    public init(scheme: String, provider: any WebResourceProvider) {
        self.scheme = scheme
        self.provider = provider
        super.init()
    }

    /// The URL to load a source's page against, so that the page's relative
    /// references resolve to this handler: `<scheme>://<source id>/`.
    public func baseURL(forSource sourceID: String) -> URL? {
        Self.baseURL(scheme: scheme, sourceID: sourceID)
    }

    /// `nil` when `sourceID` cannot be a URL host as it is — it is empty, or
    /// has characters a host cannot carry unchanged (spaces, `/`, `@`, `?`,
    /// non-ASCII letters, …). Such an id would otherwise be read back as a
    /// different source, or as part of the path.
    public nonisolated static func baseURL(scheme: String, sourceID: String) -> URL? {
        guard !sourceID.isEmpty,
              let url = URL(string: "\(scheme)://\(sourceID)/"),
              url.host == sourceID, url.path == "/",
              url.user == nil, url.port == nil, url.query == nil, url.fragment == nil
        else { return nil }
        return url
    }

    // MARK: - WKURLSchemeHandler

    public func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url,
              url.scheme?.lowercased() == scheme.lowercased(),
              let sourceID = url.host, !sourceID.isEmpty else {
            urlSchemeTask.didFailWithError(URLError(.badURL))
            return
        }

        // "/css/style.css" → "css/style.css"
        let path = String(url.path.drop(while: { $0 == "/" }))

        // A provider typically turns the path into a file location, so it
        // must not be able to climb out of the source. WebKit resolves plain
        // "../" itself, but "..%2F" reaches us as one opaque segment and only
        // becomes "../" once the path is percent-decoded — which it now is.
        guard !Self.containsParentDirectoryComponent(path) else {
            urlSchemeTask.didFailWithError(URLError(.badURL))
            return
        }

        guard let resource = provider.resource(sourceID: sourceID, path: path) else {
            urlSchemeTask.didFailWithError(URLError(.fileDoesNotExist))
            return
        }

        let (mimeType, charset) = Self.splitContentType(resource.mimeType ?? MIMEType.forPath(path))
        let response = URLResponse(
            url: url,
            mimeType: mimeType,
            expectedContentLength: resource.data.count,
            textEncodingName: charset ?? (MIMEType.isText(mimeType) ? "utf-8" : nil)
        )

        urlSchemeTask.didReceive(response)
        urlSchemeTask.didReceive(resource.data)
        urlSchemeTask.didFinish()
    }

    /// Splits `text/html; charset=shift_jis` into the bare type and the
    /// charset, if one is given.
    nonisolated static func splitContentType(_ contentType: String) -> (mimeType: String, charset: String?) {
        let parts = contentType.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let mimeType = parts.first, !mimeType.isEmpty else { return (contentType, nil) }
        let charset = parts.dropFirst().lazy
            .first { $0.lowercased().hasPrefix("charset=") }
            .map { String($0.dropFirst("charset=".count)).trimmingCharacters(in: CharacterSet(charactersIn: "\"' ")) }
        return (mimeType, charset?.isEmpty == false ? charset : nil)
    }

    /// Whether a decoded path has a ".." component. Dots inside a name
    /// ("a..b.png", "...hidden") are not components and do not count.
    nonisolated static func containsParentDirectoryComponent(_ path: String) -> Bool {
        path.split(separator: "/", omittingEmptySubsequences: true).contains("..")
    }

    public func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {
        // Nothing to cancel: every request completes synchronously in `start`.
    }
}
