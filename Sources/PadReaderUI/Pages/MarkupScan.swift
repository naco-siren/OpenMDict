//
//  MarkupScan.swift
//  PadReaderUI
//
//  Lists the tags of a complete HTML document in one pass, reading them
//  the way the browser's tokenizer does, without building a tree.
//
//  The pass skips what the browser does not read as tags: comments; bogus
//  comments such as `<?xml ...?>`, `<!x>` and `<![CDATA[...]]>`; attribute
//  values; the text of the elements whose contents the browser reads as
//  text (`script`, `style`, `title`, `textarea`, `xmp`, `iframe`,
//  `noembed`, `noframes`, and `noscript`, because page views run scripts);
//  and everything after `<plaintext>`. A script's text follows the
//  browser's escaped states, so a `</script>` inside `<!-- <script> ... -->`
//  does not end it. Tags inside a `template` element are read but not
//  listed, because template content is inert.
//
//  Foreign content is not modelled: inside `svg` and `math` the pass reads
//  markup as it would in HTML. There the browser reads a self-closing tag
//  as a complete element, a CDATA section as text, and the contents of
//  `style`, `script`, `title` and `template` elements as markup.
//
//  The pass is linear in the length of the document, so hostile or corrupt
//  input cannot make it slow. Offsets are in UTF-16 code units, so they
//  index the document as an NSString.
//

import Foundation

struct MarkupScan {

    /// A start or end tag the browser reads.
    struct Tag {
        /// The tag name, lowercased.
        let name: String
        /// From `<` through `>`.
        let range: NSRange
        let isEnd: Bool
        /// Lowercased names, and values as written, or nil for an attribute
        /// without a value. Of several attributes with one name, only the
        /// first is kept, as in the browser.
        let attributes: [(name: String, value: String?)]

        /// Whether the tag has an attribute named `name` and, when `value`
        /// is given, with exactly that value in any letter case.
        func has(_ name: String, value: String? = nil) -> Bool {
            attributes.contains { attribute in
                attribute.name == name && (value == nil || attribute.value?.lowercased() == value)
            }
        }
    }

    /// The document as given.
    let original: NSString
    /// The tags outside template content, in document order.
    let tags: [Tag]
    /// The doctype the browser honours: one that comes first in the
    /// document, after nothing but a byte order mark, whitespace, comments
    /// and bogus comments such as `<?xml ...?>`.
    let leadingDoctype: NSRange?
    /// Where each run of text outside template content first has a
    /// character other than whitespace.
    let textStarts: [Int]
    /// Where the markup that reaches the document ends: the start of a
    /// `<plaintext>` tag, of an outermost template element that is never
    /// closed, or of a comment, tag or raw-text element that runs to the
    /// end of the document; otherwise the end of the document.
    let markupEnd: Int

    init(_ document: String) {
        original = document as NSString
        var tokenizer = Tokenizer(units: Array(document.utf16))
        tokenizer.run()
        tags = tokenizer.tags
        leadingDoctype = tokenizer.leadingDoctype
        textStarts = tokenizer.textStarts
        markupEnd = tokenizer.markupEnd ?? original.length
    }

    var length: Int { original.length }

    /// 1 when the document starts with a byte order mark, so that text
    /// added at the start goes after it; otherwise 0.
    var byteOrderMarkLength: Int {
        length > 0 && original.character(at: 0) == 0xFEFF ? 1 : 0
    }

    /// The first start tag named `name` that starts at or after `offset`.
    func firstStartTag(_ name: String, from offset: Int = 0) -> Tag? {
        tags.first { !$0.isEnd && $0.name == name && $0.range.location >= offset }
    }

    /// The first end tag named `name` that starts at or after `offset`.
    func firstEndTag(_ name: String, from offset: Int = 0) -> Tag? {
        tags.first { $0.isEnd && $0.name == name && $0.range.location >= offset }
    }

    /// Elements that may stand in a head. Text other than whitespace, or a
    /// start tag of any other element, ends the head the browser builds.
    static let headElements: Set<String> = [
        "html", "head", "base", "basefont", "bgsound", "link", "meta",
        "noframes", "noscript", "script", "style", "template", "title",
    ]

    /// The offset of the first text or start tag at or after `offset` that
    /// ends the head the browser builds, or the end of the markup.
    func headContentEnd(from offset: Int) -> Int {
        let text = textStarts.first { $0 >= offset } ?? markupEnd
        let tag = tags.first {
            !$0.isEnd && $0.range.location >= offset && !Self.headElements.contains($0.name)
        }?.range.location ?? markupEnd
        return min(text, tag, markupEnd)
    }
}

// MARK: - Tokenizer

private let lessThan = UInt16(UInt8(ascii: "<"))
private let greaterThan = UInt16(UInt8(ascii: ">"))
private let slash = UInt16(UInt8(ascii: "/"))
private let equals = UInt16(UInt8(ascii: "="))
private let exclamation = UInt16(UInt8(ascii: "!"))
private let question = UInt16(UInt8(ascii: "?"))
private let hyphen = UInt16(UInt8(ascii: "-"))
private let doubleQuote = UInt16(UInt8(ascii: "\""))
private let singleQuote = UInt16(UInt8(ascii: "'"))
private let byteOrderMark: UInt16 = 0xFEFF

private func isWhitespace(_ unit: UInt16) -> Bool {
    unit == 0x20 || unit == 0x09 || unit == 0x0A || unit == 0x0C || unit == 0x0D
}

private func isASCIILetter(_ unit: UInt16) -> Bool {
    (0x41...0x5A).contains(unit) || (0x61...0x7A).contains(unit)
}

private func lowercasedASCII(_ unit: UInt16) -> UInt16 {
    (0x41...0x5A).contains(unit) ? unit + 0x20 : unit
}

private struct Tokenizer {

    /// Elements whose contents the browser reads as text up to their own
    /// end tag. `script` has states of its own.
    static let rawTextElements: Set<String> = [
        "style", "title", "textarea", "xmp", "iframe", "noembed", "noframes", "noscript",
    ]

    let units: [UInt16]
    var tags: [MarkupScan.Tag] = []
    var leadingDoctype: NSRange?
    var textStarts: [Int] = []
    var markupEnd: Int?

    /// How many template elements are open, and where the outermost one
    /// starts.
    private var templateDepth = 0
    private var templateStart = 0
    /// Whether anything but whitespace, comments and a leading byte order
    /// mark has come; a doctype after that is not honoured.
    private var pastProlog = false

    init(units: [UInt16]) {
        self.units = units
    }

    private var count: Int { units.count }

    mutating func run() {
        var index = 0
        var inText = false
        while index < count {
            let unit = units[index]
            if unit == lessThan, let next = markup(at: index) {
                inText = false
                index = next
                continue
            }
            if !isWhitespace(unit) && !(index == 0 && unit == byteOrderMark) {
                if !inText && templateDepth == 0 { textStarts.append(index) }
                inText = true
                pastProlog = true
            }
            index += 1
        }
        if templateDepth > 0 { markEnd(at: templateStart) }
    }

    /// Records that the markup reaching the document ends at `offset` or
    /// before.
    private mutating func markEnd(at offset: Int) {
        markupEnd = min(markupEnd ?? offset, offset)
    }

    /// Reads the markup that starts with the `<` at `index` and returns
    /// where reading goes on, or nil when the `<` is text.
    private mutating func markup(at index: Int) -> Int? {
        guard index + 1 < count else { return nil }
        let next = units[index + 1]
        if next == exclamation {
            if hasPrefix("<!--", at: index) {
                return closed(commentEnd(from: index + 4), from: index)
            }
            if hasPrefix("doctype", at: index + 2, caseInsensitive: true) {
                let end = closed(bogusCommentEnd(from: index + 2), from: index)
                if !pastProlog {
                    leadingDoctype = NSRange(location: index, length: end - index)
                }
                pastProlog = true
                return end
            }
            return closed(bogusCommentEnd(from: index + 2), from: index)
        }
        if next == question {
            return closed(bogusCommentEnd(from: index + 1), from: index)
        }
        if next == slash {
            guard index + 2 < count else { return nil }
            let first = units[index + 2]
            if first == greaterThan { return index + 3 }
            if !isASCIILetter(first) { return closed(bogusCommentEnd(from: index + 2), from: index) }
            return tag(at: index, nameStart: index + 2, isEnd: true)
        }
        guard isASCIILetter(next) else { return nil }
        return tag(at: index, nameStart: index + 1, isEnd: false)
    }

    /// `end`, or, when the construct that starts at `start` runs to the
    /// end of the document, the end of the document.
    private mutating func closed(_ end: Int?, from start: Int) -> Int {
        if let end { return end }
        markEnd(at: start)
        return count
    }

    /// Reads the tag at `index` and the text of a raw-text element it
    /// starts. A tag the document leaves unclosed is not a tag.
    private mutating func tag(at index: Int, nameStart: Int, isEnd: Bool) -> Int {
        pastProlog = true
        guard let (end, name, attributes) = parseTag(nameStart: nameStart, keepAttributes: !isEnd) else {
            return closed(nil, from: index)
        }
        if templateDepth == 0 {
            tags.append(MarkupScan.Tag(
                name: name, range: NSRange(location: index, length: end - index),
                isEnd: isEnd, attributes: attributes
            ))
        }
        if isEnd {
            if name == "template" && templateDepth > 0 { templateDepth -= 1 }
            return end
        }
        switch name {
        case "template":
            if templateDepth == 0 { templateStart = index }
            templateDepth += 1
            return end
        case "script":
            return closed(scriptEnd(from: end), from: index)
        case "plaintext":
            return closed(nil, from: index)
        case _ where Self.rawTextElements.contains(name):
            return closed(endTag(named: name, from: end), from: index)
        default:
            return end
        }
    }

    /// Parses a tag whose name starts at `nameStart`, following the
    /// browser's attribute rules: a quote opens a value only after `=`.
    /// Returns where the tag ends, past its `>`, or nil when the document
    /// ends first.
    private func parseTag(
        nameStart: Int, keepAttributes: Bool
    ) -> (end: Int, name: String, attributes: [(name: String, value: String?)])? {
        var index = nameStart
        while index < count, !isWhitespace(units[index]), units[index] != slash, units[index] != greaterThan {
            index += 1
        }
        let name = lowercased(nameStart..<index)
        var attributes: [(name: String, value: String?)] = []
        var seen: Set<String> = []
        while index < count {
            let unit = units[index]
            if isWhitespace(unit) || unit == slash {
                index += 1
                continue
            }
            if unit == greaterThan {
                return (index + 1, name, attributes)
            }
            // An attribute name; its first character may be anything,
            // even `=`.
            let attributeStart = index
            index += 1
            while index < count, !isWhitespace(units[index]), units[index] != slash,
                  units[index] != greaterThan, units[index] != equals {
                index += 1
            }
            let attributeEnd = index
            while index < count, isWhitespace(units[index]) { index += 1 }
            var valueRange: Range<Int>?
            if index < count, units[index] == equals {
                index += 1
                while index < count, isWhitespace(units[index]) { index += 1 }
                guard index < count else { return nil }
                let first = units[index]
                if first == doubleQuote || first == singleQuote {
                    let valueStart = index + 1
                    index = valueStart
                    while index < count, units[index] != first { index += 1 }
                    guard index < count else { return nil }
                    valueRange = valueStart..<index
                    index += 1
                } else {
                    let valueStart = index
                    while index < count, !isWhitespace(units[index]), units[index] != greaterThan {
                        index += 1
                    }
                    valueRange = valueStart..<index
                }
            }
            if keepAttributes {
                let attributeName = lowercased(attributeStart..<attributeEnd)
                if seen.insert(attributeName).inserted {
                    attributes.append((attributeName, valueRange.map { String(decoding: units[$0], as: UTF16.self) }))
                }
            }
        }
        return nil
    }

    private func lowercased(_ range: Range<Int>) -> String {
        String(decoding: units[range].map(lowercasedASCII), as: UTF16.self)
    }

    private func hasPrefix(_ prefix: String, at index: Int, caseInsensitive: Bool = false) -> Bool {
        var position = index
        for expected in prefix.utf16 {
            guard position < count else { return false }
            let unit = units[position]
            guard (caseInsensitive ? lowercasedASCII(unit) : unit) == expected else { return false }
            position += 1
        }
        return true
    }

    /// Where a comment whose text starts at `start` ends, past its closing
    /// delimiter; nil when it is never closed. `<!-->` and `<!--->` are
    /// complete comments, as in the browser.
    private func commentEnd(from start: Int) -> Int? {
        if hasPrefix(">", at: start) { return start + 1 }
        if hasPrefix("->", at: start) { return start + 2 }
        var index = start
        while index < count {
            if units[index] == hyphen {
                if hasPrefix("-->", at: index) { return index + 3 }
                if hasPrefix("--!>", at: index) { return index + 4 }
            }
            index += 1
        }
        return nil
    }

    /// Where a bogus comment or a doctype ends: past the first `>` at or
    /// after `start`; nil when there is none.
    private func bogusCommentEnd(from start: Int) -> Int? {
        var index = start
        while index < count, units[index] != greaterThan { index += 1 }
        return index < count ? index + 1 : nil
    }

    /// Whether an end tag named `name`, followed by whitespace, `/` or `>`,
    /// starts at `index`.
    private func isEndTag(_ name: String, at index: Int) -> Bool {
        guard units[index] == lessThan, index + 1 < count, units[index + 1] == slash,
              hasPrefix(name, at: index + 2, caseInsensitive: true) else { return false }
        let after = index + 2 + name.utf16.count
        guard after < count else { return false }
        let unit = units[after]
        return isWhitespace(unit) || unit == slash || unit == greaterThan
    }

    /// The offset of the first end tag named `name` at or after `start`.
    private func endTag(named name: String, from start: Int) -> Int? {
        var index = start
        while index < count {
            if units[index] == lessThan, isEndTag(name, at: index) { return index }
            index += 1
        }
        return nil
    }

    /// The offset of the end tag that closes a script whose text starts at
    /// `start`.
    ///
    /// `<!--` puts the text in the escaped state, where `-->` leaves it
    /// again. Inside that, `<script` puts it in the double-escaped state,
    /// where `</script>` returns to the escaped state instead of ending the
    /// element; old pages write scripts that way with `document.write`.
    private func scriptEnd(from start: Int) -> Int? {
        enum State { case data, escaped, doubleEscaped }
        var state = State.data
        var dashes = 0
        var index = start
        while index < count {
            let unit = units[index]
            switch state {
            case .data:
                if unit == lessThan {
                    if isEndTag("script", at: index) { return index }
                    if hasPrefix("<!--", at: index) {
                        state = .escaped
                        dashes = 2
                        index += 4
                        continue
                    }
                }
            case .escaped, .doubleEscaped:
                if unit == hyphen {
                    dashes += 1
                    index += 1
                    continue
                }
                if unit == greaterThan && dashes >= 2 {
                    state = .data
                } else if unit == lessThan {
                    if state == .escaped && isEndTag("script", at: index) { return index }
                    if state == .escaped && isScriptTag(at: index + 1) {
                        state = .doubleEscaped
                        dashes = 0
                        index += 7
                        continue
                    }
                    if state == .doubleEscaped && hasPrefix("/", at: index + 1) && isScriptTag(at: index + 2) {
                        state = .escaped
                        dashes = 0
                        index += 8
                        continue
                    }
                }
            }
            dashes = 0
            index += 1
        }
        return nil
    }

    /// Whether `script` followed by whitespace, `/` or `>` starts at
    /// `index`, in any letter case.
    private func isScriptTag(at index: Int) -> Bool {
        guard hasPrefix("script", at: index, caseInsensitive: true), index + 6 < count else { return false }
        let unit = units[index + 6]
        return isWhitespace(unit) || unit == slash || unit == greaterThan
    }
}
