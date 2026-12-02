import Testing
import Foundation
import WebKit
@testable import PadReaderUI

/// Loads document-mode pages into a real web view, the way the page view
/// loads them, and checks that every added block works there: the find
/// script is defined and finds text, the page has exactly one viewport, and
/// the app's extra CSS comes after the styles in the document's head. The
/// string tests state where the renderer puts each block; these check that
/// the browser reads those places the same way.
@MainActor
@Suite
struct PageHTMLRendererWebKitTests {

    /// What the probe script reports about a loaded page.
    struct Probe: Decodable, Equatable {
        /// `typeof highlightKeyword`.
        var find: String
        /// The `content` of every viewport meta element.
        var viewports: [String]
        /// The index in `document.styleSheets` of the sheet with the find
        /// mark rule, of the one with the extra CSS, and of the document's
        /// own sheet holding `color:red` in its text or its address; -1 when
        /// absent.
        var marks: Int
        var extra: Int
        var own: Int
        /// How many matches `highlightKeyword('bob')` reports.
        var hits: Int
    }

    static let probeScript = """
        (function() {
            var sheets = Array.prototype.map.call(document.styleSheets, function(s) {
                return s.ownerNode ? s.ownerNode.textContent + ' ' + (s.ownerNode.getAttribute('href') || '') : '';
            });
            function sheet(text) {
                for (var i = 0; i < sheets.length; i++) if (sheets[i].indexOf(text) >= 0) return i;
                return -1;
            }
            var viewports = Array.prototype.filter.call(document.getElementsByTagName('meta'), function(m) {
                return (m.getAttribute('name') || '').toLowerCase() === 'viewport';
            }).map(function(m) { return m.getAttribute('content'); });
            var hits = typeof highlightKeyword === 'function' ? JSON.parse(highlightKeyword('bob')).length : 0;
            return JSON.stringify({
                find: typeof highlightKeyword, viewports: viewports,
                marks: sheet('mark.find-hl'), extra: sheet('hr.sep'), own: sheet('color:red'), hits: hits
            });
        })()
        """

    /// A web view that has finished loading `html` through the call the
    /// page view uses.
    func loaded(_ html: String) async throws -> (WKWebView, LoadObserver) {
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 480))
        let observer = LoadObserver()
        webView.navigationDelegate = observer
        webView.loadPage(html: html, baseURL: nil)
        try await observer.waitForLoad()
        return (webView, observer)
    }

    func probe(_ html: String) async throws -> Probe {
        let (webView, _) = try await loaded(html)
        let json = try await webView.evaluateJavaScript(Self.probeScript) as? String ?? ""
        return try JSONDecoder().decode(Probe.self, from: Data(json.utf8))
    }

    @Test("Every added block works in a real web view", .timeLimit(.minutes(1)), arguments: [
        // Documents without a head tag, with styles of their own.
        #"<!DOCTYPE html><html><style>p{color:red}</style><body><p>bob</p></body></html>"#,
        #"<!DOCTYPE html><style>p{color:red}</style><p>bob</p>"#,
        #"<html><link rel="stylesheet" href="data:text/css,p{}"><style>p{color:red}</style><body><p>bob</p></body>"#,
        // Styles after the closing head tag, which the parser moves into the head.
        #"<html><head><title>T</title></head><style>p{color:red}</style><body><p>bob</p></body></html>"#,
        #"<html><head><title>T</title></head>\#n<link rel="stylesheet" href="data:text/css,p{color:red}">\#n<body><p>bob</p></body></html>"#,
        // A stray quote in the head tag.
        #"<!DOCTYPE html><html><head lang="en""><style>p{color:red}</style></head><body><p>bob</p></body></html>"#,
        // Tags inside template content, noscript and other raw text.
        #"<html><head><template><meta charset="utf-8"></template><title>T</title><style>p{color:red}</style></head><body><p>bob</p></body></html>"#,
        #"<html><head><noscript><meta charset="utf-8"></noscript><title>T</title><style>p{color:red}</style></head><body><p>bob</p></body></html>"#,
        #"<html><head><noscript><style>.a{}</style></head></noscript><style>p{color:red}</style></head><body><p>bob</p></body></html>"#,
        #"<xmp><head></xmp><style>p{color:red}</style><p>bob</p>"#,
        #"<html><head><style>p{color:red}</style></head><body><iframe><head></iframe><p>bob</p></body></html>"#,
        #"<html><head><style>p{color:red}</style></head><body><noembed><head></noembed><p>bob</p></body></html>"#,
        #"<html><head><noframes></head></noframes><style>p{color:red}</style></head><body><p>bob</p></body></html>"#,
        #"<html><head><style>p{color:red}</style><plaintext></head><style>p{}</style></head>bob"#,
        // A closing script tag inside an escaped script does not end it.
        "<html><head><script><!--\nvar a = '<script>x</script>';\nvar h = '</head>';\n--></script><style>p{color:red}</style></head><body><p>bob</p></body></html>",
        // A bogus comment that holds a closing head tag.
        #"<html><head><![CDATA[ x </head> y ]]><style>p{color:red}</style></head><body><p>bob</p></body></html>"#,
        #"<html><head><?x </head> ?><style>p{color:red}</style></head><body><p>bob</p></body></html>"#,
        // A character encoding declaration with a stray quote, and one in the body.
        #"<html><head><meta charset=utf-8 data-by=O'Brien><style>p{color:red}</style></head><body><p>bob</p></body></html>"#,
        #"<html><style>p{color:red}</style><p>bob</p><meta charset="utf-8"><p>more</p></html>"#,
    ])
    func blocksWork(source: String) async throws {
        let html = PageHTMLRenderer.page(
            source, as: .document, style: PageHTMLRendererTests.style,
            styling: .init(extraCSS: PageHTMLRendererTests.extraCSS)
        )
        let result = try await probe(html)
        #expect(result.find == "function")
        #expect(result.viewports == ["width=device-width"])
        #expect(result.marks >= 0)
        #expect(result.own >= 0)
        #expect(result.extra > result.own)
        #expect(result.hits >= 1)
    }

    @Test("Find marks leave a document's text where it was, whatever its own rules for marks", .timeLimit(.minutes(1)))
    func marksKeepLayout() async throws {
        let source = """
            <html><head><style>
            mark { display: inline-block; padding: 0 20px; margin: 0 10px; border: 5px solid; font: bold 40px serif; }
            </style></head><body><p><span id="line" style="white-space: nowrap">a bob c</span></p></body></html>
            """
        let html = PageHTMLRenderer.page(source, as: .document, style: PageHTMLRendererTests.style)
        let (webView, _) = try await loaded(html)
        let width = "document.getElementById('line').getBoundingClientRect().width"
        let before = try await webView.evaluateJavaScript(width) as? Double
        let hits = try await webView.evaluateJavaScript("JSON.parse(highlightKeyword('bob')).length") as? Int
        let marks = try await webView.evaluateJavaScript("document.querySelectorAll('#line mark.find-hl').length") as? Int
        let after = try await webView.evaluateJavaScript(width) as? Double
        #expect(hits == 1)
        #expect(marks == 1)
        #expect(before != nil)
        #expect(after == before)
    }

    /// Where each highlight is, next to the mark it covers, in document
    /// coordinates.
    struct Placement: Decodable {
        var styleTop: Double
        var markTop: Double
        var rectTop: Double
    }

    @Test("Highlights sit on their text when the body is positioned", .timeLimit(.minutes(1)))
    func positionedBody() async throws {
        let source = """
            <html><head><style>body{position:relative;margin-top:40px}</style></head>\
            <body><p>a bob c</p><p>and bob again</p></body></html>
            """
        let html = PageHTMLRenderer.page(source, as: .document, style: PageHTMLRendererTests.style)
        let (webView, _) = try await loaded(html)
        let find = PageHTMLRenderer.jsEscaped(PageHTMLRendererTests.style.domIDs.find)
        let script = """
            (function() {
                highlightKeyword('bob');
                var marks = document.querySelectorAll('mark.find-hl');
                var layer = document.getElementById('\(find)');
                var highlights = Array.prototype.slice.call(layer.children, 1);
                return JSON.stringify(highlights.map(function(h, i) {
                    return {
                        styleTop: parseFloat(h.style.top),
                        markTop: marks[i].getBoundingClientRect().top + window.scrollY,
                        rectTop: h.getBoundingClientRect().top + window.scrollY
                    };
                }));
            })()
            """
        let json = try #require(try await webView.evaluateJavaScript(script) as? String)
        let placements = try JSONDecoder().decode([Placement].self, from: Data(json.utf8))
        #expect(placements.count == 2)
        for placement in placements {
            #expect(placement.markTop >= 40)
            #expect(placement.styleTop == placement.markTop)
            // Highlights have a -2px vertical margin.
            #expect(abs(placement.rectTop - (placement.markTop - 2)) <= 1)
        }
    }

    @Test("A viewport the browser does not read leaves the renderer's in place", .timeLimit(.minutes(1)), arguments: [
        #"<template><meta name="viewport" content="width=500"></template>"#,
        #"<noscript><meta name="viewport" content="width=500"></noscript>"#,
        #"<meta name="description" name="viewport" content="width=500">"#,
    ])
    func hiddenViewport(head: String) async throws {
        let source = "<html><head>\(head)</head><body><p>bob</p></body></html>"
        let result = try await probe(PageHTMLRenderer.page(source, as: .document, style: PageHTMLRendererTests.style))
        #expect(result.viewports == ["width=device-width"])
        #expect(result.find == "function")
    }

    @Test("A document's own viewport, however it is quoted, is the only one", .timeLimit(.minutes(1)), arguments: [
        #"<meta name="viewport" content="width=500"">"#,
        #"<meta name=viewport content=width=500 data-note=it's>"#,
    ])
    func ownViewport(head: String) async throws {
        let source = "<html><head>\(head)</head><body><p>bob</p></body></html>"
        let result = try await probe(PageHTMLRenderer.page(source, as: .document, style: PageHTMLRendererTests.style))
        #expect(result.viewports == ["width=500"])
        #expect(result.find == "function")
    }

    @Test("A selector the browser rejects, or one holding markup, falls back to the body",
          .timeLimit(.minutes(1)), arguments: ["[[", "main >", "#", #"[data-x="<!--<script>"]"#, "div</script>x"])
    func selectorFallback(selector: String) async throws {
        let source = "<html><head><style>p{color:red}</style></head><body><p>bob</p></body></html>"
        let html = PageHTMLRenderer.page(
            source, as: .document(rootSelector: selector), style: PageHTMLRendererTests.style,
            styling: .init(extraCSS: PageHTMLRendererTests.extraCSS)
        )
        let result = try await probe(html)
        #expect(result.find == "function")
        #expect(result.hits == 1)
        #expect(result.extra > result.own)
    }
}
