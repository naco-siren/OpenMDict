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

    // MARK: - Find marks

    /// What one search reports about the page it searched.
    struct Search: Decodable, Equatable {
        /// How many matches the search reports.
        var hits: Int
        /// The text of every find mark in the page, in document order.
        var marks: [String]
        /// Whether the page holds the find layer.
        var layer: Bool
        /// How many highlights the find layer holds, not counting the dim
        /// overlay.
        var highlights: Int
        /// Whether the searched element's text is the same as before.
        var textKept: Bool
        /// How many `b` elements the searched element holds.
        var bold: Int
    }

    /// The expression for the element the find script searches: the
    /// content element in fragment mode, the body otherwise.
    static var searchedElement: String {
        let content = PageHTMLRenderer.jsEscaped(PageHTMLRendererTests.style.domIDs.content)
        return "(document.getElementById('\(content)') || document.body)"
    }

    static func jsString(_ text: String) throws -> String {
        String(decoding: try JSONEncoder().encode(text), as: UTF8.self)
    }

    /// Loads `source` in `mode` and searches it for `keyword`.
    func search(_ keyword: String, in source: String, as mode: PageMarkup = .fragment) async throws -> Search {
        let html = PageHTMLRenderer.page(source, as: mode, style: PageHTMLRendererTests.style)
        let (webView, _) = try await loaded(html)
        let find = PageHTMLRenderer.jsEscaped(PageHTMLRendererTests.style.domIDs.find)
        let script = """
            (function() {
                var content = \(Self.searchedElement);
                var before = content.textContent;
                var hits = JSON.parse(highlightKeyword(\(try Self.jsString(keyword)))).length;
                var layer = document.getElementById('\(find)');
                return JSON.stringify({
                    hits: hits,
                    marks: Array.prototype.map.call(document.querySelectorAll('mark.find-hl'), function(m) {
                        return m.textContent;
                    }),
                    layer: layer !== null,
                    highlights: layer ? layer.children.length - 1 : 0,
                    textKept: content.textContent === before,
                    bold: content.getElementsByTagName('b').length
                });
            })()
            """
        let json = try #require(try await webView.evaluateJavaScript(script) as? String)
        return try JSONDecoder().decode(Search.self, from: Data(json.utf8))
    }

    @Test("Text that reads like markup is matched as text", .timeLimit(.minutes(1)), arguments: [
        ("bob", "bob"),
        ("<b>", "<b>"),
    ])
    func markupLikeText(keyword: String, marked: String) async throws {
        let result = try await search(keyword, in: "<p>a &lt;b&gt;bob&lt;/b&gt; c</p>")
        #expect(result.hits == 1)
        #expect(result.marks == [marked])
        #expect(result.highlights == 1)
        #expect(result.bold == 0)
        #expect(result.textKept)
    }

    @Test("Matches ignore case and keep the text's own case", .timeLimit(.minutes(1)))
    func caseKept() async throws {
        let result = try await search("bob", in: "<p>Bob bob BOB</p>")
        #expect(result.hits == 3)
        #expect(result.marks == ["Bob", "bob", "BOB"])
        #expect(result.textKept)
    }

    @Test("Characters that are special in a regular expression match literally", .timeLimit(.minutes(1)), arguments: [
        ("a.b", "<p>a.b axb aab</p>"),
        ("b+", "<p>b+ bb b</p>"),
        ("(b)", "<p>(b) b</p>"),
        ("[b]", "<p>[b] b</p>"),
        ("^b$", "<p>^b$ b</p>"),
        (#"a\b"#, #"<p>a\b ab</p>"#),
    ])
    // The keyword reaches the find script as a JSON string literal, so this
    // covers the script alone, not the escaping of the page view's call.
    func literalKeyword(keyword: String, source: String) async throws {
        let result = try await search(keyword, in: source)
        #expect(result.hits == 1)
        #expect(result.marks == [keyword])
        #expect(result.textKept)
    }

    /// What a search leaves in an SVG: its text, the colour its own style
    /// sheet gives a shape, and the box of its text.
    private struct SVGSearch: Decodable {
        var hits: Int
        var marks: Int
        var layer: Bool
        var fillBefore: String
        var fillDuring: String
        var widthBefore: Double
        var widthDuring: Double
        var widthAfter: Double
    }

    @Test("Text inside an SVG is not searched, so its style sheet and its text stay as drawn",
          .timeLimit(.minutes(1)), arguments: ["bob", "here"])
    func svgNotSearched(keyword: String) async throws {
        let source = #"<svg width="300" height="60"><style>.bob { fill: rgb(255, 0, 0); }</style>"#
            + #"<rect id="r" class="bob" width="10" height="10"/><text id="t" y="40">bob here</text></svg><p>x</p>"#
        let html = PageHTMLRenderer.page(source, style: PageHTMLRendererTests.style)
        let (webView, _) = try await loaded(html)
        let find = PageHTMLRenderer.jsEscaped(PageHTMLRendererTests.style.domIDs.find)
        let script = """
            (function() {
                var r = document.getElementById('r');
                var t = document.getElementById('t');
                var fillBefore = getComputedStyle(r).fill;
                var widthBefore = t.getBBox().width;
                var hits = JSON.parse(highlightKeyword(\(try Self.jsString(keyword)))).length;
                var result = {
                    hits: hits,
                    marks: document.querySelectorAll('mark.find-hl').length,
                    layer: document.getElementById('\(find)') !== null,
                    fillBefore: fillBefore,
                    fillDuring: getComputedStyle(r).fill,
                    widthBefore: widthBefore,
                    widthDuring: t.getBBox().width
                };
                highlightKeyword('');
                result.widthAfter = t.getBBox().width;
                return JSON.stringify(result);
            })()
            """
        let json = try #require(try await webView.evaluateJavaScript(script) as? String)
        let result = try JSONDecoder().decode(SVGSearch.self, from: Data(json.utf8))
        #expect(result.hits == 0)
        #expect(result.marks == 0)
        #expect(!result.layer)
        #expect(result.fillBefore == "rgb(255, 0, 0)")
        #expect(result.fillDuring == result.fillBefore)
        #expect(result.widthBefore > 0)
        #expect(result.widthDuring == result.widthBefore)
        #expect(result.widthAfter == result.widthBefore)
    }

    @Test("Text an SVG foreignObject holds is searched like any HTML text", .timeLimit(.minutes(1)), arguments: [
        (#"<svg width="300" height="60"><foreignObject width="300" height="60">bob bare here</foreignObject></svg>"#, 1),
        (#"<svg width="300" height="60"><foreignObject width="300" height="60">bob <b>bob</b> here</foreignObject></svg>"#, 2),
    ])
    func foreignObjectSearched(source: String, hits: Int) async throws {
        let result = try await search("bob", in: source)
        #expect(result.hits == hits)
        #expect(result.highlights == hits)
        #expect(result.textKept)
    }

    @Test("Text in elements that hold code, form values or undrawn text is not searched",
          .timeLimit(.minutes(1)), arguments: [
        ("<html><head></head><body><noscript>bob</noscript><p>x</p></body></html>", PageMarkup.document),
        ("<textarea>bob</textarea><p>x</p>", PageMarkup.fragment),
        ("<title>bob</title><p>x</p>", PageMarkup.fragment),
        ("<select><option>bob</option></select><p>x</p>", PageMarkup.fragment),
    ])
    func skippedElements(source: String, mode: PageMarkup) async throws {
        let result = try await search("bob", in: source, as: mode)
        #expect(result.hits == 0)
        #expect(result.marks.isEmpty)
        #expect(!result.layer)
    }

    @Test("A match that is not drawn gets no highlight", .timeLimit(.minutes(1)))
    func hiddenMatch() async throws {
        let result = try await search("bob", in: #"<span style="display:none">bob</span><p>bob</p>"#)
        #expect(result.hits == 1)
        #expect(result.highlights == 1)
    }

    @Test("Only undrawn matches give no result, no layer and no dim overlay", .timeLimit(.minutes(1)))
    func onlyHiddenMatches() async throws {
        let html = PageHTMLRenderer.page(
            #"<span style="display:none">bob</span><p>x</p>"#, style: PageHTMLRendererTests.style
        )
        let (webView, _) = try await loaded(html)
        let find = PageHTMLRenderer.jsEscaped(PageHTMLRendererTests.style.domIDs.find)
        let result = try await webView.evaluateJavaScript("highlightKeyword('bob')") as? String
        let layers = try await webView.evaluateJavaScript("document.querySelectorAll('#\(find)').length") as? Int
        #expect(result == "[]")
        #expect(layers == 0)
    }

    @Test("Clearing the search restores the searched element's markup", .timeLimit(.minutes(1)))
    func markupRestored() async throws {
        let source = "<p>Bob <i>bob</i> c bob</p><p>&lt;b&gt;bob&lt;/b&gt;</p><ul><li>bobbob</li></ul>"
        let html = PageHTMLRenderer.page(source, style: PageHTMLRendererTests.style)
        let (webView, _) = try await loaded(html)
        let markup = "\(Self.searchedElement).innerHTML"
        let before = try await webView.evaluateJavaScript(markup) as? String
        let hits = try await webView.evaluateJavaScript("JSON.parse(highlightKeyword('bob')).length") as? Int
        let cleared = try await webView.evaluateJavaScript("highlightKeyword('')") as? String
        let after = try await webView.evaluateJavaScript(markup) as? String
        #expect(hits == 6)
        #expect(cleared == "[]")
        #expect(before != nil)
        #expect(after == before)
    }

    /// Where a highlight is, next to the mark it covers, in document
    /// coordinates.
    struct Position: Decodable {
        var styleLeft: Double
        var styleTop: Double
        var markLeft: Double
        var markTop: Double
        var rectLeft: Double
        var rectTop: Double
    }

    @Test("Highlights sit on the text they mark", .timeLimit(.minutes(1)))
    func highlightPositions() async throws {
        let source = """
            <div style="height:600px"></div><p>a bob c</p>\
            <p style="margin-left:30px">and bob again, bob</p><div style="height:600px"></div>
            """
        let html = PageHTMLRenderer.page(source, style: PageHTMLRendererTests.style)
        let (webView, _) = try await loaded(html)
        let find = PageHTMLRenderer.jsEscaped(PageHTMLRendererTests.style.domIDs.find)
        let script = """
            (function() {
                window.scrollTo(0, 300);
                highlightKeyword('bob');
                var marks = document.querySelectorAll('mark.find-hl');
                var layer = document.getElementById('\(find)');
                var highlights = Array.prototype.slice.call(layer.children, 1);
                return JSON.stringify(highlights.map(function(h, i) {
                    var m = marks[i].getBoundingClientRect();
                    var r = h.getBoundingClientRect();
                    return {
                        styleLeft: parseFloat(h.style.left), styleTop: parseFloat(h.style.top),
                        markLeft: m.left + window.scrollX, markTop: m.top + window.scrollY,
                        rectLeft: r.left + window.scrollX, rectTop: r.top + window.scrollY
                    };
                }));
            })()
            """
        let json = try #require(try await webView.evaluateJavaScript(script) as? String)
        let positions = try JSONDecoder().decode([Position].self, from: Data(json.utf8))
        #expect(positions.count == 3)
        for position in positions {
            // The style serializes lengths to six decimal places.
            #expect(abs(position.styleLeft - position.markLeft) < 0.001)
            #expect(abs(position.styleTop - position.markTop) < 0.001)
            #expect(abs(position.rectLeft - position.markLeft) <= 1)
            // Highlights have a -2px vertical margin.
            #expect(abs(position.rectTop - (position.markTop - 2)) <= 1)
        }
    }

    @Test("A highlight has the font of the text it marks, whatever the page's rules for spans",
          .timeLimit(.minutes(1)))
    func highlightFont() async throws {
        let source = "<style>span{font-size:200%}</style><p id=\"para\">a bob c</p>"
        let html = PageHTMLRenderer.page(source, style: PageHTMLRendererTests.style)
        let (webView, _) = try await loaded(html)
        let find = PageHTMLRenderer.jsEscaped(PageHTMLRendererTests.style.domIDs.find)
        let script = """
            (function() {
                highlightKeyword('bob');
                var highlight = document.getElementById('\(find)').children[1];
                var paragraph = document.getElementById('para');
                return JSON.stringify([
                    getComputedStyle(highlight).fontSize, getComputedStyle(paragraph).fontSize
                ]);
            })()
            """
        let json = try #require(try await webView.evaluateJavaScript(script) as? String)
        let sizes = try JSONDecoder().decode([String].self, from: Data(json.utf8))
        #expect(sizes.count == 2)
        #expect(sizes.first == sizes.last)
    }
}
