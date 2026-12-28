//
//  PageViewScripts.swift
//  PadReaderUI
//
//  The JavaScript the page view evaluates in its web view: the zoom, the
//  colour filter for dark appearance, the jump to an anchor, and the calls
//  into the page's find script.
//
//  Everything here is plain string work on Foundation, so tests compare
//  the scripts directly. Values that come from outside the framework go
//  into the scripts escaped for the place they land: ids in JavaScript
//  strings through `PageHTMLRenderer.jsEscaped`, ids in CSS selectors
//  through `cssEscapedIdentifier` first.
//
//  Why two kinds of colour filter. A fragment page holds its content in an
//  element with the content id, so the filter recolours that element and
//  keeps its graphics inside it. A complete document has no such element
//  and its markup must stay as it is, so the filter marks the element the
//  find script searches with an attribute, recolours that element, keeps
//  its graphics outside it on the `html` element, and paints the `html`
//  element with the filter's darkest tone so the page around the content
//  matches it.
//

import Foundation
import PadReaderCore

enum PageViewScripts {

    // MARK: Zoom

    /// Sets the body's font size to `percent` per cent of its default.
    static func bodyFontSize(percent: Int) -> String {
        "document.body.style.fontSize = '\(percent)%';"
    }

    // MARK: Colour filter

    /// Adds the filters for every tier with their CSS rules, and turns on
    /// `tier`, in one script, so nothing runs between adding the filters
    /// and turning one on. Switching tiers later needs only
    /// `setFilterTier(_:)`.
    ///
    /// The filter inverts the content through a gamma curve (the tables of
    /// `EnhanceDarkModeStrength`) and rotates its hue back, so colours keep
    /// their hue and background levels stay apart. Images, video, pictures
    /// and inline SVG get the reverse filter, which restores their own
    /// colours. Each entry of `colorPreservingSelectors` is one complex
    /// selector naming further elements that get the reverse filter, such
    /// as emoji, which have colours of their own; the script writes it into
    /// the CSS as given.
    static func injectColorFilter(
        activating tier: EnhanceDarkModeStrength,
        markup: PageMarkup,
        ids: PageDOMIDs,
        colorPreservingSelectors: [String]
    ) -> String {
        let graphics = "#" + cssEscapedIdentifier(ids.filterGraphics)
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
            let active = "html[data-enhance=\"\(tag)\"]"
            let sel: String
            switch markup {
            case .fragment:
                sel = active + " #" + cssEscapedIdentifier(ids.content)
            case .document:
                let gray = t.floorGrayLevel
                css += "\(active){background:rgb(\(gray),\(gray),\(gray)) !important}"
                sel = active + " [" + cssEscapedIdentifier(rootAttribute(ids: ids)) + "]"
            }
            css += "\(sel){filter:url(#_gi_\(tag)) hue-rotate(180deg);background:#fff !important;color:#000 !important}"
                + "\(sel) img,\(sel) video,\(sel) svg:not(\(graphics)),\(sel) picture{\(revert)}"
            for preserved in colorPreservingSelectors {
                css += "\(sel) \(preserved){display:inline-block;\(revert)}"
            }
        }
        let filterGraphics = PageHTMLRenderer.jsEscaped(ids.filterGraphics)
        let filterStyle = PageHTMLRenderer.jsEscaped(ids.filterStyle)
        let makeGraphics = "if(!svg){svg=document.createElementNS('http://www.w3.org/2000/svg','svg');"
            + "svg.id='\(filterGraphics)';"
            + "svg.setAttribute('style','position:absolute;width:0;height:0;overflow:hidden');"
        let findRoot: String
        switch markup {
        case .fragment:
            // The content element exists in every page the renderer makes;
            // the wrapper is for a page that lacks it.
            let content = PageHTMLRenderer.jsEscaped(ids.content)
            findRoot = "var c=document.getElementById('\(content)');"
                + "if(!c){c=document.createElement('div');c.id='\(content)';"
                + "while(document.body.firstChild)c.appendChild(document.body.firstChild);"
                + "document.body.insertBefore(c,document.body.firstChild);}"
                + "var svg=document.getElementById('\(filterGraphics)');"
                + makeGraphics
                + "c.insertBefore(svg,c.firstChild);}"
        case .document(let rootSelector):
            // The element the find script searches, found once by the same
            // expression, so a selector that matches several elements tags
            // only the first. The graphics stay outside it, so the filter
            // never applies to its own definitions.
            let attribute = PageHTMLRenderer.jsEscaped(rootAttribute(ids: ids))
            findRoot = "var r=\(PageHTMLRenderer.documentRootLookup(rootSelector));"
                + "if(!r)r=document.body;"
                + "if(r)r.setAttribute('\(attribute)','');"
                + "var svg=document.getElementById('\(filterGraphics)');"
                + makeGraphics
                + "document.documentElement.appendChild(svg);}"
        }
        // `svgFilters` is generated above from tags, numbers and double
        // quotes only, so it goes into the single-quoted string as it is.
        return "(function(){"
            + findRoot
            + "svg.innerHTML='\(svgFilters)';"
            + "var s=document.getElementById('\(filterStyle)');"
            + "if(!s){s=document.createElement('style');s.id='\(filterStyle)';document.head.appendChild(s);}"
            + "s.textContent='\(PageHTMLRenderer.jsEscaped(css))';"
            + "document.documentElement.setAttribute('data-enhance','\(tier.filterTag)');"
            + "})();"
    }

    /// Turns on the rules of `tier`, or turns the filter off without
    /// removing it when `tier` is nil.
    static func setFilterTier(_ tier: EnhanceDarkModeStrength?) -> String {
        if let tier {
            return "document.documentElement.setAttribute('data-enhance','\(tier.filterTag)')"
        }
        return "document.documentElement.removeAttribute('data-enhance')"
    }

    /// Removes everything `injectColorFilter` added.
    static func removeColorFilter(markup: PageMarkup, ids: PageDOMIDs) -> String {
        let filterStyle = PageHTMLRenderer.jsEscaped(ids.filterStyle)
        let filterGraphics = PageHTMLRenderer.jsEscaped(ids.filterGraphics)
        var rootLine = ""
        if case .document = markup {
            let attribute = rootAttribute(ids: ids)
            let selector = PageHTMLRenderer.jsEscaped("[" + cssEscapedIdentifier(attribute) + "]")
            rootLine = "    document.querySelectorAll('\(selector)').forEach(function(e) {"
                + " e.removeAttribute('\(PageHTMLRenderer.jsEscaped(attribute))'); });\n"
        }
        return """
        (function(){
            document.documentElement.removeAttribute('data-enhance');
            var s = document.getElementById('\(filterStyle)');
            if (s) s.remove();
            var svg = document.getElementById('\(filterGraphics)');
            if (svg) svg.remove();
        \(rootLine)})();
        """
    }

    /// The attribute that marks the element a document's colour filter
    /// recolours.
    static func rootAttribute(ids: PageDOMIDs) -> String {
        "data-" + ids.filterStyle + "-root"
    }

    // MARK: Anchors

    /// Scrolls the element with the id `id` to the top. The id goes in as a
    /// JSON string, which is also a JavaScript string, so any character in
    /// it stays text. Nil when the id cannot be encoded.
    static func scrollToAnchor(_ id: String) -> String? {
        guard let data = try? JSONEncoder().encode(id),
              let argument = String(data: data, encoding: .utf8) else { return nil }
        return """
        (function(id) {
          var el = document.getElementById(id);
          if (el) el.scrollIntoView({behavior: 'smooth', block: 'start'});
        })(\(argument));
        """
    }

    // MARK: Find

    /// Calls the page's find script with `keyword`. Only single quotes are
    /// escaped.
    static func highlight(_ keyword: String) -> String {
        let escaped = keyword.replacingOccurrences(of: "'", with: "\\'")
        return "highlightKeyword('\(escaped)')"
    }

    /// Removes the find script's marks and highlight layer.
    static let clearHighlights = "highlightKeyword('')"

    /// The text of the current selection.
    static let selectedText = "window.getSelection().toString()"

    // MARK: CSS text

    /// `text` escaped as a CSS identifier, the way CSSOM's `CSS.escape`
    /// does it, so an id can go into a selector whatever it holds.
    static func cssEscapedIdentifier(_ text: String) -> String {
        let scalars = Array(text.unicodeScalars)
        var result = ""
        for (index, scalar) in scalars.enumerated() {
            let value = scalar.value
            let isDigit = (0x30...0x39).contains(value)
            if value == 0 {
                result.unicodeScalars.append("\u{FFFD}")
            } else if (0x01...0x1F).contains(value) || value == 0x7F
                        || (index == 0 && isDigit)
                        || (index == 1 && isDigit && scalars[0] == "-") {
                result += "\\" + String(value, radix: 16) + " "
            } else if index == 0 && scalars.count == 1 && scalar == "-" {
                result += "\\-"
            } else if value >= 0x80 || scalar == "-" || scalar == "_" || isDigit
                        || (0x41...0x5A).contains(value) || (0x61...0x7A).contains(value) {
                result.unicodeScalars.append(scalar)
            } else {
                result += "\\"
                result.unicodeScalars.append(scalar)
            }
        }
        return result
    }

    /// Whether `selector` is one complex selector: not empty, and with no
    /// comma outside parentheses, brackets and quotes. Selectors are
    /// joined into rules with a prefix, so a list would apply the prefix
    /// to its first selector only.
    static func isSingleComplexSelector(_ selector: String) -> Bool {
        guard !selector.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        var depth = 0
        var quote: Character?
        var escaping = false
        for character in selector {
            if escaping {
                escaping = false
            } else if character == "\\" {
                escaping = true
            } else if let open = quote {
                if character == open { quote = nil }
            } else if character == "\"" || character == "'" {
                quote = character
            } else if character == "(" || character == "[" {
                depth += 1
            } else if character == ")" || character == "]" {
                depth = max(0, depth - 1)
            } else if character == "," && depth == 0 {
                return false
            }
        }
        return true
    }
}
