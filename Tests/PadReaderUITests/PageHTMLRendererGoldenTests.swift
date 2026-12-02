import Testing
import Foundation
@testable import PadReaderUI

/// Compares whole rendered pages with pages written out in full.
///
/// Apps keep user CSS and scripts that depend on the exact markup, so every
/// character of the output counts. The expected pages are raw string
/// literals in their emitted form, independent of the escapes in the
/// renderer's source: a change to any byte of the output fails here.
@Suite
struct PageHTMLRendererGoldenTests {

    static let style = PageStyle(
        textColor: "rgba(11, 12, 13, 1.0)",
        secondaryTextColor: "rgba(21, 22, 23, 0.6)",
        linkColor: "rgba(31, 32, 33, 1.0)",
        separatorColor: "rgba(41, 42, 43, 0.29)",
        accentColor: "rgba(51, 52, 53, 1.0)",
        fontFamily: "Golden Serif, serif",
        fontSize: "17px",
        lineHeight: "1.6",
        margin: "9px",
        viewport: "width=device-width, initial-scale=1.5",
        domIDs: PageDOMIDs(
            content: "golden-content",
            find: "golden-find",
            filterGraphics: "golden-graphics",
            filterStyle: "golden-filter"
        )
    )

    /// App CSS in the shape apps pass it: indented as a style rule, ending
    /// with a line break.
    static let extraCSS = """
            /* A rule between entries, supplied by the app. */
            hr.golden-rule {
                border: none;
                border-top: 1px solid rgba(41, 42, 43, 0.29);
                margin: 16px 0;
            }

    """

    /// The style element of a page made from a fragment with `style` and
    /// `extraCSS`: the base rules, the app's CSS and the find-mark rule.
    ///
    /// The blank line after the image rule holds eight spaces, written as
    /// an interpolation so that trimming trailing whitespace cannot remove
    /// them.
    static func fragmentStyle(rootComment: String) -> String {
        #"""
            <style>
                body {
                    font-family: Golden Serif, serif;
                    font-size: 17px;
                    line-height: 1.6;
                    margin: 9px;
                    padding: 0;
                    color: rgba(11, 12, 13, 1.0);
                    background: transparent;
                }
                a { color: rgba(31, 32, 33, 1.0); text-decoration: none; }
                /* A rule between entries, supplied by the app. */
                hr.golden-rule {
                    border: none;
                    border-top: 1px solid rgba(41, 42, 43, 0.29);
                    margin: 16px 0;
                }
                img { max-width: 100%; height: auto; }
        \#("        ")
                /* Invisible positioning marks inside \#(rootComment) */
                mark.find-hl { background: transparent; color: inherit; }
            </style>
        """#
    }

    /// The find script with `style`'s ids. Only its root lookup and the
    /// parent of its highlight layer depend on the markup mode.
    static func findScript(rootLookup: String, layerParent: String) -> String {
        #"""
            <script>
            function highlightKeyword(keyword) {
                var content = \#(rootLookup);
                if (!content) content = document.body;

                // 1. Remove old invisible marks from content
                content.querySelectorAll('mark.find-hl').forEach(function(m) {
                    m.replaceWith(document.createTextNode(m.textContent));
                });
                content.normalize();

                // 2. Remove old find layer
                var oldFind = document.getElementById('golden-find');
                if (oldFind) oldFind.remove();

                if (!keyword || keyword.length < 1) return '[]';

                // 3. Find matches in content, wrap in invisible marks
                var escaped = keyword.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
                var regex = new RegExp(escaped, 'gi');
                // Code, form control values, text that is never drawn and text outside HTML
                // elements (SVG, MathML) are not page text; an SVG foreignObject holds HTML text.
                var skipped = { STYLE: true, SCRIPT: true, NOSCRIPT: true, TEXTAREA: true, TITLE: true, TEMPLATE: true, OPTION: true };
                var walker = document.createTreeWalker(content, NodeFilter.SHOW_TEXT, {
                    acceptNode: function(n) {
                        var parent = n.parentNode;
                        var html = parent && (parent.namespaceURI === 'http://www.w3.org/1999/xhtml'
                            || (parent.namespaceURI === 'http://www.w3.org/2000/svg' && parent.localName === 'foreignObject'));
                        if (!html) return NodeFilter.FILTER_REJECT;
                        return skipped[parent.nodeName] === true ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT;
                    }
                });
                var nodes = [];
                while (walker.nextNode()) nodes.push(walker.currentNode);

                // Marks are made from the text nodes themselves, so text that reads like markup stays text.
                nodes.forEach(function(node) {
                    var hits = [];
                    var match;
                    regex.lastIndex = 0;
                    while ((match = regex.exec(node.nodeValue)) !== null) hits.push([match.index, match[0].length]);
                    // Last hit first, so the offsets of earlier hits stay valid.
                    for (var i = hits.length - 1; i >= 0; i--) {
                        var hit = node.splitText(hits[i][0]);
                        hit.splitText(hits[i][1]);
                        var mark = document.createElement('mark');
                        mark.className = 'find-hl';
                        hit.parentNode.replaceChild(mark, hit);
                        mark.appendChild(hit);
                    }
                });

                // Marks in content that is not drawn have no boxes to highlight.
                var marks = Array.prototype.filter.call(content.querySelectorAll('mark.find-hl'), function(m) {
                    return m.getClientRects().length > 0;
                });
                if (marks.length === 0) return '[]';

                // 4. Create find layer (outside content — NOT filtered)
                var findLayer = document.createElement('div');
                findLayer.id = 'golden-find';
                findLayer.style.cssText = 'position:absolute;top:0;left:0;width:100%;height:0;overflow:visible;pointer-events:none;z-index:9999';
                \#(layerParent).appendChild(findLayer);

                // 5. Dim overlay
                var dim = document.createElement('div');
                dim.textContent = '\u200B';  // zero-width space defeats content CSS such as "div:empty { display:none }"
                dim.style.cssText = 'position:fixed;top:0;left:0;right:0;bottom:0;background:rgba(0,0,0,0.3);font-size:0';
                findLayer.appendChild(dim);

                // 6. Positioned highlight spans with copied font
                var rects = [];
                marks.forEach(function(m) {
                    var r = m.getBoundingClientRect();
                    var cs = window.getComputedStyle(m);
                    var x = r.left + window.scrollX;
                    var y = r.top + window.scrollY;

                    var hl = document.createElement('span');
                    hl.textContent = m.textContent;
                    hl.style.cssText = 'position:absolute;background:#ffeb3b;color:#000;'
                        + 'white-space:pre;border-radius:3px;padding:0 2px;margin:-2px 0;'
                        + 'left:' + x + 'px;top:' + y + 'px;'
                        + 'font:' + cs.font + ';'
                        + 'line-height:' + cs.lineHeight + ';'
                        + 'letter-spacing:' + cs.letterSpacing + ';';
                    findLayer.appendChild(hl);

                    rects.push({x:x, y:y, w:r.width, h:r.height});
                });

                return JSON.stringify(rects);
            }
            </script>
        """#
    }

    static func count(_ needle: String, in text: String, caseInsensitive: Bool = false) -> Int {
        var count = 0
        var searchRange = text.startIndex..<text.endIndex
        let options: String.CompareOptions = caseInsensitive ? [.caseInsensitive] : []
        while let found = text.range(of: needle, options: options, range: searchRange) {
            count += 1
            searchRange = found.upperBound..<text.endIndex
        }
        return count
    }

    // MARK: Entry pages

    @Test("A fragment renders as the complete page, byte for byte")
    func fragmentGolden() {
        let fragment = #"<p class="x">A <a href="1931/01/02-reply.txt#p2">reply</a> &amp; <img src="scans/folio-1.png"></p>"#
        let html = PageHTMLRenderer.page(
            fragment,
            style: Self.style,
            styling: PageBodyStyling(extraCSS: Self.extraCSS)
        )
        let style = Self.fragmentStyle(rootComment: "#golden-content")
        let script = Self.findScript(
            rootLookup: "document.getElementById('golden-content')",
            layerParent: "document.body"
        )
        let expected = #"""
        <!DOCTYPE html>
        <html>
        <head>
            <meta name="viewport" content="width=device-width, initial-scale=1.5">
        \#(style)
        \#(script)
        </head>
        <body><div id="golden-content"><p class="x">A <a href="1931/01/02-reply.txt#p2">reply</a> &amp; <img src="scans/folio-1.png"></p></div></body>
        </html>
        """#
        #expect(html == expected)
    }

    @Test("A complete document keeps its own markup and gains the head blocks once, byte for byte")
    func documentGolden() {
        let source = FakeReferenceDomain.samplePageDocument
        let html = PageHTMLRenderer.page(
            source,
            as: .document(rootSelector: FakeReferenceDomain.samplePageRootSelector),
            style: Self.style,
            styling: PageBodyStyling(transform: FakeReferenceDomain.archiveAddresses, extraCSS: Self.extraCSS)
        )
        let script = Self.findScript(
            rootLookup: #"(function() { try { return document.querySelector('main[data-part=\'text\']'); } catch (e) { return null; } })()"#,
            layerParent: "document.documentElement"
        )
        let expected = #"""
        <!DOCTYPE html>
        <html lang="en">
        <head data-box="box-letters">
        <meta charset="utf-8">
            <meta name="viewport" content="width=device-width, initial-scale=1.5">
            <style>
                /* Invisible positioning marks inside main[data-part='text'] */
                mark.find-hl { display: inline; padding: 0; margin: 0; border: 0; font: inherit; background: transparent; color: inherit; }
            </style>
        \#(script)
        <title>From the Harbour Office</title>
        <style>.paper p { margin: 0; }</style>
        </head>
            <style>
                /* A rule between entries, supplied by the app. */
                hr.golden-rule {
                    border: none;
                    border-top: 1px solid rgba(41, 42, 43, 0.29);
                    margin: 16px 0;
                }
            </style>
        <body class="paper">
        <header><h1>From the Harbour Office</h1></header>
        <main data-part='text'>
        <p>The papers for <a href="1931/01/02-reply.txt#p2">the reply</a> arrived.</p>
        <img src="archive://box-letters/scans/folio-1.png" alt="Folio 1">
        </main>
        </body>
        </html>
        """#
        #expect(html == expected)

        // The properties the golden pins, stated on their own so a failure
        // names the one that broke.
        #expect(Self.count("<!doctype", in: html, caseInsensitive: true) == 1)
        #expect(Self.count("</head>", in: html, caseInsensitive: true) == 1)
        #expect(Self.count("mark.find-hl {", in: html) == 1)
        #expect(Self.count("function highlightKeyword", in: html) == 1)
        #expect(Self.count("hr.golden-rule {", in: html) == 1)
        #expect(!html.contains("golden-content"))
        #expect(!html.contains("Golden Serif"))
        #expect(!html.contains("img { max-width"))
        #expect(String(decoding: html.utf8.prefix(1024), as: UTF8.self).contains(#"<meta charset="utf-8">"#))
        if let script = html.range(of: "</script>"), let title = html.range(of: "<title>") {
            #expect(script.upperBound <= title.lowerBound)
        } else {
            Issue.record("The page lacks the find script or the document's title")
        }
        let transformed = FakeReferenceDomain.archiveAddresses(source)
        if let ours = html.range(of: "<body"), let theirs = transformed.range(of: "<body") {
            #expect(html[ours.lowerBound...] == transformed[theirs.lowerBound...])
        } else {
            Issue.record("The page or the document lacks a body")
        }
    }

    // MARK: Status pages

    @Test("The pending page renders byte for byte")
    func pendingGolden() {
        let html = PageHTMLRenderer.pendingPage(query: #"harbour <office> & "reply""#, style: Self.style)
        let expected = #"""
        <!DOCTYPE html>
        <html>
        <head>
            <meta name="viewport" content="width=device-width, initial-scale=1.0">
            <style>
                body {
                    font-family: Golden Serif, serif;
                    display: flex;
                    flex-direction: column;
                    align-items: center;
                    justify-content: center;
                    height: 80vh;
                    margin: 0;
                    color: rgba(21, 22, 23, 0.6);
                    background: transparent;
                }
                .spinner {
                    width: 24px;
                    height: 24px;
                    border: 3px solid rgba(41, 42, 43, 0.29);
                    border-top-color: rgba(51, 52, 53, 1.0);
                    border-radius: 50%;
                    animation: spin 1s linear infinite;
                }
                @keyframes spin { to { transform: rotate(360deg); } }
                p { margin-top: 16px; font-size: 15px; }
            </style>
        </head>
        <body>
            <div class="spinner"></div>
            <p>Loading “harbour &lt;office&gt; &amp; &quot;reply&quot;”…</p>
        </body>
        </html>
        """#
        #expect(html == expected)
    }

    @Test("The no-match page with a symbol renders byte for byte")
    func notFoundWithSymbolGolden() {
        let strings = PageStatusStrings(
            notFoundTitle: { "No paper called \($0)" },
            notFoundMessage: { "in the box <b>\($0)</b>" },
            notFoundSymbol: "<?>"
        )
        let html = PageHTMLRenderer.notFoundPage(
            query: #"reply & "notes""#,
            sourceName: FakeReferenceDomain.letters.title,
            style: Self.style,
            strings: strings
        )
        let expected = #"""
        <!DOCTYPE html>
        <html>
        <head>
            <meta name="viewport" content="width=device-width, initial-scale=1.0">
            <style>
                body {
                    font-family: Golden Serif, serif;
                    text-align: center;
                    padding-top: 40%;
                    color: rgba(21, 22, 23, 0.6);
                    background: transparent;
                }
                .icon { font-size: 48px; margin-bottom: 16px; }
                h3 { margin: 0; color: rgba(11, 12, 13, 1.0); }
                p { margin: 8px 0 0 0; font-size: 14px; }
            </style>
        </head>
        <body>
            <div class="icon">&lt;?&gt;</div>
            <h3>No paper called reply &amp; &quot;notes&quot;</h3>
            <p>in the box <b>Letters, 1920–1931</b></p>
        </body>
        </html>
        """#
        #expect(html == expected)
    }

    @Test("The no-match page without a symbol renders byte for byte")
    func notFoundWithoutSymbolGolden() {
        let html = PageHTMLRenderer.notFoundPage(
            query: "1923/07/12-harbour.txt",
            sourceName: FakeReferenceDomain.ledgers.title,
            style: Self.style
        )
        let expected = #"""
        <!DOCTYPE html>
        <html>
        <head>
            <meta name="viewport" content="width=device-width, initial-scale=1.0">
            <style>
                body {
                    font-family: Golden Serif, serif;
                    text-align: center;
                    padding-top: 40%;
                    color: rgba(21, 22, 23, 0.6);
                    background: transparent;
                }
                .icon { font-size: 48px; margin-bottom: 16px; }
                h3 { margin: 0; color: rgba(11, 12, 13, 1.0); }
                p { margin: 8px 0 0 0; font-size: 14px; }
            </style>
        </head>
        <body>
            <h3>“1923/07/12-harbour.txt” not found</h3>
            <p>in Shop Ledgers</p>
        </body>
        </html>
        """#
        #expect(html == expected)
    }
}
