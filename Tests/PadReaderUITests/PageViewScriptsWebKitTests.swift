import Testing
import Foundation
import WebKit
import PadReaderCore
@testable import PadReaderUI

/// Runs the page view's colour filter in a real web view over complete
/// documents: it recolours exactly the element the find script searches,
/// keeps its graphics and the find layer outside that element, paints the
/// `html` element with the tier's floor, and removes every trace again.
@MainActor
@Suite
struct PageViewScriptsWebKitTests {

    static let style = PageStyle(
        textColor: "rgba(1, 1, 1, 1.0)",
        secondaryTextColor: "rgba(2, 2, 2, 1.0)",
        linkColor: "rgba(3, 3, 3, 1.0)",
        separatorColor: "rgba(4, 4, 4, 1.0)",
        accentColor: "rgba(5, 5, 5, 1.0)",
        domIDs: .standard
    )

    static let attribute = PageViewScripts.rootAttribute(ids: .standard)

    /// A web view showing `source` rendered as a document searched from
    /// `rootSelector`, with the filter turned on at the standard tier.
    func filtered(_ source: String, rootSelector: String) async throws -> WKWebView {
        let markup = PageMarkup.document(rootSelector: rootSelector)
        let html = PageHTMLRenderer.page(source, as: markup, style: Self.style)
        let (webView, _) = try await PageHTMLRendererWebKitTests().loaded(html)
        try await run(webView, PageViewScripts.injectColorFilter(
            activating: .standard, markup: markup, ids: .standard, colorPreservingSelectors: [".flag"]
        ))
        return webView
    }

    /// Evaluates `script`, which may have no value.
    func run(_ webView: WKWebView, _ script: String) async throws {
        _ = try await webView.evaluateJavaScript(script + ";\n0")
    }

    func string(_ webView: WKWebView, _ expression: String) async throws -> String {
        try #require(try await webView.evaluateJavaScript(expression) as? String)
    }

    func int(_ webView: WKWebView, _ expression: String) async throws -> Int {
        try #require(try await webView.evaluateJavaScript(expression) as? Int)
    }

    func bool(_ webView: WKWebView, _ expression: String) async throws -> Bool {
        try #require(try await webView.evaluateJavaScript(expression) as? Bool)
    }

    func filter(_ webView: WKWebView, of element: String) async throws -> String {
        try await string(webView, "getComputedStyle(\(element)).filter")
    }

    var taggedCount: String { "document.querySelectorAll('[\(Self.attribute)]').length" }

    @Test("A document's root is recoloured, the page around it painted, and the rest left alone",
          .timeLimit(.minutes(1)))
    func sampleDocument() async throws {
        let webView = try await filtered(
            FakeReferenceDomain.samplePageDocument, rootSelector: FakeReferenceDomain.samplePageRootSelector
        )
        let main = "document.querySelector('main')"
        #expect(try await filter(webView, of: main).contains("url("))
        #expect(try await filter(webView, of: "document.body") == "none")
        #expect(try await string(webView, "getComputedStyle(document.documentElement).backgroundColor") == "rgb(28, 28, 28)")
        #expect(try await bool(webView,
            "document.getElementById('_padreader_filter_graphics').parentNode === document.documentElement"))
        #expect(try await int(webView, taggedCount) == 1)
        #expect(try await bool(webView, "\(main).hasAttribute('\(Self.attribute)')"))

        let hits = try await string(webView, "highlightKeyword('reply')")
        #expect(hits != "[]")
        #expect(try await bool(webView,
            "document.getElementById('_padreader_find').parentNode === document.documentElement"))
    }

    @Test("A body root, or an empty selector, recolours the body", .timeLimit(.minutes(1)), arguments: ["body", ""])
    func bodyRoot(selector: String) async throws {
        let webView = try await filtered("<html><body><p>bob</p></body></html>", rootSelector: selector)
        #expect(try await bool(webView, "document.body.hasAttribute('\(Self.attribute)')"))
        #expect(try await int(webView, taggedCount) == 1)
        #expect(try await filter(webView, of: "document.body").contains("url("))
    }

    @Test("Of nested matches only the outer element is recoloured", .timeLimit(.minutes(1)))
    func nestedMatches() async throws {
        let source = #"<html><body><div class="content" id="outer"><div class="content" id="inner">bob</div></div></body></html>"#
        let webView = try await filtered(source, rootSelector: ".content")
        #expect(try await int(webView, taggedCount) == 1)
        #expect(try await bool(webView, "document.getElementById('outer').hasAttribute('\(Self.attribute)')"))
        #expect(try await filter(webView, of: "document.getElementById('outer')").contains("url("))
        #expect(try await filter(webView, of: "document.getElementById('inner')") == "none")
    }

    @Test("A selector that matches nothing, or that the browser rejects, recolours the body",
          .timeLimit(.minutes(1)), arguments: ["article", "main["])
    func fallbackRoot(selector: String) async throws {
        let webView = try await filtered("<html><body><main><p>bob</p></main></body></html>", rootSelector: selector)
        #expect(try await bool(webView, "document.body.hasAttribute('\(Self.attribute)')"))
        #expect(try await int(webView, taggedCount) == 1)
        #expect(try await filter(webView, of: "document.body").contains("url("))
    }

    @Test("Removing the filter removes everything it added", .timeLimit(.minutes(1)))
    func removal() async throws {
        let markup = PageMarkup.document(rootSelector: FakeReferenceDomain.samplePageRootSelector)
        let webView = try await filtered(
            FakeReferenceDomain.samplePageDocument, rootSelector: FakeReferenceDomain.samplePageRootSelector
        )
        try await run(webView, PageViewScripts.removeColorFilter(markup: markup, ids: .standard))
        #expect(try await bool(webView, "document.documentElement.hasAttribute('data-enhance')") == false)
        #expect(try await bool(webView, "document.getElementById('_padreader_filter_style') === null"))
        #expect(try await bool(webView, "document.getElementById('_padreader_filter_graphics') === null"))
        #expect(try await int(webView, taggedCount) == 0)
        #expect(try await filter(webView, of: "document.querySelector('main')") == "none")
    }
}
