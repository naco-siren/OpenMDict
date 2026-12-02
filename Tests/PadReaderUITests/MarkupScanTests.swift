import Testing
import Foundation
@testable import PadReaderUI

/// Checks the tag list `MarkupScan` reads from a document against what the
/// browser's tokenizer reads, on its own rather than through the renderer.
@Suite
struct MarkupScanTests {

    /// The tags of `document` as `name` or `/name`.
    static func names(_ document: String) -> [String] {
        MarkupScan(document).tags.map { ($0.isEnd ? "/" : "") + $0.name }
    }

    static func attributes(_ tag: String) -> [String] {
        MarkupScan(tag).tags.first.map { tag in
            tag.attributes.map { $0.name + ($0.value.map { "=[" + $0 + "]" } ?? "") }
        } ?? []
    }

    @Test("Tags are listed in order with lowercased names; markup that is not a tag is skipped", arguments: [
        ("<HTML lang=en><Head><TITLE>T</TITLE></head><body>b</body></html>",
         ["html", "head", "title", "/title", "/head", "body", "/body", "/html"]),
        // Comments, including the short forms and `--!>`.
        ("<!-- <a> --><!--><b><!---><c><!-- --!><d><!-- -- <e> -->",
         ["b", "c", "d"]),
        // Bogus comments end at the first '>'.
        ("<?x <a> ?><!x <b>><![CDATA[ <c> ]]></ 3 <d>><e></><f>",
         ["e", "f"]),
        // Attribute values, quoted, may hold '>' and tags.
        (#"<a x="<b>" y='</a>' z=c>d<e>"#,
         ["a", "e"]),
        // Text, not tags.
        ("a < b <3 <> </ <=", []),
        // Raw text runs to its own end tag, in any letter case.
        ("<title><a></TITLE ><textarea></title></textarea><style><a></style/><b>",
         ["title", "/title", "textarea", "/textarea", "style", "/style", "b"]),
        ("<xmp><a></xmp><iframe><a></iframe><noembed><a></noembed><noframes><a></noframes><noscript><a></noscript><b>",
         ["xmp", "/xmp", "iframe", "/iframe", "noembed", "/noembed", "noframes", "/noframes", "noscript", "/noscript", "b"]),
        // An end tag name must end at whitespace, '/' or '>'.
        ("<style></styles><a></style><b>", ["style", "/style", "b"]),
        // Everything after plaintext is text.
        ("<a><plaintext></plaintext><b>", ["a", "plaintext"]),
        // Template content is not listed, at any depth.
        ("<a><template><b><template><c></template><d></template><e>", ["a", "template", "e"]),
        // A tag the document leaves unclosed is not a tag.
        ("<a><b x='>", ["a"]),
    ])
    func tagNames(document: String, expected: [String]) {
        #expect(Self.names(document) == expected)
    }

    @Test("Script text follows the escaped and double-escaped states", arguments: [
        ("<script>a</script><b>", ["script", "/script", "b"]),
        ("<script><!-- a </script><b>", ["script", "/script", "b"]),
        ("<script><!--<script></script>--></script><b>", ["script", "/script", "b"]),
        ("<script><!--<script></script>--><c></script><b>", ["script", "/script", "b"]),
        // `-->` leaves the escaped states; `<!-->` does so at once.
        ("<script><!-- --><script></script><b>", ["script", "/script", "b"]),
        ("<script><!--><script></script><b>", ["script", "/script", "b"]),
        // Only `<script` followed by a delimiter starts double escaping.
        ("<script><!--<scripts></script><b>", ["script", "/script", "b"]),
        ("<script><!--<SCRIPT/></script>--></script><b>", ["script", "/script", "b"]),
    ])
    func scriptStates(document: String, expected: [String]) {
        #expect(Self.names(document) == expected)
        // The closing tag listed is the last one before `<b>`.
        let scan = MarkupScan(document)
        let close = scan.firstEndTag("script")
        #expect(close?.range.location == (document as NSString).range(of: "</script><b>").location)
    }

    @Test("Attributes follow the browser's rules", arguments: [
        (#"<p A=1 b='2' c="3" d e=>"#, ["a=[1]", "b=[2]", "c=[3]", "d", "e=[]"]),
        (#"<p a = "x y" / d/>"#, ["a=[x y]", "d"]),
        // A quote opens a value only right after '='.
        (#"<meta charset="utf-8"">"#, ["charset=[utf-8]", "\""]),
        (#"<meta a=O'Brien b>"#, ["a=[O'Brien]", "b"]),
        (#"<meta a="1"b='2'>"#, ["a=[1]", "b=[2]"]),
        // The first character of a name may be '='.
        (#"<p =x y>"#, ["=x", "y"]),
        // Of several attributes with one name, the first counts.
        (#"<p x=1 X=2 x>"#, ["x=[1]"]),
    ])
    func attributeRules(tag: String, expected: [String]) {
        #expect(Self.attributes(tag) == expected)
    }

    @Test("Offsets count UTF-16 code units")
    func offsets() {
        let document = "\u{1F600}<a title=\"\u{00E9}\"><b>"
        let tags = MarkupScan(document).tags
        #expect(tags.map(\.range) == [NSRange(location: 2, length: 13), NSRange(location: 15, length: 3)])
        #expect(tags.first?.attributes.first?.value == "\u{00E9}")
    }

    @Test("Only a doctype before everything but whitespace and comments is honoured", arguments: [
        ("<!DOCTYPE html><p>", NSRange(location: 0, length: 15)),
        ("\u{FEFF} \n<!-- c --><?xml x?><!doctype html><p>", NSRange(location: 22, length: 15)),
        ("<!DOCTYPE a><!DOCTYPE b>", NSRange(location: 0, length: 12)),
        ("x<!DOCTYPE html>", nil),
        ("<p><!DOCTYPE html>", nil),
        (" \u{FEFF}<!DOCTYPE html>", nil),
    ])
    func doctype(document: String, expected: NSRange?) {
        #expect(MarkupScan(document).leadingDoctype == expected)
    }

    @Test("The reachable markup ends where something runs to the end of the document", arguments: [
        ("<a><b>", 6),
        ("<a><!-- x", 3),
        ("<a><? x", 3),
        ("<a><b x='>", 3),
        ("<a><style>x", 3),
        ("<a><script><!--<script></script>", 3),
        ("<a><plaintext><b>", 3),
        ("<a><template><b></template><c>", 30),
        ("<a><template><b><template></template><c>", 3),
        ("<a><template><style>", 3),
    ])
    func markupEnd(document: String, expected: Int) {
        #expect(MarkupScan(document).markupEnd == expected)
    }

    @Test("The head the browser builds ends at the first text or body element")
    func headContentEnd() {
        let document = "<html> <head>\n<title>t</title> <link><meta><template>x</template> <p>x"
        let scan = MarkupScan(document)
        #expect(scan.headContentEnd(from: 0) == (document as NSString).range(of: "<p>").location)
        let text = "<html><meta>  x<meta>"
        #expect(MarkupScan(text).headContentEnd(from: 0) == 14)
        #expect(MarkupScan("<html><meta>").headContentEnd(from: 0) == 12)
    }

    /// About a megabyte of each kind of markup that makes a naive pattern
    /// search quadratic, or makes it give up.
    static func hostileMarkup(_ kind: String) -> String {
        switch kind {
        case "unclosed tags": String(repeating: "<meta x ", count: 131_072)
        case "repeated attributes": "<head" + String(repeating: " a=b", count: 262_144) + "><title>T</title></head>"
        case "distinct attributes": "<p " + (0..<100_000).map { "a\($0) " }.joined() + ">"
        case "many tags": String(repeating: "<meta itemprop=x>", count: 61_681)
        case "escaped script": "<script>" + String(repeating: "<!--<script>-", count: 80_660)
        default: "<!--" + String(repeating: "-<!-", count: 262_144)
        }
    }

    /// One linear pass reads each kind well under the limit, even in a
    /// debug build.
    @Test("A megabyte of hostile markup reads in linear time", arguments: [
        "unclosed tags", "repeated attributes", "distinct attributes", "many tags", "escaped script", "unclosed comment",
    ])
    func linearTime(kind: String) {
        let document = Self.hostileMarkup(kind)
        let clock = ContinuousClock()
        let elapsed = clock.measure {
            let html = PageHTMLRenderer.page(
                "<html><head><title>T</title><style>p{}</style></head><body>" + document,
                as: .document, style: PageHTMLRendererTests.style,
                styling: .init(extraCSS: PageHTMLRendererTests.extraCSS)
            )
            #expect(html.contains("<style>p{}</style></head>    <style>\n" + PageHTMLRendererTests.extraCSS + "    </style>\n<body>"))
        }
        #expect(elapsed < .seconds(5))
    }
}
