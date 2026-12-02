import Testing
import Foundation
@testable import PadReaderUI
#if os(iOS)
import UIKit
#endif

/// Checks where the renderer puts each value, how it treats the two kinds
/// of markup, and the defaults of its status text.
@Suite
struct PageHTMLRendererTests {

    static let ids = PageDOMIDs(
        content: "c-root", find: "f-layer", filterGraphics: "g-defs", filterStyle: "s-filter"
    )

    static let style = PageStyle(
        textColor: "rgba(1, 1, 1, 1.0)",
        secondaryTextColor: "rgba(2, 2, 2, 1.0)",
        linkColor: "rgba(3, 3, 3, 1.0)",
        separatorColor: "rgba(4, 4, 4, 1.0)",
        accentColor: "rgba(5, 5, 5, 1.0)",
        fontFamily: "Serif-A",
        fontSize: "21px",
        lineHeight: "1.9",
        margin: "7px",
        viewport: "width=device-width",
        domIDs: ids
    )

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

    static func position(of needle: String, in text: String) -> Int? {
        text.range(of: needle).map { text.distance(from: text.startIndex, to: $0.lowerBound) }
    }

    /// The extra CSS the document-mode tests pass, in the shape apps pass it.
    static let extraCSS = "        hr.sep { border: none; }\n"

    /// A document-mode page with each added block replaced by a token, so a
    /// test can state the whole page exactly: where each block sits, and
    /// that it appears once. `[VIEWPORT]` is the added viewport meta tag,
    /// `[MARKS]` the style element with the find-mark rule for
    /// `rootDescription`, `[SCRIPT]` the find script and `[EXTRA]` the style
    /// element holding `extraCSS`.
    static func skeleton(_ html: String, rootDescription: String = "body") -> String {
        var text = html
            .replacingOccurrences(of: "    <meta name=\"viewport\" content=\"width=device-width\">", with: "[VIEWPORT]")
            .replacingOccurrences(of: """
                <style>
                    /* Invisible positioning marks inside \(rootDescription) */
                    mark.find-hl { display: inline; padding: 0; margin: 0; border: 0; font: inherit; background: transparent; color: inherit; }
                </style>
            """, with: "[MARKS]")
            .replacingOccurrences(of: "    <style>\n" + extraCSS + "    </style>", with: "[EXTRA]")
        let scriptStart = "    <script>\n    function highlightKeyword(keyword) {\n"
        let scriptEnd = "\n    }\n    </script>"
        while let start = text.range(of: scriptStart),
              let end = text.range(of: scriptEnd, range: start.upperBound..<text.endIndex) {
            text.replaceSubrange(start.lowerBound..<end.upperBound, with: "[SCRIPT]")
        }
        return text
    }

    // MARK: Escaping

    @Test("Escaping replaces the four markup characters, ampersand first")
    func escaping() {
        #expect(PageHTMLRenderer.escaped(#"a & <b> "c" 'd'"#) == "a &amp; &lt;b&gt; &quot;c&quot; 'd'")
        #expect(PageHTMLRenderer.escaped("&lt;") == "&amp;lt;")
        #expect(PageHTMLRenderer.escaped("plain") == "plain")
    }

    // MARK: Defaults

    @Test("The standard ids carry the framework prefix")
    func standardIDs() {
        #expect(PageDOMIDs.standard == PageDOMIDs(
            content: "_padreader_content",
            find: "_padreader_find",
            filterGraphics: "_padreader_filter_graphics",
            filterStyle: "_padreader_filter_style"
        ))
    }

    @Test("A style defaults to the system font, 15px text and the standard ids")
    func styleDefaults() {
        let style = PageStyle(
            textColor: "t", secondaryTextColor: "s", linkColor: "l", separatorColor: "r", accentColor: "a"
        )
        #expect(style.fontFamily == "-apple-system, system-ui")
        #expect(style.fontSize == "15px")
        #expect(style.lineHeight == "1.5")
        #expect(style.margin == "12px")
        #expect(style.viewport == "width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no")
        #expect(style.domIDs == .standard)
    }

    @Test("The bare document mode searches from the body")
    func documentShorthand() {
        #expect(PageMarkup.document == .document(rootSelector: "body"))
    }

    // MARK: Fragment mode

    @Test("Fragment mode wraps the content in the content element")
    func fragmentWrapping() {
        let html = PageHTMLRenderer.page("<p>x</p>", style: Self.style)
        #expect(html.hasPrefix("<!DOCTYPE html>\n<html>\n<head>\n    <meta name=\"viewport\" content=\"width=device-width\">\n    <style>\n"))
        #expect(html.hasSuffix("    </script>\n</head>\n<body><div id=\"c-root\"><p>x</p></div></body>\n</html>"))
    }

    @Test("Ids, colours and font values land where the page uses them")
    func valuesInPlace() {
        let html = PageHTMLRenderer.page("x", style: Self.style)
        #expect(html.contains("""
                body {
                    font-family: Serif-A;
                    font-size: 21px;
                    line-height: 1.9;
                    margin: 7px;
                    padding: 0;
                    color: rgba(1, 1, 1, 1.0);
                    background: transparent;
                }
                a { color: rgba(3, 3, 3, 1.0); text-decoration: none; }
        """))
        #expect(html.contains("/* Invisible positioning marks inside #c-root */"))
        #expect(html.contains("var content = document.getElementById('c-root');\n        if (!content) content = document.body;"))
        #expect(html.contains("var oldFind = document.getElementById('f-layer');"))
        #expect(html.contains("findLayer.id = 'f-layer';"))
        #expect(!html.contains("g-defs"))
        #expect(!html.contains("s-filter"))
        #expect(!html.contains("_padreader_"))
        #expect(html.contains("background:#ffeb3b;"))
    }

    @Test("Extra CSS sits between the link rule and the image rule, verbatim")
    func extraCSSPosition() {
        let extra = "        hr.sep { border: none; }\n"
        let html = PageHTMLRenderer.page("x", style: Self.style, styling: .init(extraCSS: extra))
        #expect(html.contains("text-decoration: none; }\n        hr.sep { border: none; }\n        img { max-width: 100%; height: auto; }\n        \n"))

        let plain = PageHTMLRenderer.page("x", style: Self.style)
        #expect(plain.contains("text-decoration: none; }\n        img { max-width: 100%; height: auto; }\n        \n"))
    }

    @Test("The transform runs once, on the content only")
    func transformAppliedOnce() {
        let styling = PageBodyStyling(transform: { $0 + "<!--t-->" })
        let html = PageHTMLRenderer.page("<p>x</p>", style: Self.style, styling: styling)
        #expect(Self.count("<!--t-->", in: html) == 1)
        #expect(html.contains("<div id=\"c-root\"><p>x</p><!--t--></div>"))

        let document = PageHTMLRenderer.page(
            "<html><head></head><body>y</body></html>", as: .document, style: Self.style, styling: styling
        )
        #expect(Self.count("<!--t-->", in: document) == 1)
        #expect(document.hasSuffix("</html><!--t-->"))
    }

    @Test("A transform that rewrites markup leaves the added blocks alone")
    func transformSkipsAddedBlocks() {
        let styling = PageBodyStyling(transform: { $0.replacingOccurrences(of: "<style>", with: "<STYLE>") })
        let html = PageHTMLRenderer.page("<style>p{}</style>", style: Self.style, styling: styling)
        #expect(Self.count("    <style>\n", in: html) == 1)
        #expect(html.contains("<STYLE>p{}</style>"))
    }

    // MARK: Document mode

    @Test("Document mode adds the head blocks right after the head tag, in any letter case")
    func documentHeadInjection() {
        let source = "<!DOCTYPE html>\n<HTML>\n<HEAD lang=x>\n<title>T</title>\n</HEAD>\n<body><p>b</p></body>\n</HTML>"
        let html = PageHTMLRenderer.page(source, as: .document, style: Self.style)
        #expect(html.hasPrefix("<!DOCTYPE html>\n<HTML>\n<HEAD lang=x>\n    <meta name=\"viewport\" content=\"width=device-width\">\n    <style>\n"))
        #expect(html.contains("    </script>\n<title>T</title>\n</HEAD>\n<body><p>b</p></body>\n</HTML>"))
        #expect(Self.count("<!doctype", in: html, caseInsensitive: true) == 1)
        #expect(Self.count("    <style>\n", in: html) == 1)
        #expect(Self.count("function highlightKeyword", in: html) == 1)
        #expect(!html.contains("id=\"c-root\""))
    }

    @Test("Document mode adds none of the base rules for body, links and images")
    func documentHasNoBaseRules() {
        let source = "<!DOCTYPE html><html><head><title>T</title></head><body><p>b</p></body></html>"
        let html = PageHTMLRenderer.page(source, as: .document, style: Self.style, styling: .init(extraCSS: Self.extraCSS))
        #expect(Self.skeleton(html) == "<!DOCTYPE html><html><head>\n[VIEWPORT]\n[MARKS]\n[SCRIPT]<title>T</title></head>[EXTRA]\n<body><p>b</p></body></html>")
        for rule in ["body {", "a { color", "img {", "Serif-A", "21px", "1.9", "7px", "rgba(1, 1, 1, 1.0)", "rgba(3, 3, 3, 1.0)"] {
            #expect(!html.contains(rule), "\(rule)")
        }
    }

    @Test("Extra CSS goes in its own style element at the end of the head, or nowhere when empty", arguments: [
        // The document's own styles come first, so the app's rules win ties.
        ("<html><head><style>p{}</style></head><body>b</body></html>", true,
         "<html><head>\n[VIEWPORT]\n[MARKS]\n[SCRIPT]<style>p{}</style></head>[EXTRA]\n<body>b</body></html>"),
        ("<html><head><style>p{}</style></head><body>b</body></html>", false,
         "<html><head>\n[VIEWPORT]\n[MARKS]\n[SCRIPT]<style>p{}</style></head><body>b</body></html>"),
        // A head the renderer creates holds the start blocks only; the
        // extra CSS follows the styles the document writes without a head.
        ("<html><body>b</body></html>", true,
         "<html>\n<head>\n[VIEWPORT]\n[MARKS]\n[SCRIPT]\n</head>[EXTRA]\n<body>b</body></html>"),
        ("<p>b</p>", true,
         "<head>\n[VIEWPORT]\n[MARKS]\n[SCRIPT]\n</head>\n<p>b</p>\n[EXTRA]"),
        ("<!DOCTYPE html><html><style>p{color:red}</style><body><p>b</p></body></html>", true,
         "<!DOCTYPE html><html>\n<head>\n[VIEWPORT]\n[MARKS]\n[SCRIPT]\n</head><style>p{color:red}</style>[EXTRA]\n<body><p>b</p></body></html>"),
        ("<!DOCTYPE html><style>p{color:red}</style><p>b</p>", true,
         "<!DOCTYPE html>\n<head>\n[VIEWPORT]\n[MARKS]\n[SCRIPT]\n</head><style>p{color:red}</style><p>b</p>\n[EXTRA]"),
        ("<html><link rel=\"stylesheet\" href=\"a.css\"></head><body>b</body></html>", true,
         "<html>\n<head>\n[VIEWPORT]\n[MARKS]\n[SCRIPT]\n</head><link rel=\"stylesheet\" href=\"a.css\"></head>[EXTRA]\n<body>b</body></html>"),
        ("<p>b</p>", false,
         "<head>\n[VIEWPORT]\n[MARKS]\n[SCRIPT]\n</head>\n<p>b</p>"),
        // After a closing head tag, past the style and link elements the
        // parser moves into the head, up to the first text or tag of the body.
        ("<html><head><title>T</title></head><style>p{}</style><body>b</body></html>", true,
         "<html><head>\n[VIEWPORT]\n[MARKS]\n[SCRIPT]<title>T</title></head><style>p{}</style>[EXTRA]\n<body>b</body></html>"),
        ("<html><head></head>\n<link rel=\"stylesheet\" href=\"a.css\">\n<body>b</body></html>", true,
         "<html><head>\n[VIEWPORT]\n[MARKS]\n[SCRIPT]</head>\n<link rel=\"stylesheet\" href=\"a.css\">\n[EXTRA]\n<body>b</body></html>"),
        ("<html><head></head><style>p{}</style>text<style>q{}</style></html>", true,
         "<html><head>\n[VIEWPORT]\n[MARKS]\n[SCRIPT]</head><style>p{}</style>[EXTRA]\ntext<style>q{}</style></html>"),
        ("<html><head></head><style>p{}</style><div>b</div></html>", true,
         "<html><head>\n[VIEWPORT]\n[MARKS]\n[SCRIPT]</head><style>p{}</style>[EXTRA]\n<div>b</div></html>"),
        ("<html><head></head><style>p{}</style>", true,
         "<html><head>\n[VIEWPORT]\n[MARKS]\n[SCRIPT]</head><style>p{}</style>\n[EXTRA]"),
        // Without a closing head tag: before the body, or at the very end.
        ("<html><head><style>p{}</style><body>b</body></html>", true,
         "<html><head>\n[VIEWPORT]\n[MARKS]\n[SCRIPT]<style>p{}</style>[EXTRA]\n<body>b</body></html>"),
        ("<head><style>p{}</style><p>b</p>", true,
         "<head>\n[VIEWPORT]\n[MARKS]\n[SCRIPT]<style>p{}</style><p>b</p>\n[EXTRA]"),
        // Nothing after `<plaintext>` is markup, so the extra CSS goes before it.
        ("<html><head><style>p{}</style><plaintext></head><style>q{}</style></head>", true,
         "<html><head>\n[VIEWPORT]\n[MARKS]\n[SCRIPT]<style>p{}</style>[EXTRA]\n<plaintext></head><style>q{}</style></head>"),
    ])
    func extraCSSPlacement(source: String, withExtraCSS: Bool, expected: String) {
        let styling = PageBodyStyling(extraCSS: withExtraCSS ? Self.extraCSS : "")
        let html = PageHTMLRenderer.page(source, as: .document, style: Self.style, styling: styling)
        #expect(Self.skeleton(html) == expected)
    }

    @Test("Only real tags count: not ones inside comments, raw text, template content or attribute values", arguments: [
        // A head tag in a comment or a script before the real one.
        (#"<!DOCTYPE html><!-- <head> --><html><head><title>T</title></head><body>b</body></html>"#,
         #"<!DOCTYPE html><!-- <head> --><html><head>\#n[VIEWPORT]\#n[MARKS]\#n[SCRIPT]<title>T</title></head>[EXTRA]\#n<body>b</body></html>"#),
        (#"<html><script>var t = "<head>";</script><head><title>T</title></head></html>"#,
         #"<html><script>var t = "<head>";</script><head>\#n[VIEWPORT]\#n[MARKS]\#n[SCRIPT]<title>T</title></head></html>\#n[EXTRA]"#),
        // An html tag in a comment or a script before the real one.
        (#"<!-- <html> --><html lang="en"><body>b</body></html>"#,
         #"<!-- <html> --><html lang="en">\#n<head>\#n[VIEWPORT]\#n[MARKS]\#n[SCRIPT]\#n</head>[EXTRA]\#n<body>b</body></html>"#),
        (#"<script>var t = '<html>';</script><html><body>b</body></html>"#,
         #"<script>var t = '<html>';</script><html>\#n<head>\#n[VIEWPORT]\#n[MARKS]\#n[SCRIPT]\#n</head>[EXTRA]\#n<body>b</body></html>"#),
        // Tags inside a title, a style element and a textarea.
        (#"<title><head></title><style>p::after { content: "</head>"; }</style><textarea><html></textarea>"#,
         #"<head>\#n[VIEWPORT]\#n[MARKS]\#n[SCRIPT]\#n</head>\#n<title><head></title><style>p::after { content: "</head>"; }</style><textarea><html></textarea>\#n[EXTRA]"#),
        // A closing head tag in a comment inside the head.
        (#"<html><head><!-- </head> --><style>p{}</style></head><body>b</body></html>"#,
         #"<html><head>\#n[VIEWPORT]\#n[MARKS]\#n[SCRIPT]<!-- </head> --><style>p{}</style></head>[EXTRA]\#n<body>b</body></html>"#),
        // Tags inside attribute values.
        (#"<html data-x="<head>"><body title='</head>'>b</body></html>"#,
         #"<html data-x="<head>">\#n<head>\#n[VIEWPORT]\#n[MARKS]\#n[SCRIPT]\#n</head>[EXTRA]\#n<body title='</head>'>b</body></html>"#),
        // A quoted '>' inside a head attribute does not end the tag.
        (#"<html><head data-x="a>b" lang='c>d'><title>T</title></head></html>"#,
         #"<html><head data-x="a>b" lang='c>d'>\#n[VIEWPORT]\#n[MARKS]\#n[SCRIPT]<title>T</title></head></html>\#n[EXTRA]"#),
        // Longer names that start with head or html.
        (#"<html><body><heading>H</heading></body></html>"#,
         #"<html>\#n<head>\#n[VIEWPORT]\#n[MARKS]\#n[SCRIPT]\#n</head>[EXTRA]\#n<body><heading>H</heading></body></html>"#),
        (#"<htmlx><heading>H</heading></htmlx>"#,
         #"<head>\#n[VIEWPORT]\#n[MARKS]\#n[SCRIPT]\#n</head>\#n<htmlx><heading>H</heading></htmlx>\#n[EXTRA]"#),
        // A comment that never closes hides everything after it, so the
        // extra CSS goes before it.
        (#"<html><!-- <head></head>"#,
         #"<html>\#n<head>\#n[VIEWPORT]\#n[MARKS]\#n[SCRIPT]\#n</head>[EXTRA]\#n<!-- <head></head>"#),
        (#"<html><head><style>p{}</style><script>var t = '</head>';"#,
         #"<html><head>\#n[VIEWPORT]\#n[MARKS]\#n[SCRIPT]<style>p{}</style>[EXTRA]\#n<script>var t = '</head>';"#),
        // Template content is inert; noscript is raw text, because page
        // views run scripts.
        (#"<html><head><template><meta charset="utf-8"></template><title>T</title></head><body>b</body></html>"#,
         #"<html><head>\#n[VIEWPORT]\#n[MARKS]\#n[SCRIPT]<template><meta charset="utf-8"></template><title>T</title></head>[EXTRA]\#n<body>b</body></html>"#),
        (#"<html><head><template><template></template><head></head></template></head><body>b</body></html>"#,
         #"<html><head>\#n[VIEWPORT]\#n[MARKS]\#n[SCRIPT]<template><template></template><head></head></template></head>[EXTRA]\#n<body>b</body></html>"#),
        (#"<html><head><style>p{}</style><template></head><body>b</body></html>"#,
         #"<html><head>\#n[VIEWPORT]\#n[MARKS]\#n[SCRIPT]<style>p{}</style>[EXTRA]\#n<template></head><body>b</body></html>"#),
        (#"<html><head><noscript><meta charset="utf-8"></noscript><title>T</title></head><body>b</body></html>"#,
         #"<html><head>\#n[VIEWPORT]\#n[MARKS]\#n[SCRIPT]<noscript><meta charset="utf-8"></noscript><title>T</title></head>[EXTRA]\#n<body>b</body></html>"#),
        (#"<html><head><noscript><style>.a{}</style></head></noscript><style>p{}</style></head><body>b</body></html>"#,
         #"<html><head>\#n[VIEWPORT]\#n[MARKS]\#n[SCRIPT]<noscript><style>.a{}</style></head></noscript><style>p{}</style></head>[EXTRA]\#n<body>b</body></html>"#),
        // The other elements whose contents are text.
        (#"<xmp><head></xmp><p>b</p>"#,
         #"<head>\#n[VIEWPORT]\#n[MARKS]\#n[SCRIPT]\#n</head>\#n<xmp><head></xmp><p>b</p>\#n[EXTRA]"#),
        (#"<html><body><iframe><head></iframe><p>b</p></body></html>"#,
         #"<html>\#n<head>\#n[VIEWPORT]\#n[MARKS]\#n[SCRIPT]\#n</head>[EXTRA]\#n<body><iframe><head></iframe><p>b</p></body></html>"#),
        (#"<html><body><noembed><head></noembed><p>b</p></body></html>"#,
         #"<html>\#n<head>\#n[VIEWPORT]\#n[MARKS]\#n[SCRIPT]\#n</head>[EXTRA]\#n<body><noembed><head></noembed><p>b</p></body></html>"#),
        (#"<html><head><noframes></head></noframes><style>p{}</style></head><body>b</body></html>"#,
         #"<html><head>\#n[VIEWPORT]\#n[MARKS]\#n[SCRIPT]<noframes></head></noframes><style>p{}</style></head>[EXTRA]\#n<body>b</body></html>"#),
        // A closing script tag inside `<!-- <script>` does not end the script.
        ("<html><head><script><!--\nvar a = '<script>x</script>';\nvar h = '</head>';\n--></script><style>p{}</style></head><body>b</body></html>",
         "<html><head>\n[VIEWPORT]\n[MARKS]\n[SCRIPT]<script><!--\nvar a = '<script>x</script>';\nvar h = '</head>';\n--></script><style>p{}</style></head>[EXTRA]\n<body>b</body></html>"),
        // Bogus comments end at the first '>'.
        (#"<html><head><![CDATA[ x </head> y ]]><style>p{}</style></head><body>b</body></html>"#,
         #"<html><head>\#n[VIEWPORT]\#n[MARKS]\#n[SCRIPT]<![CDATA[ x </head> y ]]><style>p{}</style></head>[EXTRA]\#n<body>b</body></html>"#),
        (#"<html><head><?x </head> ?><!x </head>></ 3 </head>><style>p{}</style></head><body>b</body></html>"#,
         #"<html><head>\#n[VIEWPORT]\#n[MARKS]\#n[SCRIPT]<?x </head> ?><!x </head>></ 3 </head>><style>p{}</style></head>[EXTRA]\#n<body>b</body></html>"#),
        // A stray quote opens no value, so the tag still ends at its '>'.
        (#"<!DOCTYPE html><html><head lang="en""><style>p{}</style></head><body>b</body></html>"#,
         #"<!DOCTYPE html><html><head lang="en"">\#n[VIEWPORT]\#n[MARKS]\#n[SCRIPT]<style>p{}</style></head>[EXTRA]\#n<body>b</body></html>"#),
        (#"<html><head data-by=O'Brien><style>p{}</style></head><body>b</body></html>"#,
         #"<html><head data-by=O'Brien>\#n[VIEWPORT]\#n[MARKS]\#n[SCRIPT]<style>p{}</style></head>[EXTRA]\#n<body>b</body></html>"#),
    ])
    func onlyRealTagsCount(source: String, expected: String) {
        let html = PageHTMLRenderer.page(source, as: .document, style: Self.style, styling: .init(extraCSS: Self.extraCSS))
        #expect(Self.skeleton(html) == expected)
    }

    @Test("Characters outside the basic plane keep every offset in place")
    func offsetsPastWideCharacters() {
        let wide = "\u{1F600}\u{00E9}"
        let source = "<p title=\"\(wide)\">\(wide)</p><!-- \(wide) <head> --><html><head><title>\(wide)</title></head></html>"
        let html = PageHTMLRenderer.page(source, as: .document, style: Self.style)
        #expect(Self.skeleton(html) == "<p title=\"\(wide)\">\(wide)</p><!-- \(wide) <head> --><html><head>\n[VIEWPORT]\n[MARKS]\n[SCRIPT]<title>\(wide)</title></head></html>")
    }

    @Test("The head goes after the doctype the parser honours, and never before it", arguments: [
        // A comment or an XML prolog may come before the doctype.
        ("<!-- c --><!DOCTYPE html>\n<body>b</body>",
         "<!-- c --><!DOCTYPE html>\n<head>\n[VIEWPORT]\n[MARKS]\n[SCRIPT]\n</head>\n<body>b</body>"),
        ("<?xml version=\"1.0\" encoding=\"utf-8\"?>\n<!DOCTYPE html>\n<body>b</body>",
         "<?xml version=\"1.0\" encoding=\"utf-8\"?>\n<!DOCTYPE html>\n<head>\n[VIEWPORT]\n[MARKS]\n[SCRIPT]\n</head>\n<body>b</body>"),
        // A byte order mark and whitespace, with and without a doctype.
        ("\u{FEFF}<!DOCTYPE html><p>b</p>",
         "\u{FEFF}<!DOCTYPE html>\n<head>\n[VIEWPORT]\n[MARKS]\n[SCRIPT]\n</head><p>b</p>"),
        ("\u{FEFF}\n  <!doctype html><p>b</p>",
         "\u{FEFF}\n  <!doctype html>\n<head>\n[VIEWPORT]\n[MARKS]\n[SCRIPT]\n</head><p>b</p>"),
        ("\n  <!DOCTYPE html><p>b</p>",
         "\n  <!DOCTYPE html>\n<head>\n[VIEWPORT]\n[MARKS]\n[SCRIPT]\n</head><p>b</p>"),
        ("\u{FEFF}<p>b</p>",
         "\u{FEFF}<head>\n[VIEWPORT]\n[MARKS]\n[SCRIPT]\n</head>\n<p>b</p>"),
        ("\n  <p>b</p>",
         "<head>\n[VIEWPORT]\n[MARKS]\n[SCRIPT]\n</head>\n\n  <p>b</p>"),
        // Only the first of several doctypes is honoured.
        ("<!DOCTYPE html><!DOCTYPE html><p>b</p>",
         "<!DOCTYPE html>\n<head>\n[VIEWPORT]\n[MARKS]\n[SCRIPT]\n</head><!DOCTYPE html><p>b</p>"),
        // A doctype after other content is not honoured.
        ("x<!DOCTYPE html><p>b</p>",
         "<head>\n[VIEWPORT]\n[MARKS]\n[SCRIPT]\n</head>\nx<!DOCTYPE html><p>b</p>"),
    ])
    func honouredDoctype(source: String, expected: String) {
        let html = PageHTMLRenderer.page(source, as: .document, style: Self.style)
        #expect(Self.skeleton(html) == expected)
        #expect(Self.count("<!doctype", in: html, caseInsensitive: true) == Self.count("<!doctype", in: source, caseInsensitive: true))
    }

    @Test("Only a real viewport meta tag counts as the document's own", arguments: [
        #"<!-- <meta name="viewport" content="width=500"> -->"#,
        #"<script>var m = '<meta name="viewport">';</script>"#,
        #"<meta name="viewport-fit" content="cover">"#,
        #"<meta data-name="viewport" content="width=500">"#,
        #"<meta content="name=viewport">"#,
        #"<meta name="viewports">"#,
        #"<title><meta name="viewport"></title>"#,
        #"<template><meta name="viewport" content="width=500"></template>"#,
        #"<noscript><meta name="viewport" content="width=500"></noscript>"#,
        // Of two attributes with one name, the first counts.
        #"<meta name="description" name="viewport" content="width=500">"#,
    ])
    func notAViewport(head: String) {
        let source = "<html><head>\(head)</head></html>"
        let html = PageHTMLRenderer.page(source, as: .document, style: Self.style)
        #expect(Self.skeleton(html) == "<html><head>\n[VIEWPORT]\n[MARKS]\n[SCRIPT]\(head)</head></html>")
    }

    @Test("The added blocks follow the head's character encoding declaration", arguments: [
        (#"<!DOCTYPE html><html><head><meta charset="utf-8"><title>T</title></head><body>b</body></html>"#,
         #"<!DOCTYPE html><html><head><meta charset="utf-8">\#n[VIEWPORT]\#n[MARKS]\#n[SCRIPT]<title>T</title></head>[EXTRA]\#n<body>b</body></html>"#),
        (#"<html><head lang="en"><title>T</title><META CHARSET=shift_jis></head></html>"#,
         #"<html><head lang="en"><title>T</title><META CHARSET=shift_jis>\#n[VIEWPORT]\#n[MARKS]\#n[SCRIPT]</head></html>\#n[EXTRA]"#),
        (#"<html><head><meta http-equiv="Content-Type" content="text/html; charset=utf-8"></head></html>"#,
         #"<html><head><meta http-equiv="Content-Type" content="text/html; charset=utf-8">\#n[VIEWPORT]\#n[MARKS]\#n[SCRIPT]</head></html>\#n[EXTRA]"#),
        (#"<html><head><meta http-equiv='content-type' content='text/html'><style>p{}</style></head></html>"#,
         #"<html><head><meta http-equiv='content-type' content='text/html'>\#n[VIEWPORT]\#n[MARKS]\#n[SCRIPT]<style>p{}</style></head></html>\#n[EXTRA]"#),
        // Without a head tag, the declaration still marks the place.
        (#"<!DOCTYPE html><html><meta charset="utf-8"><title>T</title><body>b</body></html>"#,
         #"<!DOCTYPE html><html><meta charset="utf-8">\#n[VIEWPORT]\#n[MARKS]\#n[SCRIPT]<title>T</title>[EXTRA]\#n<body>b</body></html>"#),
        (#"<html><meta charset="utf-8"><title>T</title></html>"#,
         #"<html><meta charset="utf-8">\#n[VIEWPORT]\#n[MARKS]\#n[SCRIPT]<title>T</title></html>\#n[EXTRA]"#),
        // A stray quote does not hide the declaration.
        (#"<html><head><meta charset=utf-8 data-by=O'Brien><title>T</title></head></html>"#,
         #"<html><head><meta charset=utf-8 data-by=O'Brien>\#n[VIEWPORT]\#n[MARKS]\#n[SCRIPT]<title>T</title></head></html>\#n[EXTRA]"#),
        (#"<html><head><meta charset="utf-8""><title>T</title></head></html>"#,
         #"<html><head><meta charset="utf-8"">\#n[VIEWPORT]\#n[MARKS]\#n[SCRIPT]<title>T</title></head></html>\#n[EXTRA]"#),
        // Not declarations: commented out, another attribute, another
        // http-equiv value, or outside the head.
        (#"<html><head><!-- <meta charset="utf-8"> --></head></html>"#,
         #"<html><head>\#n[VIEWPORT]\#n[MARKS]\#n[SCRIPT]<!-- <meta charset="utf-8"> --></head></html>\#n[EXTRA]"#),
        (#"<html><head><meta data-charset="utf-8"></head></html>"#,
         #"<html><head>\#n[VIEWPORT]\#n[MARKS]\#n[SCRIPT]<meta data-charset="utf-8"></head></html>\#n[EXTRA]"#),
        (#"<html><head><meta http-equiv="refresh" content="5"></head></html>"#,
         #"<html><head>\#n[VIEWPORT]\#n[MARKS]\#n[SCRIPT]<meta http-equiv="refresh" content="5"></head></html>\#n[EXTRA]"#),
        (#"<html><head></head><body><meta charset="utf-8"></body></html>"#,
         #"<html><head>\#n[VIEWPORT]\#n[MARKS]\#n[SCRIPT]</head>[EXTRA]\#n<body><meta charset="utf-8"></body></html>"#),
        // After text or a body element, with no tag that ends the head: the
        // parser has already moved on to the body.
        (#"<html><p>lots of text</p><meta charset="utf-8"><p>more</p></html>"#,
         #"<html>\#n<head>\#n[VIEWPORT]\#n[MARKS]\#n[SCRIPT]\#n</head><p>lots of text</p><meta charset="utf-8"><p>more</p></html>\#n[EXTRA]"#),
        (#"<html>text<meta charset="utf-8"><body>b</body></html>"#,
         #"<html>\#n<head>\#n[VIEWPORT]\#n[MARKS]\#n[SCRIPT]\#n</head>text<meta charset="utf-8">[EXTRA]\#n<body>b</body></html>"#),
        (#"<html><head><title>T</title><p>x</p><meta charset="utf-8"></html>"#,
         #"<html><head>\#n[VIEWPORT]\#n[MARKS]\#n[SCRIPT]<title>T</title><p>x</p><meta charset="utf-8"></html>\#n[EXTRA]"#),
    ])
    func charsetFirst(source: String, expected: String) {
        let html = PageHTMLRenderer.page(source, as: .document, style: Self.style, styling: .init(extraCSS: Self.extraCSS))
        #expect(Self.skeleton(html) == expected)
    }

    @Test("A header element is not taken for the head")
    func headerIsNotHead() {
        let source = "<html><body><header>H</header></body></html>"
        let html = PageHTMLRenderer.page(source, as: .document, style: Self.style)
        #expect(html.hasPrefix("<html>\n<head>\n    <meta name=\"viewport\""))
        #expect(html.hasSuffix("    </script>\n</head><body><header>H</header></body></html>"))
        #expect(Self.count("<head>", in: html) == 1)
    }

    @Test("A head tag without attributes matches")
    func headTagForms() {
        let html = PageHTMLRenderer.page("<html><head><title>T</title></head></html>", as: .document, style: Self.style)
        #expect(html.hasPrefix("<html><head>\n    <meta name="))
        #expect(html.hasSuffix("    </script><title>T</title></head></html>"))
    }

    @Test("Without a head, one is created after the html tag")
    func noHead() {
        let html = PageHTMLRenderer.page("<!doctype html><html lang=\"en\"><body>b</body></html>", as: .document, style: Self.style)
        #expect(html.hasPrefix("<!doctype html><html lang=\"en\">\n<head>\n    <meta name="))
        #expect(html.hasSuffix("    </script>\n</head><body>b</body></html>"))
        #expect(Self.count("<!doctype", in: html, caseInsensitive: true) == 1)
    }

    @Test("Without head or html tags, the head follows a leading doctype")
    func noHTML() {
        let html = PageHTMLRenderer.page("<!DOCTYPE html>\n<body>b</body>", as: .document, style: Self.style)
        #expect(html.hasPrefix("<!DOCTYPE html>\n<head>\n    <meta name="))
        #expect(html.hasSuffix("    </script>\n</head>\n<body>b</body>"))
        #expect(Self.count("<!doctype", in: html, caseInsensitive: true) == 1)
    }

    @Test("Bare markup gets the head prepended and no doctype")
    func bareMarkup() {
        let html = PageHTMLRenderer.page("<p>b</p>", as: .document, style: Self.style)
        #expect(html.hasPrefix("<head>\n    <meta name=\"viewport\" content=\"width=device-width\">\n    <style>\n"))
        #expect(html.hasSuffix("    </script>\n</head>\n<p>b</p>"))
        #expect(!html.lowercased().contains("<!doctype"))
    }

    @Test("A document's own viewport is kept and not repeated", arguments: [
        #"<meta name="viewport" content="width=500">"#,
        #"<META NAME=viewport CONTENT="width=500">"#,
        #"<meta content="width=500" name='viewport'>"#,
        #"<meta/name="viewport" content="width=500">"#,
        #"<meta content="a>b" name = VIEWPORT>"#,
        #"<meta name="viewport" content="width=500"">"#,
        #"<meta name=viewport content=width=500 data-note=it's>"#,
        #"<meta name="viewport" name="description">"#,
    ])
    func existingViewport(meta: String) {
        let source = "<!DOCTYPE html><html><head>\(meta)</head><body></body></html>"
        let html = PageHTMLRenderer.page(source, as: .document, style: Self.style)
        #expect(Self.count("viewport", in: html, caseInsensitive: true) == 1)
        #expect(!html.contains("width=device-width"))
        #expect(html.hasPrefix("<!DOCTYPE html><html><head>\n    <style>\n"))
    }

    @Test("The root selector reaches the find script escaped for a JavaScript string")
    func selectorEscaping() {
        let selector = "div[data-x='a\\b']</script>\nx"
        let html = PageHTMLRenderer.page("<p>b</p>", as: .document(rootSelector: selector), style: Self.style)
        #expect(html.contains(#"var content = (function() { try { return document.querySelector('div[data-x=\'a\\b\']\x3C/script>\nx'); } catch (e) { return null; } })();"#))
        #expect(Self.count("</script>", in: html) == 1)
        #expect(html.contains("if (!content) content = document.body;"))
        #expect(html.contains("/* Invisible positioning marks inside div[data-x='a\\b']< /script>\nx */"))

        let commentClosing = PageHTMLRenderer.page("b", as: .document(rootSelector: "a*/b"), style: Self.style)
        #expect(commentClosing.contains("/* Invisible positioning marks inside a* /b */"))

        // `<!--` followed by `<script` would change where the script ends.
        let escaping = PageHTMLRenderer.page("b", as: .document(rootSelector: #"[data-x="<!--<script>"]"#), style: Self.style)
        #expect(escaping.contains(#"document.querySelector('[data-x="\x3C!--\x3Cscript>"]')"#))
        let script = escaping.components(separatedBy: "    <script>\n").last ?? ""
        #expect(!script.contains("<!--"))
    }

    @Test("The default document mode searches from the body")
    func documentRootDefault() {
        let html = PageHTMLRenderer.page("<p>b</p>", as: .document, style: Self.style)
        #expect(html.contains("var content = (function() { try { return document.querySelector('body'); } catch (e) { return null; } })();"))
        #expect(html.contains("/* Invisible positioning marks inside body */"))
        #expect(html.contains("findLayer.id = 'f-layer';"))
    }

    @Test("An empty or invalid selector leaves the script searching the body", arguments: [
        // An empty selector means the body.
        ("", "body"),
        // The browser rejects these; the lookup turns the error into null
        // (PageHTMLRendererWebKitTests loads them in a web view).
        ("[[", "[["),
        ("main >", "main >"),
        ("#", "#"),
    ])
    func emptyAndInvalidSelectors(selector: String, searched: String) {
        let html = PageHTMLRenderer.page("<p>b</p>", as: .document(rootSelector: selector), style: Self.style)
        let lookup = "        var content = (function() { try { return document.querySelector('\(searched)'); } catch (e) { return null; } })();\n"
            + "        if (!content) content = document.body;\n"
        #expect(Self.count(lookup, in: html) == 1)
        #expect(Self.count("document.querySelector(", in: html) == 1)
        #expect(Self.skeleton(html, rootDescription: searched) == "<head>\n[VIEWPORT]\n[MARKS]\n[SCRIPT]\n</head>\n<p>b</p>")
    }

    // MARK: Status pages

    @Test("The pending page shows the escaped query in the status colours")
    func pendingPage() {
        let html = PageHTMLRenderer.pendingPage(query: "a<b>&", style: Self.style)
        #expect(html.contains("<p>Loading \u{201C}a&lt;b&gt;&amp;\u{201D}\u{2026}</p>"))
        #expect(html.contains("font-family: Serif-A;"))
        #expect(html.contains("color: rgba(2, 2, 2, 1.0);"))
        #expect(html.contains("border: 3px solid rgba(4, 4, 4, 1.0);"))
        #expect(html.contains("border-top-color: rgba(5, 5, 5, 1.0);"))
        #expect(html.contains("<meta name=\"viewport\" content=\"width=device-width, initial-scale=1.0\">"))
    }

    @Test("The no-match page shows no symbol by default")
    func notFoundWithoutSymbol() {
        let html = PageHTMLRenderer.notFoundPage(query: "q&", sourceName: "S<1>", style: Self.style)
        #expect(html.contains("<body>\n    <h3>\u{201C}q&amp;\u{201D} not found</h3>\n    <p>in S&lt;1&gt;</p>\n</body>"))
        #expect(!html.contains("<div class=\"icon\">"))
        #expect(html.contains("color: rgba(2, 2, 2, 1.0);"))
        #expect(html.contains("h3 { margin: 0; color: rgba(1, 1, 1, 1.0); }"))
    }

    @Test("A symbol, escaped, comes first in the no-match page's body")
    func notFoundWithSymbol() {
        let strings = PageStatusStrings(notFoundSymbol: "<?>")
        let html = PageHTMLRenderer.notFoundPage(query: "q", sourceName: "S", style: Self.style, strings: strings)
        #expect(html.contains("<body>\n    <div class=\"icon\">&lt;?&gt;</div>\n    <h3>"))
    }

    @Test("Status strings receive escaped text and their result goes in as is")
    func customStatusStrings() {
        let strings = PageStatusStrings(
            loading: { "<i>\($0)</i>" },
            notFoundTitle: { "<b>\($0)</b>" },
            notFoundMessage: { "<u>\($0)</u>" }
        )
        let pending = PageHTMLRenderer.pendingPage(query: "<q>", style: Self.style, strings: strings)
        #expect(pending.contains("<p><i>&lt;q&gt;</i></p>"))
        let notFound = PageHTMLRenderer.notFoundPage(query: "<q>", sourceName: "<s>", style: Self.style, strings: strings)
        #expect(notFound.contains("<h3><b>&lt;q&gt;</b></h3>"))
        #expect(notFound.contains("<p><u>&lt;s&gt;</u></p>"))
    }

    @Test("The English status strings and no symbol are the defaults")
    func englishDefaults() {
        let strings = PageStatusStrings.english
        #expect(strings.loading("x") == "Loading \u{201C}x\u{201D}\u{2026}")
        #expect(strings.notFoundTitle("x") == "\u{201C}x\u{201D} not found")
        #expect(strings.notFoundMessage("x") == "in x")
        #expect(strings.notFoundSymbol == nil)
    }

    // MARK: UIKit adapter

    #if os(iOS)
    @Test("The UIKit style resolves the system colours for the trait collection")
    func uikitStyle() {
        let traits = UITraitCollection(userInterfaceStyle: .dark)
        let style = PageStyle(traitCollection: traits)
        #expect(style.textColor == PageStyle.cssColor(.label, in: traits))
        #expect(style.secondaryTextColor == PageStyle.cssColor(.secondaryLabel, in: traits))
        #expect(style.linkColor == PageStyle.cssColor(.link, in: traits))
        #expect(style.separatorColor == PageStyle.cssColor(.separator, in: traits))
        #expect(style.accentColor == PageStyle.cssColor(.systemBlue, in: traits))
        #expect(style.domIDs == .standard)
        #expect(PageStyle.cssColor(UIColor(red: 1, green: 0, blue: 0, alpha: 0.5), in: traits) == "rgba(255, 0, 0, 0.5)")
        #expect(PageStyle(traitCollection: traits, domIDs: PageHTMLRendererTests.ids).domIDs == PageHTMLRendererTests.ids)
    }
    #endif
}
