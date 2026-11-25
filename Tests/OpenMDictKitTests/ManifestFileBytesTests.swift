import Testing
import Foundation
@testable import OpenMDictKit

/// Pins the bytes of `manifest.json` as `DictManifest.makeFileEncoder()`
/// writes them and what `DictManifest.makeFileDecoder()` accepts.
///
/// The expected strings below were not written by hand: they are the output
/// of the encoder on the machine these tests were written on (Apple Swift
/// 6.3.2, macOS 26.7.1), read through and then pasted. They are compared as
/// bytes, never as `String`s, because `String ==` treats canonically
/// equivalent text as equal and would hide a change in normalisation.
@Suite("manifest.json bytes")
struct ManifestFileBytesTests {

    typealias Entry = DictManifest.ResourceEntry

    /// 2023-11-14T22:13:20Z
    static let t0 = Date(timeIntervalSince1970: 1_700_000_000)
    /// 1970-01-01T00:00:00Z
    static let epoch = Date(timeIntervalSince1970: 0)
    /// 2024-02-29T12:34:56Z
    static let leapDay = Date(timeIntervalSince1970: 1_709_210_096)

    // MARK: Fixtures

    static let emptyLists = DictManifest(
        id: "0123abcd",
        mdx: .init(fileName: "Main.mdx", sizeBytes: 4096, importedAt: t0)
    )

    static let everyList = DictManifest(
        id: "feedface",
        mdx: .init(fileName: "Main.mdx", sizeBytes: 123_456_789_012, importedAt: t0),
        mdd: [
            Entry(fileName: "Main.mdd", hash: "aa11", sizeBytes: 834_391_632, importedAt: t0),
            Entry(fileName: "Main.1.mdd", hash: "bb22", sizeBytes: 0, importedAt: epoch),
        ],
        css: [Entry(fileName: "style.css", hash: "cc33", sizeBytes: 2048, importedAt: leapDay)],
        js: [Entry(fileName: "script.js", hash: "dd44", sizeBytes: 1, importedAt: t0)],
        fonts: [Entry(fileName: "Serif.woff2", hash: "ee55", sizeBytes: 65_536, importedAt: t0)]
    )

    /// Spaces, non-ASCII (CJK, Greek, an emoji, a decomposed accent), quotes,
    /// a backslash, a tab, `&` and `<`. The only slashes are in `id` and in a
    /// `hash`: a file name the app accepts never contains one, but the
    /// encoder's treatment of `/` is part of the format.
    static let awkwardNames = DictManifest(
        id: "a/b",
        mdx: .init(fileName: "My Dict (2nd ed.).mdx", sizeBytes: 1, importedAt: t0),
        mdd: [Entry(fileName: "漢字 辞典.mdd", hash: "h1", sizeBytes: 2, importedAt: t0)],
        css: [Entry(fileName: "say \"hi\" \\ back.css", hash: "h2", sizeBytes: 3, importedAt: t0)],
        js: [Entry(fileName: "cafe\u{301}🙂\ttab.js", hash: "h3", sizeBytes: 4, importedAt: t0)],
        fonts: [Entry(fileName: "Ελληνικά & <b>.ttf", hash: "h/4", sizeBytes: 5, importedAt: t0)]
    )

    // MARK: Golden strings (toolchain output, see the suite comment)

    /// Keys sorted, two-space indent, `" : "` between key and value, an empty
    /// array as `[`, an empty line, `]`, and no newline after the last `}`.
    static let emptyListsBytes = #"""
        {
          "css" : [

          ],
          "fonts" : [

          ],
          "id" : "0123abcd",
          "js" : [

          ],
          "mdd" : [

          ],
          "mdx" : {
            "fileName" : "Main.mdx",
            "importedAt" : "2023-11-14T22:13:20Z",
            "sizeBytes" : 4096
          }
        }
        """#

    /// Array elements keep their order; only keys are sorted.
    static let everyListBytes = #"""
        {
          "css" : [
            {
              "fileName" : "style.css",
              "hash" : "cc33",
              "importedAt" : "2024-02-29T12:34:56Z",
              "sizeBytes" : 2048
            }
          ],
          "fonts" : [
            {
              "fileName" : "Serif.woff2",
              "hash" : "ee55",
              "importedAt" : "2023-11-14T22:13:20Z",
              "sizeBytes" : 65536
            }
          ],
          "id" : "feedface",
          "js" : [
            {
              "fileName" : "script.js",
              "hash" : "dd44",
              "importedAt" : "2023-11-14T22:13:20Z",
              "sizeBytes" : 1
            }
          ],
          "mdd" : [
            {
              "fileName" : "Main.mdd",
              "hash" : "aa11",
              "importedAt" : "2023-11-14T22:13:20Z",
              "sizeBytes" : 834391632
            },
            {
              "fileName" : "Main.1.mdd",
              "hash" : "bb22",
              "importedAt" : "1970-01-01T00:00:00Z",
              "sizeBytes" : 0
            }
          ],
          "mdx" : {
            "fileName" : "Main.mdx",
            "importedAt" : "2023-11-14T22:13:20Z",
            "sizeBytes" : 123456789012
          }
        }
        """#

    /// `/` is written `\/`, `"` is `\"`, `\` is `\\`, a tab is `\t`.
    /// Non-ASCII text, `&` and `<` are written as they are, in UTF-8, and a
    /// decomposed accent stays decomposed (`e` followed by U+0301).
    static let awkwardNamesBytes = #"""
        {
          "css" : [
            {
              "fileName" : "say \"hi\" \\ back.css",
              "hash" : "h2",
              "importedAt" : "2023-11-14T22:13:20Z",
              "sizeBytes" : 3
            }
          ],
          "fonts" : [
            {
              "fileName" : "Ελληνικά & <b>.ttf",
              "hash" : "h\/4",
              "importedAt" : "2023-11-14T22:13:20Z",
              "sizeBytes" : 5
            }
          ],
          "id" : "a\/b",
          "js" : [
            {
              "fileName" : "cafe\#u{301}🙂\ttab.js",
              "hash" : "h3",
              "importedAt" : "2023-11-14T22:13:20Z",
              "sizeBytes" : 4
            }
          ],
          "mdd" : [
            {
              "fileName" : "漢字 辞典.mdd",
              "hash" : "h1",
              "importedAt" : "2023-11-14T22:13:20Z",
              "sizeBytes" : 2
            }
          ],
          "mdx" : {
            "fileName" : "My Dict (2nd ed.).mdx",
            "importedAt" : "2023-11-14T22:13:20Z",
            "sizeBytes" : 1
          }
        }
        """#

    static let goldenCases: [(name: String, manifest: DictManifest, bytes: String)] = [
        ("empty lists", emptyLists, emptyListsBytes),
        ("every list", everyList, everyListBytes),
        ("awkward names", awkwardNames, awkwardNamesBytes),
    ]

    // MARK: Helpers

    static func fileBytes(_ manifest: DictManifest) throws -> [UInt8] {
        Array(try DictManifest.makeFileEncoder().encode(manifest))
    }

    static func readFile(_ json: String) throws -> DictManifest {
        try DictManifest.makeFileDecoder().decode(DictManifest.self, from: Data(json.utf8))
    }

    /// How reading `json` ends: `"ok"`, or the `DecodingError` case, with the
    /// key for a missing key. Coding paths are left out: where Foundation
    /// anchors a bad date differs between its versions.
    static func readOutcome(_ json: String) -> String {
        do {
            _ = try readFile(json)
            return "ok"
        } catch let DecodingError.keyNotFound(key, _) {
            return "keyNotFound:\(key.stringValue)"
        } catch DecodingError.typeMismatch {
            return "typeMismatch"
        } catch DecodingError.valueNotFound {
            return "valueNotFound"
        } catch DecodingError.dataCorrupted {
            return "dataCorrupted"
        } catch {
            return "other"
        }
    }

    /// A file with only the required keys, and `date` as the main file's
    /// import date, inserted as written (the caller supplies the quotes).
    static func minimalFile(date: String) -> String {
        #"{"id":"x","mdx":{"fileName":"m.mdx","sizeBytes":1,"importedAt":"# + date + "}}"
    }

    static func manifest(importedAt date: Date) -> DictManifest {
        DictManifest(id: "x", mdx: .init(fileName: "m.mdx", sizeBytes: 1, importedAt: date))
    }

    // MARK: Bytes written

    @Test("Encoded bytes are exactly the golden bytes", arguments: 0..<3)
    func goldenBytes(index: Int) throws {
        let golden = Self.goldenCases[index]
        let written = try Self.fileBytes(golden.manifest)
        #expect(written == Array(golden.bytes.utf8), "\(golden.name)")
    }

    @Test("No trailing newline, and no byte order mark", arguments: 0..<3)
    func firstAndLastByte(index: Int) throws {
        let written = try Self.fileBytes(Self.goldenCases[index].manifest)
        #expect(written.first == UInt8(ascii: "{"))
        #expect(written.last == UInt8(ascii: "}"))
    }

    @Test("Encoding the same manifest twice gives the same bytes")
    func encodingIsDeterministic() throws {
        let first = try Self.fileBytes(Self.everyList)
        let second = try Self.fileBytes(Self.everyList)
        #expect(first == second)
    }

    // MARK: Round trip

    @Test("What is written is read back equal", arguments: 0..<3)
    func roundTrip(index: Int) throws {
        let manifest = Self.goldenCases[index].manifest
        let data = try DictManifest.makeFileEncoder().encode(manifest)
        let readBack = try DictManifest.makeFileDecoder().decode(DictManifest.self, from: data)
        #expect(readBack == manifest)
    }

    @Test("A golden file is read as its manifest and rewritten byte for byte", arguments: 0..<3)
    func goldenFileIsStableUnderRewrite(index: Int) throws {
        let golden = Self.goldenCases[index]
        let read = try Self.readFile(golden.bytes)
        #expect(read == golden.manifest)
        let rewritten = try Self.fileBytes(read)
        #expect(rewritten == Array(golden.bytes.utf8))
    }

    @Test("Compact JSON with keys in another order reads as the same manifest")
    func layoutDoesNotMatterOnRead() throws {
        let compact = #"{"mdx":{"sizeBytes":4096,"importedAt":"2023-11-14T22:13:20Z","fileName":"Main.mdx"},"mdd":[],"js":[],"id":"0123abcd","fonts":[],"css":[]}"#
        let read = try Self.readFile(compact)
        #expect(read == Self.emptyLists)
    }

    // MARK: Dates

    @Test("A fraction of a second is dropped on write, towards the earlier second",
          arguments: [0.25, 0.5, 0.999])
    func subSecondPrecisionIsLostOnWrite(fraction: Double) throws {
        let precise = Self.manifest(importedAt: Date(timeIntervalSince1970: 1_700_000_000 + fraction))
        let data = try DictManifest.makeFileEncoder().encode(precise)
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains(#""importedAt" : "2023-11-14T22:13:20Z""#))

        let readBack = try DictManifest.makeFileDecoder().decode(DictManifest.self, from: data)
        #expect(readBack.mdx.importedAt == Self.t0)
        #expect(readBack != precise)
    }

    @Test("Before 1970 a fraction is also dropped towards the earlier second")
    func subSecondBeforeEpoch() throws {
        let data = try DictManifest.makeFileEncoder().encode(Self.manifest(importedAt: Date(timeIntervalSince1970: -0.5)))
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains(#""importedAt" : "1969-12-31T23:59:59Z""#))
    }

    /// The app never writes such a file. What happens to one from elsewhere
    /// is decided by Foundation and differs between versions: where
    /// `JSONDecoder` parses `.iso8601` with `ISO8601DateFormatter`'s
    /// `.withInternetDateTime`, the string is refused and the whole file
    /// fails; on the machine these tests were written on (macOS 26.7.1) it is
    /// accepted and the fraction is kept. Both are pinned. Anything else —
    /// another error, or success with another instant — means the factory's
    /// settings changed.
    @Test("A date with fractional seconds: refused as corrupt, or read with its fraction")
    func fractionalSecondsOnRead() throws {
        let file = Self.minimalFile(date: #""2023-11-14T22:13:20.500Z""#)
        let outcome = Self.readOutcome(file)
        #expect(outcome == "ok" || outcome == "dataCorrupted")
        if outcome == "ok" {
            let read = try Self.readFile(file)
            #expect(read.mdx.importedAt == Date(timeIntervalSince1970: 1_700_000_000.5))
            // Saving it again drops the fraction.
            let rewritten = String(decoding: Data(try Self.fileBytes(read)), as: UTF8.self)
            #expect(rewritten.contains(#""importedAt" : "2023-11-14T22:13:20Z""#))
        }
    }

    @Test("A date with a UTC offset is read as the same instant and rewritten in UTC")
    func offsetDateOnRead() throws {
        let read = try Self.readFile(Self.minimalFile(date: #""2023-11-15T07:13:20+09:00""#))
        #expect(read.mdx.importedAt == Self.t0)
        let rewritten = String(decoding: Data(try Self.fileBytes(read)), as: UTF8.self)
        #expect(rewritten.contains(#""importedAt" : "2023-11-14T22:13:20Z""#))
    }

    @Test("Dates in any other form fail the whole file", arguments: [
        (#""2023-11-14T22:13:20""#, "dataCorrupted"),   // no zone
        (#""2023-11-14 22:13:20Z""#, "dataCorrupted"),  // space for T
        (#""2023-11-14""#, "dataCorrupted"),            // no time
        (#""""#, "dataCorrupted"),
        ("1700000000", "typeMismatch"),                 // seconds since 1970
        ("721692800.0", "typeMismatch"),                // JSONEncoder's default date form
    ])
    func otherDateFormsFail(date: String, expected: String) {
        #expect(Self.readOutcome(Self.minimalFile(date: date)) == expected)
    }

    // MARK: Leniency on read

    @Test("Missing resource arrays decode as empty")
    func missingArrays() throws {
        let read = try Self.readFile(Self.minimalFile(date: #""2023-11-14T22:13:20Z""#))
        #expect(read == Self.manifest(importedAt: Self.t0))
        #expect(read.mdd.isEmpty && read.css.isEmpty && read.js.isEmpty && read.fonts.isEmpty)
    }

    @Test("A file from before fonts existed reads with no fonts and gains the key on rewrite")
    func fileWithoutFontsKey() throws {
        let old = #"{"css":[],"id":"0123abcd","js":[],"mdd":[],"mdx":{"fileName":"Main.mdx","importedAt":"2023-11-14T22:13:20Z","sizeBytes":4096}}"#
        let read = try Self.readFile(old)
        #expect(read == Self.emptyLists)
        let rewritten = try Self.fileBytes(read)
        #expect(rewritten == Array(Self.emptyListsBytes.utf8))
    }

    @Test("A null resource array decodes as empty")
    func nullArrays() throws {
        let file = #"{"id":"x","mdd":null,"css":null,"js":null,"fonts":null,"mdx":{"fileName":"m.mdx","sizeBytes":1,"importedAt":"2023-11-14T22:13:20Z"}}"#
        let read = try Self.readFile(file)
        #expect(read == Self.manifest(importedAt: Self.t0))
    }

    @Test("Unknown keys are ignored at every level")
    func unknownKeys() throws {
        let file = #"""
            {"id":"x","schema":2,"future":[1,{"a":null}],
             "mdx":{"fileName":"m.mdx","sizeBytes":1,"importedAt":"2023-11-14T22:13:20Z","extra":true},
             "css":[{"fileName":"a.css","hash":"h","sizeBytes":2,"importedAt":"2023-11-14T22:13:20Z","id":"not-the-name","note":null}]}
            """#
        let read = try Self.readFile(file)
        var expected = Self.manifest(importedAt: Self.t0)
        expected.css = [Entry(fileName: "a.css", hash: "h", sizeBytes: 2, importedAt: Self.t0)]
        #expect(read == expected)
        // `id` of a resource entry is derived from its file name, never read.
        #expect(read.css.first?.id == "a.css")
    }

    @Test("Required keys stay required", arguments: [
        (#"{"mdx":{"fileName":"m.mdx","sizeBytes":1,"importedAt":"2023-11-14T22:13:20Z"}}"#, "keyNotFound:id"),
        (#"{"id":"x"}"#, "keyNotFound:mdx"),
        (#"{"id":"x","mdx":{"sizeBytes":1,"importedAt":"2023-11-14T22:13:20Z"}}"#, "keyNotFound:fileName"),
        (#"{"id":"x","mdx":{"fileName":"m.mdx","importedAt":"2023-11-14T22:13:20Z"}}"#, "keyNotFound:sizeBytes"),
        (#"{"id":"x","mdx":{"fileName":"m.mdx","sizeBytes":1}}"#, "keyNotFound:importedAt"),
        (#"{"id":"x","mdx":{"fileName":"m.mdx","sizeBytes":1,"importedAt":"2023-11-14T22:13:20Z"},"js":[{"fileName":"a.js","sizeBytes":2,"importedAt":"2023-11-14T22:13:20Z"}]}"#, "keyNotFound:hash"),
    ])
    func requiredKeys(file: String, expected: String) {
        #expect(Self.readOutcome(file) == expected)
    }

    @Test("An empty or truncated file fails as corrupt data", arguments: ["", "{", #"{"id":"x","mdx":{"fileName":"#])
    func notJSON(file: String) {
        #expect(Self.readOutcome(file) == "dataCorrupted")
    }

    // MARK: Factories

    @Test("The encoder's settings")
    func encoderSettings() {
        let encoder = DictManifest.makeFileEncoder()
        #expect(encoder.outputFormatting == [.prettyPrinted, .sortedKeys])
        var datesAreISO8601 = false
        if case .iso8601 = encoder.dateEncodingStrategy { datesAreISO8601 = true }
        #expect(datesAreISO8601)
    }

    @Test("The decoder's settings")
    func decoderSettings() {
        let decoder = DictManifest.makeFileDecoder()
        var datesAreISO8601 = false
        if case .iso8601 = decoder.dateDecodingStrategy { datesAreISO8601 = true }
        #expect(datesAreISO8601)
    }

    @Test("Each call returns a distinct instance, unaffected by changes to an earlier one")
    func distinctInstances() throws {
        let firstEncoder = DictManifest.makeFileEncoder()
        let secondEncoder = DictManifest.makeFileEncoder()
        #expect(firstEncoder !== secondEncoder)

        let firstDecoder = DictManifest.makeFileDecoder()
        let secondDecoder = DictManifest.makeFileDecoder()
        #expect(firstDecoder !== secondDecoder)

        firstEncoder.outputFormatting = []
        firstEncoder.dateEncodingStrategy = .secondsSince1970
        firstDecoder.dateDecodingStrategy = .secondsSince1970

        let written = try Self.fileBytes(Self.emptyLists)
        #expect(written == Array(Self.emptyListsBytes.utf8))
        let read = try Self.readFile(Self.emptyListsBytes)
        #expect(read == Self.emptyLists)
    }
}
