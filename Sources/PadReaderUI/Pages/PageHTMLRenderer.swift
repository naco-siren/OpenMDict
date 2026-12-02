//
//  PageHTMLRenderer.swift
//  PadReaderUI
//
//  Builds the HTML a web view shows for an entry, and the status pages
//  shown while an entry loads or when a query has no match.
//
//  Two kinds of content arrive here. Some sources supply a fragment of
//  markup, which the renderer wraps in a complete page with base styles
//  for its text. Others supply a complete HTML document, which styles
//  itself, so the renderer leaves it in place and only adds what the page
//  view relies on. Both kinds get the same find script, so the page view
//  treats them alike.
//
//  Everything here is plain string work on Foundation, with no web view,
//  so the output is the same on every platform and tests compare it
//  directly. Values from the style go into the markup as given: colours,
//  font values and sizes are CSS text chosen by the app.
//

import Foundation

// MARK: - DOM ids

/// The element ids that the page markup, its find script and the page
/// view agree on.
///
/// The ids are used as element ids, inside CSS selectors (CSS-escaped) and,
/// for `filterStyle`, in an attribute name, so keep them to ASCII letters,
/// digits, `_` and `-`.
///
/// An app that lets people supply their own CSS keeps its ids stable,
/// because that CSS may select on them.
public struct PageDOMIDs: Sendable, Hashable {
    /// The element that wraps fragment content. The find script searches
    /// inside it.
    public var content: String
    /// The layer the find script adds over the page to draw highlights.
    public var find: String
    /// The element the page view's colour filter adds to hold its graphics
    /// definitions. The renderer does not use it.
    public var filterGraphics: String
    /// The style element the page view's colour filter adds. In document
    /// mode the filter also marks the element it recolours with the
    /// attribute `data-<filterStyle>-root`. The renderer does not use it.
    public var filterStyle: String

    public init(content: String, find: String, filterGraphics: String, filterStyle: String) {
        self.content = content
        self.find = find
        self.filterGraphics = filterGraphics
        self.filterStyle = filterStyle
    }

    /// Ids prefixed with the framework's name, unlikely to clash with ids
    /// in the content.
    public static let standard = PageDOMIDs(
        content: "_padreader_content",
        find: "_padreader_find",
        filterGraphics: "_padreader_filter_graphics",
        filterStyle: "_padreader_filter_style"
    )
}

// MARK: - Style

/// The look of a page: CSS values the renderer writes into its base styles,
/// and the ids its markup uses.
///
/// Colours are CSS colour strings already resolved for the current
/// appearance, so the renderer needs no notion of light or dark.
///
/// The text colour, link colour, font values and margin style entry pages
/// made from fragments only. A complete document styles itself, so in
/// document mode the renderer adds no rules for its body, links or images.
public struct PageStyle: Sendable, Hashable {
    /// Body text of an entry, and the title of the no-match page.
    public var textColor: String
    /// Body text of the status pages.
    public var secondaryTextColor: String
    /// Links in an entry.
    public var linkColor: String
    /// The track of the loading spinner.
    public var separatorColor: String
    /// The moving part of the loading spinner.
    public var accentColor: String
    /// CSS `font-family` of entries and status pages.
    public var fontFamily: String
    /// CSS `font-size` of entry text.
    public var fontSize: String
    /// CSS `line-height` of entry text.
    public var lineHeight: String
    /// CSS `margin` around entry content.
    public var margin: String
    /// The `content` of an entry page's viewport meta tag.
    public var viewport: String
    /// The ids the entry markup and its find script use.
    public var domIDs: PageDOMIDs

    public init(
        textColor: String,
        secondaryTextColor: String,
        linkColor: String,
        separatorColor: String,
        accentColor: String,
        fontFamily: String = "-apple-system, system-ui",
        fontSize: String = "15px",
        lineHeight: String = "1.5",
        margin: String = "12px",
        viewport: String = "width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no",
        domIDs: PageDOMIDs = .standard
    ) {
        self.textColor = textColor
        self.secondaryTextColor = secondaryTextColor
        self.linkColor = linkColor
        self.separatorColor = separatorColor
        self.accentColor = accentColor
        self.fontFamily = fontFamily
        self.fontSize = fontSize
        self.lineHeight = lineHeight
        self.margin = margin
        self.viewport = viewport
        self.domIDs = domIDs
    }
}

// MARK: - Markup mode

/// What kind of markup a source supplies for an entry.
public enum PageMarkup: Sendable, Hashable {
    /// A fragment of body markup. The renderer wraps it in a complete page
    /// whose body holds a single element with the content id, styled by the
    /// base rules for its body, links and images.
    case fragment
    /// A complete HTML document. A complete document styles itself, so the
    /// renderer adds none of the base rules for body, links and images: it
    /// adds the viewport meta tag when the document has none, the rule for
    /// the find marks and the find script, plus the app's extra CSS, and
    /// leaves the rest as it is. The find script searches the first element
    /// matching `rootSelector`, or the body when nothing matches or the
    /// browser rejects the selector. An empty selector means `body`.
    ///
    /// In a document, the find script adds its highlight layer to the
    /// `html` element, outside the element it searches, and places
    /// highlights in document coordinates, so only a positioned `html`
    /// element offsets them from the text they mark.
    ///
    /// The page view's colour filter recolours the element the find
    /// script searches, found the same way, and paints the `html` element
    /// with the filter's darkest tone. Content outside that element,
    /// including the body's own background when the element is inside the
    /// body, keeps its colours. The element is expected to be the body or
    /// an element inside it. While the filter is on, that element is the
    /// containing block of its fixed-position descendants, so they scroll
    /// with it.
    ///
    /// A Content-Security-Policy meta tag in the document also governs the
    /// added style elements and the find script.
    case document(rootSelector: String)

    /// A complete HTML document searched from its body.
    public static var document: PageMarkup { .document(rootSelector: "body") }
}

// MARK: - App hooks

/// App-specific additions to an entry page.
public struct PageBodyStyling: Sendable {
    /// Applied once to the markup before the renderer adds anything: to the
    /// fragment in fragment mode, to the whole document in document mode.
    /// Apps use it to point resource addresses at their own scheme, for
    /// example.
    public var transform: @Sendable (String) -> String
    /// CSS inserted verbatim. It carries its own indentation and ends with
    /// a line break, so whatever follows it starts on its own line.
    ///
    /// In fragment mode it goes after the link rule and before the image
    /// rule of the base styles. In document mode it goes in a style element
    /// of its own after the styles in the document's head, so the app's
    /// rules win any tie with them. When the document has a `</head>`, the
    /// element goes after it, before the first text or start tag that does
    /// not belong in a head (usually `<body>`), because the parser moves the
    /// style and link elements it meets there into the head. Without a
    /// `</head>` it goes before the `<body>` tag, or at the end of the markup
    /// when there is no `<body>` tag either. An empty string adds no style
    /// element.
    public var extraCSS: String

    public init(
        transform: @escaping @Sendable (String) -> String = { $0 },
        extraCSS: String = ""
    ) {
        self.transform = transform
        self.extraCSS = extraCSS
    }
}

/// The text of the status pages.
///
/// Each function receives text the renderer has already HTML-escaped (the
/// query, or the name of the source) and returns text the renderer inserts
/// as is, so a localized format can place the escaped value anywhere
/// without escaping it twice. The framework ships no string catalog, so
/// the defaults are plain English; an app that localizes passes its own.
public struct PageStatusStrings: Sendable {
    /// The line under the spinner while the entry for a query loads.
    public var loading: @Sendable (String) -> String
    /// The title of the page shown when a query has no match.
    public var notFoundTitle: @Sendable (String) -> String
    /// The line under that title; it receives the name of the source.
    public var notFoundMessage: @Sendable (String) -> String
    /// A symbol shown above the no-match title. The renderer escapes it.
    /// When nil the page shows no symbol.
    public var notFoundSymbol: String?

    public init(
        loading: @escaping @Sendable (String) -> String = { "Loading \u{201C}\($0)\u{201D}\u{2026}" },
        notFoundTitle: @escaping @Sendable (String) -> String = { "\u{201C}\($0)\u{201D} not found" },
        notFoundMessage: @escaping @Sendable (String) -> String = { "in \($0)" },
        notFoundSymbol: String? = nil
    ) {
        self.loading = loading
        self.notFoundTitle = notFoundTitle
        self.notFoundMessage = notFoundMessage
        self.notFoundSymbol = notFoundSymbol
    }

    /// Plain English with no symbol.
    public static let english = PageStatusStrings()
}

// MARK: - Renderer

public enum PageHTMLRenderer {

    // MARK: Entry pages

    /// The page for an entry's markup.
    ///
    /// In document mode the renderer adds, right after the document's
    /// opening `<head>` tag, or right after its character encoding
    /// declaration when the head has one, a viewport meta tag (only when
    /// the document has none of its own), a style element holding the rule
    /// for the find marks, and the find script. The app's extra CSS, when
    /// there is any, goes in its own style element after the styles in the
    /// document's head (see `PageBodyStyling.extraCSS`). A document with
    /// neither a head tag nor a character encoding declaration gets a head
    /// after its `<html>` tag, or after the doctype the
    /// parser honours when it has no `<html>` tag either, or at the very
    /// start, after any byte order mark. Only tags the parser reads as tags
    /// count: not those inside comments, attribute values, template
    /// content, or scripts and other elements whose contents the parser
    /// reads as text (see `MarkupScan`). The renderer never adds a doctype
    /// to a document.
    public static func page(
        _ markup: String,
        as mode: PageMarkup = .fragment,
        style: PageStyle,
        styling: PageBodyStyling = .init()
    ) -> String {
        let content = styling.transform(markup)
        let ids = style.domIDs
        switch mode {
        case .fragment:
            let blocks = baseStyleBlock(style: style, extraCSS: styling.extraCSS, rootDescription: "#" + ids.content)
                + "\n"
                + findScript(
                    style: style,
                    rootLookup: "document.getElementById('\(jsEscaped(ids.content))')",
                    layerParent: "document.body"
                )
            return """
            <!DOCTYPE html>
            <html>
            <head>
            \(viewportMeta(style))
            \(blocks)
            </head>
            <body><div id="\(escaped(ids.content))">\(content)</div></body>
            </html>
            """
        case .document(let rootSelector):
            let selector = rootSelector.isEmpty ? "body" : rootSelector
            let scan = MarkupScan(content)
            let meta = hasViewportMeta(scan) ? "" : "\n" + viewportMeta(style)
            let start = meta
                + "\n"
                + documentFindMarkStyleBlock(rootDescription: selector)
                + "\n"
                + findScript(
                    style: style,
                    rootLookup: documentRootLookup(rootSelector),
                    layerParent: "document.documentElement"
                )
            let end = styling.extraCSS.isEmpty ? nil : extraStyleBlock(styling.extraCSS)
            return injectingHead(start: start, end: end, into: scan)
        }
    }

    // MARK: Status pages

    /// The page shown while the entry for `query` loads: a spinner over a
    /// line of text.
    public static func pendingPage(
        query: String,
        style: PageStyle,
        strings: PageStatusStrings = .english
    ) -> String {
        """
        <!DOCTYPE html>
        <html>
        <head>
            <meta name="viewport" content="width=device-width, initial-scale=1.0">
            <style>
                body {
                    font-family: \(style.fontFamily);
                    display: flex;
                    flex-direction: column;
                    align-items: center;
                    justify-content: center;
                    height: 80vh;
                    margin: 0;
                    color: \(style.secondaryTextColor);
                    background: transparent;
                }
                .spinner {
                    width: 24px;
                    height: 24px;
                    border: 3px solid \(style.separatorColor);
                    border-top-color: \(style.accentColor);
                    border-radius: 50%;
                    animation: spin 1s linear infinite;
                }
                @keyframes spin { to { transform: rotate(360deg); } }
                p { margin-top: 16px; font-size: 15px; }
            </style>
        </head>
        <body>
            <div class="spinner"></div>
            <p>\(strings.loading(escaped(query)))</p>
        </body>
        </html>
        """
    }

    /// The page shown when `query` has no match in the source named
    /// `sourceName`.
    public static func notFoundPage(
        query: String,
        sourceName: String,
        style: PageStyle,
        strings: PageStatusStrings = .english
    ) -> String {
        // The symbol line is the first line of the body, or nothing.
        let symbolLine = strings.notFoundSymbol.map {
            "    <div class=\"icon\">\(escaped($0))</div>\n"
        } ?? ""
        return """
        <!DOCTYPE html>
        <html>
        <head>
            <meta name="viewport" content="width=device-width, initial-scale=1.0">
            <style>
                body {
                    font-family: \(style.fontFamily);
                    text-align: center;
                    padding-top: 40%;
                    color: \(style.secondaryTextColor);
                    background: transparent;
                }
                .icon { font-size: 48px; margin-bottom: 16px; }
                h3 { margin: 0; color: \(style.textColor); }
                p { margin: 8px 0 0 0; font-size: 14px; }
            </style>
        </head>
        <body>
        \(symbolLine)    <h3>\(strings.notFoundTitle(escaped(query)))</h3>
            <p>\(strings.notFoundMessage(escaped(sourceName)))</p>
        </body>
        </html>
        """
    }

    // MARK: Escaping

    /// Escapes `&`, `<`, `>` and `"` for use in HTML text and in
    /// double-quoted attribute values. `&` goes first so the entities the
    /// later replacements add are not escaped again.
    public static func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    // MARK: - Building blocks

    /// The viewport meta line of an entry page, indented as a head child.
    private static func viewportMeta(_ style: PageStyle) -> String {
        "    <meta name=\"viewport\" content=\"\(escaped(style.viewport))\">"
    }

    // Each block below runs from its opening tag to its closing tag,
    // indented as a head child, with no line break after the last line, so
    // callers join blocks with line breaks of their own.

    /// The style element of a page made from a fragment: the base rules for
    /// its body, links and images, the app's extra CSS, and the rule for
    /// the find marks.
    ///
    /// The line holding `extraCSS` starts at the literal's left edge,
    /// because the extra CSS carries its own indentation. The blank line
    /// after the image rule holds eight spaces, written as an
    /// interpolation so that trimming trailing whitespace cannot remove
    /// them.
    private static func baseStyleBlock(style: PageStyle, extraCSS: String, rootDescription: String) -> String {
        """
            <style>
                body {
                    font-family: \(style.fontFamily);
                    font-size: \(style.fontSize);
                    line-height: \(style.lineHeight);
                    margin: \(style.margin);
                    padding: 0;
                    color: \(style.textColor);
                    background: transparent;
                }
                a { color: \(style.linkColor); text-decoration: none; }
        \(extraCSS)        img { max-width: 100%; height: auto; }
        \("        ")
        \(findMarkRule(rootDescription: rootDescription))
            </style>
        """
    }

    /// The style element of a complete document: the rule for the find
    /// marks alone, resetting every property that changes their size, so a
    /// document's own rules for `mark` elements cannot move the text around
    /// them while find marks are in place.
    private static func documentFindMarkStyleBlock(rootDescription: String) -> String {
        """
            <style>
                /* Invisible positioning marks inside \(cssCommentSafe(rootDescription)) */
                mark.find-hl { display: inline; padding: 0; margin: 0; border: 0; font: inherit; background: transparent; color: inherit; }
            </style>
        """
    }

    /// The app's extra CSS in a style element of its own.
    private static func extraStyleBlock(_ extraCSS: String) -> String {
        "    <style>\n" + extraCSS + "    </style>"
    }

    /// The rule that keeps the find marks invisible, with a comment naming
    /// the element they sit in, indented as a rule inside a head child.
    /// `rootDescription` names that element.
    private static func findMarkRule(rootDescription: String) -> String {
        """
                /* Invisible positioning marks inside \(cssCommentSafe(rootDescription)) */
                mark.find-hl { background: transparent; color: inherit; }
        """
    }

    /// The JavaScript expression that finds the element a document's find
    /// script searches: the first element matching `rootSelector`, or null.
    /// An empty selector means `body`. The page view's colour filter uses
    /// the same expression, so both act on the same element.
    static func documentRootLookup(_ rootSelector: String) -> String {
        let selector = rootSelector.isEmpty ? "body" : rootSelector
        // `querySelector` throws on a selector it cannot parse; null lets
        // the caller fall back to the body.
        return "(function() { try { return document.querySelector('\(jsEscaped(selector))'); }"
            + " catch (e) { return null; } })()"
    }

    /// The find script. `rootLookup` is the JavaScript expression that
    /// finds the element to search; `layerParent` is the expression for
    /// the element that holds the highlight layer.
    private static func findScript(style: PageStyle, rootLookup: String, layerParent: String) -> String {
        let find = jsEscaped(style.domIDs.find)
        return """
            <script>
            function highlightKeyword(keyword) {
                var content = \(rootLookup);
                if (!content) content = document.body;

                // 1. Remove old invisible marks from content
                content.querySelectorAll('mark.find-hl').forEach(function(m) {
                    m.replaceWith(document.createTextNode(m.textContent));
                });
                content.normalize();

                // 2. Remove old find layer
                var oldFind = document.getElementById('\(find)');
                if (oldFind) oldFind.remove();

                if (!keyword || keyword.length < 1) return '[]';

                // 3. Find matches in content, wrap in invisible marks
                var escaped = keyword.replace(/[.*+?^${}()|[\\]\\\\]/g, '\\\\$&');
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
                findLayer.id = '\(find)';
                findLayer.style.cssText = 'position:absolute;top:0;left:0;width:100%;height:0;overflow:visible;pointer-events:none;z-index:9999';
                \(layerParent).appendChild(findLayer);

                // 5. Dim overlay
                var dim = document.createElement('div');
                dim.textContent = '\\u200B';  // zero-width space defeats content CSS such as "div:empty { display:none }"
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
        """
    }

    // MARK: - Document mode

    /// Inserts `start` right after the opening head tag of the document, or
    /// right after a `<meta charset>` or `<meta http-equiv="Content-Type">`
    /// tag in the head, creating the head when there is none (see
    /// `page(_:as:style:styling:)`).
    ///
    /// `end`, when given, goes after the closing head tag, before the first
    /// text or start tag that ends the head (see `PageBodyStyling.extraCSS`);
    /// without a closing head tag, before the body tag; without either, at
    /// the end of the markup. Each of these places comes after the
    /// document's own styles in the head. A head the renderer creates holds
    /// `start` only, because styles the document writes without a head tag
    /// follow it.
    ///
    /// Tags are found with `MarkupScan`, so a tag the parser does not read
    /// as one is never taken for a real one.
    private static func injectingHead(start: String, end: String?, into scan: MarkupScan) -> String {
        let result = NSMutableString(string: scan.original)
        let head = scan.firstStartTag("head")
        let headStart = head.map { NSMaxRange($0.range) } ?? 0
        let headEndTag = scan.firstEndTag("head", from: headStart)
        let headEnd = (headEndTag ?? scan.firstStartTag("body", from: headStart))?.range.location
        // After a closing head tag the parser still moves style, link and
        // other head elements into the head, up to the first text or start
        // tag that belongs in the body.
        let endOffset = headEndTag.map { scan.headContentEnd(from: NSMaxRange($0.range)) } ?? headEnd
        // Text goes after the document's character encoding declaration, so
        // the declaration stays within the first 1024 bytes, where the parser
        // looks for it. A declaration counts only while the parser is still
        // building the head, with or without a head tag; one after the first
        // text, or after the first tag that does not belong in a head, sits
        // in the body.
        let headContentEnd = min(headEnd ?? scan.markupEnd, scan.headContentEnd(from: headStart))
        let charset = scan.tags.first {
            !$0.isEnd && $0.name == "meta" && $0.range.location >= headStart && $0.range.location < headContentEnd
                && ($0.has("charset") || $0.has("http-equiv", value: "content-type"))
        }
        let startOffset: Int
        let startText: String
        if let point = charset.map({ NSMaxRange($0.range) }) ?? head.map({ NSMaxRange($0.range) }) {
            (startOffset, startText) = (point, start)
        } else {
            let createdHead = "<head>" + start + "\n</head>"
            if let html = scan.firstStartTag("html") {
                (startOffset, startText) = (NSMaxRange(html.range), "\n" + createdHead)
            } else if let doctype = scan.leadingDoctype {
                (startOffset, startText) = (NSMaxRange(doctype), "\n" + createdHead)
            } else {
                // Before everything but a byte order mark, which must stay first.
                (startOffset, startText) = (scan.byteOrderMarkLength, createdHead + "\n")
            }
        }
        // The later insertion goes first, so the earlier offset holds.
        if let end {
            if let endOffset, endOffset >= startOffset, endOffset < scan.length {
                result.insert(end + "\n", at: endOffset)
            } else if scan.markupEnd < scan.length, scan.markupEnd >= startOffset {
                // Past `markupEnd`, nothing the parser reads reaches the
                // document.
                result.insert(end + "\n", at: scan.markupEnd)
            } else {
                result.append("\n" + end)
            }
        }
        result.insert(startText, at: startOffset)
        return result as String
    }

    /// Whether the document declares its own viewport: a meta tag the
    /// parser reads whose first `name` attribute is exactly `viewport`, in
    /// any letter case.
    private static func hasViewportMeta(_ scan: MarkupScan) -> Bool {
        scan.tags.contains { !$0.isEnd && $0.name == "meta" && $0.has("name", value: "viewport") }
    }

    /// Escapes text for a single-quoted JavaScript string inside an inline
    /// script: backslashes and quotes, line breaks, and `<`, written as
    /// `\x3C`, so that the text holds neither `</script` nor `<!--`, either
    /// of which changes where the parser ends the script element.
    static func jsEscaped(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "'", with: "\\'")
            .replacingOccurrences(of: "<", with: "\\x3C")
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
    }

    /// Keeps text from closing the CSS comment it is written into, or the
    /// style element around that comment.
    private static func cssCommentSafe(_ text: String) -> String {
        text.replacingOccurrences(of: "*/", with: "* /")
            .replacingOccurrences(of: "</", with: "< /")
    }
}
