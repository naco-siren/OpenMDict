import Testing
import Foundation
import PadReaderCore
@testable import PadReaderUI

// MARK: - Transcriptions

/// Faithful transcriptions of the scripts the app's page view evaluates
/// (`d3f0b5c:Apps/iOS/OpenMDict-iOS/OpenMDict-iOS/Screens/Detail/ArticlePageView.swift`),
/// with the app's ids and its one colour-preserving selector written
/// literally, as they are there. Line numbers are at that commit.
private enum Transcribed {

    /// Lines 439 and 906.
    static func zoom(_ level: Int) -> String {
        "document.body.style.fontSize = '\(level)%';"
    }

    /// Lines 476-517.
    static func injection(activating tier: EnhanceDarkModeStrength) -> String {
        var svgFilters = ""
        var css = ""
        for t in EnhanceDarkModeStrength.allTiers {
            let tag = t.filterTag
            let fwd = t.svgTableValues
            let rev = t.svgReverseTableValues
            svgFilters += "<filter id=\"_gi_\(tag)\" color-interpolation-filters=\"sRGB\">"
                + "<feComponentTransfer>"
                + "<feFuncR type=\"table\" tableValues=\"\(fwd)\"/>"
                + "<feFuncG type=\"table\" tableValues=\"\(fwd)\"/>"
                + "<feFuncB type=\"table\" tableValues=\"\(fwd)\"/>"
                + "</feComponentTransfer></filter>"
                + "<filter id=\"_gi_r_\(tag)\" color-interpolation-filters=\"sRGB\">"
                + "<feComponentTransfer>"
                + "<feFuncR type=\"table\" tableValues=\"\(rev)\"/>"
                + "<feFuncG type=\"table\" tableValues=\"\(rev)\"/>"
                + "<feFuncB type=\"table\" tableValues=\"\(rev)\"/>"
                + "</feComponentTransfer></filter>"
            let revert = "filter:url(#_gi_r_\(tag)) hue-rotate(180deg)"
            let sel = "html[data-enhance=\"\(tag)\"] #_omdict_content"
            css += "\(sel){filter:url(#_gi_\(tag)) hue-rotate(180deg);background:#fff !important;color:#000 !important}"
                + "\(sel) img,\(sel) video,\(sel) svg:not(#_omdict_svg),\(sel) picture{\(revert)}"
                + "\(sel) .dir{display:inline-block;\(revert)}"
        }
        let activeTag = tier.filterTag
        let js = "(function(){"
            + "var c=document.getElementById('_omdict_content');"
            + "if(!c){c=document.createElement('div');c.id='_omdict_content';"
            + "while(document.body.firstChild)c.appendChild(document.body.firstChild);"
            + "document.body.insertBefore(c,document.body.firstChild);}"
            + "var svg=document.getElementById('_omdict_svg');"
            + "if(!svg){svg=document.createElementNS('http://www.w3.org/2000/svg','svg');"
            + "svg.id='_omdict_svg';"
            + "svg.setAttribute('style','position:absolute;width:0;height:0;overflow:hidden');"
            + "c.insertBefore(svg,c.firstChild);}"
            + "svg.innerHTML='\(svgFilters)';"
            + "var s=document.getElementById('_omdict_invert');"
            + "if(!s){s=document.createElement('style');s.id='_omdict_invert';document.head.appendChild(s);}"
            + "s.textContent='\(css)';"
            + "document.documentElement.setAttribute('data-enhance','\(activeTag)');"
            + "})();"
        return js
    }

    /// Lines 526 and 531.
    static func tier(_ strength: EnhanceDarkModeStrength?) -> String {
        if let strength {
            return "document.documentElement.setAttribute('data-enhance','\(strength.filterTag)')"
        } else {
            return "document.documentElement.removeAttribute('data-enhance')"
        }
    }

    /// Lines 548-556.
    static let removal = """
    (function(){
        document.documentElement.removeAttribute('data-enhance');
        var s = document.getElementById('_omdict_invert');
        if (s) s.remove();
        var svg = document.getElementById('_omdict_svg');
        if (svg) svg.remove();
    })();
    """

    /// Lines 611-619.
    static func anchor(_ anchorId: String) -> String? {
        guard let data = try? JSONEncoder().encode(anchorId),
              let jsArg = String(data: data, encoding: .utf8) else { return nil }
        let js = """
        (function(id) {
          var el = document.getElementById(id);
          if (el) el.scrollIntoView({behavior: 'smooth', block: 'start'});
        })(\(jsArg));
        """
        return js
    }

    /// Lines 698-699.
    static func highlight(_ keyword: String) -> String {
        let escaped = keyword.replacingOccurrences(of: "'", with: "\\'")
        let js = "highlightKeyword('\(escaped)')"
        return js
    }

    /// Line 712.
    static let clear = "highlightKeyword('')"

    /// Line 999.
    static let selection = "window.getSelection().toString()"
}

// MARK: - Templates

/// The scripts as the framework writes them for ids and selectors other
/// than the app's, spelled out piece by piece.
private enum Template {

    static func filterPair(_ t: EnhanceDarkModeStrength) -> String {
        let tag = t.filterTag
        let fwd = t.svgTableValues
        let rev = t.svgReverseTableValues
        return #"<filter id="_gi_\#(tag)" color-interpolation-filters="sRGB"><feComponentTransfer>"#
            + #"<feFuncR type="table" tableValues="\#(fwd)"/><feFuncG type="table" tableValues="\#(fwd)"/>"#
            + #"<feFuncB type="table" tableValues="\#(fwd)"/></feComponentTransfer></filter>"#
            + #"<filter id="_gi_r_\#(tag)" color-interpolation-filters="sRGB"><feComponentTransfer>"#
            + #"<feFuncR type="table" tableValues="\#(rev)"/><feFuncG type="table" tableValues="\#(rev)"/>"#
            + #"<feFuncB type="table" tableValues="\#(rev)"/></feComponentTransfer></filter>"#
    }

    static var svgFilters: String {
        EnhanceDarkModeStrength.allTiers.map(filterPair).joined()
    }

    static func revert(_ t: EnhanceDarkModeStrength) -> String {
        "filter:url(#_gi_r_\(t.filterTag)) hue-rotate(180deg)"
    }

    /// A fragment page's injection with the app's ids and `preserved` as
    /// the colour-preserving selectors.
    static func fragmentInjection(activating tier: EnhanceDarkModeStrength, preserved: [String]) -> String {
        var css = ""
        for t in EnhanceDarkModeStrength.allTiers {
            let sel = #"html[data-enhance="\#(t.filterTag)"] #_omdict_content"#
            css += "\(sel){filter:url(#_gi_\(t.filterTag)) hue-rotate(180deg);background:#fff !important;color:#000 !important}"
            css += "\(sel) img,\(sel) video,\(sel) svg:not(#_omdict_svg),\(sel) picture{\(revert(t))}"
            for p in preserved { css += "\(sel) \(p){display:inline-block;\(revert(t))}" }
        }
        return #"(function(){var c=document.getElementById('_omdict_content');"#
            + #"if(!c){c=document.createElement('div');c.id='_omdict_content';"#
            + #"while(document.body.firstChild)c.appendChild(document.body.firstChild);"#
            + #"document.body.insertBefore(c,document.body.firstChild);}"#
            + #"var svg=document.getElementById('_omdict_svg');"#
            + #"if(!svg){svg=document.createElementNS('http://www.w3.org/2000/svg','svg');svg.id='_omdict_svg';"#
            + #"svg.setAttribute('style','position:absolute;width:0;height:0;overflow:hidden');c.insertBefore(svg,c.firstChild);}"#
            + "svg.innerHTML='\(svgFilters)';"
            + #"var s=document.getElementById('_omdict_invert');"#
            + #"if(!s){s=document.createElement('style');s.id='_omdict_invert';document.head.appendChild(s);}"#
            + "s.textContent='\(css)';"
            + "document.documentElement.setAttribute('data-enhance','\(tier.filterTag)');})();"
    }

    /// A document's injection with `.standard` ids.
    static func documentInjection(activating tier: EnhanceDarkModeStrength, rootLookup: String,
                                  preserved: [String]) -> String {
        var css = ""
        for t in EnhanceDarkModeStrength.allTiers {
            let html = #"html[data-enhance="\#(t.filterTag)"]"#
            let root = html + " [data-_padreader_filter_style-root]"
            let gray = t.floorGrayLevel
            css += "\(html){background:rgb(\(gray),\(gray),\(gray)) !important}"
            css += "\(root){filter:url(#_gi_\(t.filterTag)) hue-rotate(180deg);background:#fff !important;color:#000 !important}"
            css += "\(root) img,\(root) video,\(root) svg:not(#_padreader_filter_graphics),\(root) picture{\(revert(t))}"
            for p in preserved { css += "\(root) \(p){display:inline-block;\(revert(t))}" }
        }
        return "(function(){var r=\(rootLookup);if(!r)r=document.body;"
            + #"if(r)r.setAttribute('data-_padreader_filter_style-root','');"#
            + #"var svg=document.getElementById('_padreader_filter_graphics');"#
            + #"if(!svg){svg=document.createElementNS('http://www.w3.org/2000/svg','svg');svg.id='_padreader_filter_graphics';"#
            + #"svg.setAttribute('style','position:absolute;width:0;height:0;overflow:hidden');document.documentElement.appendChild(svg);}"#
            + "svg.innerHTML='\(svgFilters)';"
            + #"var s=document.getElementById('_padreader_filter_style');"#
            + #"if(!s){s=document.createElement('style');s.id='_padreader_filter_style';document.head.appendChild(s);}"#
            + "s.textContent='\(css)';"
            + "document.documentElement.setAttribute('data-enhance','\(tier.filterTag)');})();"
    }

    static let documentRemoval = """
    (function(){
        document.documentElement.removeAttribute('data-enhance');
        var s = document.getElementById('_padreader_filter_style');
        if (s) s.remove();
        var svg = document.getElementById('_padreader_filter_graphics');
        if (svg) svg.remove();
        document.querySelectorAll('[data-_padreader_filter_style-root]').forEach(function(e) { e.removeAttribute('data-_padreader_filter_style-root'); });
    })();
    """
}

// MARK: - Tests

@Suite
struct PageViewScriptsTests {

    /// The app's page ids.
    static let appIDs = PageDOMIDs(
        content: "_omdict_content",
        find: "_omdict_find",
        filterGraphics: "_omdict_svg",
        filterStyle: "_omdict_invert"
    )

    static let sampleRootLookup =
        #"(function() { try { return document.querySelector('main[data-part=\'text\']'); } catch (e) { return null; } })()"#
    static let bodyRootLookup =
        #"(function() { try { return document.querySelector('body'); } catch (e) { return null; } })()"#

    // MARK: Fragment pages, byte for byte

    @Test("A fragment page's injection is the app's, byte for byte", arguments: EnhanceDarkModeStrength.allTiers)
    func fragmentInjection(tier: EnhanceDarkModeStrength) {
        let script = PageViewScripts.injectColorFilter(
            activating: tier, markup: .fragment, ids: Self.appIDs, colorPreservingSelectors: [".dir"]
        )
        #expect(script == Transcribed.injection(activating: tier))
        #expect(script == Template.fragmentInjection(activating: tier, preserved: [".dir"]))
    }

    @Test("Switching tiers, and turning the filter off, is the app's script")
    func tiers() {
        for tier in EnhanceDarkModeStrength.allTiers {
            #expect(PageViewScripts.setFilterTier(tier) == Transcribed.tier(tier))
        }
        #expect(PageViewScripts.setFilterTier(nil) == Transcribed.tier(nil))
        #expect(PageViewScripts.setFilterTier(.bright) == "document.documentElement.setAttribute('data-enhance','p1')")
        #expect(PageViewScripts.setFilterTier(nil) == "document.documentElement.removeAttribute('data-enhance')")
    }

    @Test("A fragment page's removal is the app's, byte for byte")
    func fragmentRemoval() {
        #expect(PageViewScripts.removeColorFilter(markup: .fragment, ids: Self.appIDs) == Transcribed.removal)
    }

    @Test("Zoom is the app's script", arguments: [50, 100, 125, 200])
    func zoom(level: Int) {
        #expect(PageViewScripts.bodyFontSize(percent: level) == Transcribed.zoom(level))
    }

    @Test("Anchor ids go in as JSON strings, as in the app", arguments: [
        "plain", "it's", #"say "hi""#, #"back\slash"#, "</script>", "#part2", "bank \u{00B7} n.",
    ])
    func anchor(id: String) throws {
        let script = try #require(PageViewScripts.scrollToAnchor(id))
        #expect(script == Transcribed.anchor(id))
    }

    @Test("Anchor scripts escape what JSON escapes")
    func anchorEscapes() throws {
        let script = try #require(PageViewScripts.scrollToAnchor(#"a"b\c</d"#))
        #expect(script.hasSuffix(#"})("a\"b\\c<\/d");"#))
    }

    @Test("The find calls are the app's")
    func findCalls() {
        #expect(PageViewScripts.highlight("it's") == Transcribed.highlight("it's"))
        #expect(PageViewScripts.highlight("it's") == #"highlightKeyword('it\'s')"#)
        #expect(PageViewScripts.highlight("bob") == "highlightKeyword('bob')")
        #expect(PageViewScripts.clearHighlights == Transcribed.clear)
        #expect(PageViewScripts.selectedText == Transcribed.selection)
    }

    // MARK: Colour-preserving selectors

    @Test("Each colour-preserving selector gets one rule per tier, in order")
    func preservedSelectors() {
        let none = PageViewScripts.injectColorFilter(
            activating: .standard, markup: .fragment, ids: Self.appIDs, colorPreservingSelectors: []
        )
        #expect(none == Template.fragmentInjection(activating: .standard, preserved: []))
        #expect(!none.contains("display:inline-block"))

        let two = PageViewScripts.injectColorFilter(
            activating: .standard, markup: .fragment, ids: Self.appIDs, colorPreservingSelectors: [".flag", "td > .mark"]
        )
        #expect(two == Template.fragmentInjection(activating: .standard, preserved: [".flag", "td > .mark"]))
        #expect(PageHTMLRendererGoldenTests.count("display:inline-block", in: two) == 14)
        if let first = two.range(of: #"html[data-enhance="0"] #_omdict_content .flag{"#),
           let second = two.range(of: #"html[data-enhance="0"] #_omdict_content td > .mark{"#) {
            #expect(first.upperBound <= second.lowerBound)
        } else {
            Issue.record("A colour-preserving rule is missing")
        }
    }

    // MARK: Escaping ids

    static let oddIDs = PageDOMIDs(content: "c'1", find: "f", filterGraphics: #"g\h"#, filterStyle: "s t")

    @Test("Ids are JavaScript-escaped in strings and CSS-escaped in selectors")
    func oddIDsInFragment() {
        let script = PageViewScripts.injectColorFilter(
            activating: .standard, markup: .fragment, ids: Self.oddIDs, colorPreservingSelectors: []
        )
        #expect(script.contains(#"var c=document.getElementById('c\'1');"#))
        #expect(script.contains(#"c.id='c\'1';"#))
        #expect(script.contains(#"var svg=document.getElementById('g\\h');"#))
        #expect(script.contains(#"svg.id='g\\h';"#))
        #expect(script.contains(#"var s=document.getElementById('s t');"#))
        // `c'1` as a CSS identifier is `c\'1`, written into a JavaScript string.
        #expect(script.contains(#"html[data-enhance="0"] #c\\\'1{"#))
        // `g\h` as a CSS identifier is `g\\h`, written into a JavaScript string.
        #expect(script.contains(#"svg:not(#g\\\\h)"#))

        let removal = PageViewScripts.removeColorFilter(markup: .fragment, ids: Self.oddIDs)
        #expect(removal.contains(#"document.getElementById('s t');"#))
        #expect(removal.contains(#"document.getElementById('g\\h');"#))
    }

    @Test("The root attribute is JavaScript-escaped in strings and CSS-escaped in selectors")
    func oddIDsInDocument() {
        let script = PageViewScripts.injectColorFilter(
            activating: .standard, markup: .document(rootSelector: "main"), ids: Self.oddIDs, colorPreservingSelectors: []
        )
        #expect(PageViewScripts.rootAttribute(ids: Self.oddIDs) == "data-s t-root")
        #expect(script.contains(#"if(r)r.setAttribute('data-s t-root','');"#))
        #expect(script.contains(#"html[data-enhance="0"] [data-s\\ t-root]{"#))
        #expect(script.contains(#"svg:not(#g\\\\h)"#))
        let removal = PageViewScripts.removeColorFilter(markup: .document(rootSelector: "main"), ids: Self.oddIDs)
        #expect(removal.contains(#"document.querySelectorAll('[data-s\\ t-root]').forEach(function(e) { e.removeAttribute('data-s t-root'); });"#))
    }

    // MARK: Documents

    @Test("A document's injection follows the template", arguments: EnhanceDarkModeStrength.allTiers)
    func documentInjection(tier: EnhanceDarkModeStrength) {
        let selector = FakeReferenceDomain.samplePageRootSelector
        let script = PageViewScripts.injectColorFilter(
            activating: tier, markup: .document(rootSelector: selector), ids: .standard, colorPreservingSelectors: [".dir"]
        )
        #expect(script == Template.documentInjection(activating: tier, rootLookup: Self.sampleRootLookup, preserved: [".dir"]))
        #expect(PageHTMLRenderer.documentRootLookup(selector) == Self.sampleRootLookup)
        #expect(script.hasPrefix("(function(){var r=" + PageHTMLRenderer.documentRootLookup(selector) + ";"))
    }

    @Test("A document's injection paints the html element with each tier's floor")
    func documentFloor() {
        let script = PageViewScripts.injectColorFilter(
            activating: .standard, markup: .document, ids: .standard, colorPreservingSelectors: []
        )
        #expect(script.contains(#"html[data-enhance="n3"]{background:rgb(22,22,22) !important}"#))
        #expect(script.contains(#"html[data-enhance="0"]{background:rgb(28,28,28) !important}"#))
        #expect(script.contains(#"html[data-enhance="p3"]{background:rgb(34,34,34) !important}"#))
        #expect(!script.contains("_padreader_content"))
        #expect(!script.contains("document.body.insertBefore"))
    }

    @Test("An empty root selector means the body")
    func emptyRootSelector() {
        let script = PageViewScripts.injectColorFilter(
            activating: .dim, markup: .document(rootSelector: ""), ids: .standard, colorPreservingSelectors: []
        )
        #expect(script == Template.documentInjection(activating: .dim, rootLookup: Self.bodyRootLookup, preserved: []))
        #expect(PageHTMLRenderer.documentRootLookup("") == Self.bodyRootLookup)
        #expect(PageHTMLRenderer.documentRootLookup("") == PageHTMLRenderer.documentRootLookup("body"))
    }

    @Test("The find script and the filter look up a document's root the same way")
    func sameRootLookup() {
        let selector = FakeReferenceDomain.samplePageRootSelector
        let page = PageHTMLRenderer.page(
            FakeReferenceDomain.samplePageDocument, as: .document(rootSelector: selector),
            style: PageHTMLRendererTests.style
        )
        #expect(page.contains("var content = " + PageHTMLRenderer.documentRootLookup(selector) + ";"))
    }

    @Test("A document's removal follows the template")
    func documentRemoval() {
        let removal = PageViewScripts.removeColorFilter(
            markup: .document(rootSelector: FakeReferenceDomain.samplePageRootSelector), ids: .standard
        )
        #expect(removal == Template.documentRemoval)
        #expect(PageViewScripts.rootAttribute(ids: .standard) == "data-_padreader_filter_style-root")
    }

    // MARK: CSS text

    @Test("CSS identifiers are escaped as CSS.escape does", arguments: [
        ("_padreader_content", "_padreader_content"),
        ("a b", #"a\ b"#),
        ("1x", #"\31 x"#),
        ("-", #"\-"#),
        ("-1", #"-\31 "#),
        ("a'b", #"a\'b"#),
        ("\u{0001}", #"\1 "#),
        ("\u{0000}a", "\u{FFFD}a"),
        ("a\u{007F}", #"a\7f "#),
        ("--x", "--x"),
        ("\u{00E9}t\u{00E9}", "\u{00E9}t\u{00E9}"),
    ])
    func cssEscapes(input: String, expected: String) {
        #expect(PageViewScripts.cssEscapedIdentifier(input) == expected)
    }

    @Test("One complex selector passes; a list or nothing does not")
    func singleComplexSelector() {
        for selector in [".dir", "a > b", ":is(.a, .b)", "[title='a,b']", #"[title="a,b"]"#, #".a\,b"#] {
            #expect(PageViewScripts.isSingleComplexSelector(selector), "\(selector)")
        }
        for selector in [".a, .b", "", "  ", "a,", ":is(.a) , b"] {
            #expect(!PageViewScripts.isSingleComplexSelector(selector), "\(selector)")
        }
    }
}
