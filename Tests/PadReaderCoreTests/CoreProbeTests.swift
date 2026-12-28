import Testing
import Foundation
@testable import PadReaderCore

// MARK: - DirectoryFileLookup

@Suite
struct DirectoryFileLookupProbeTests {

    /// <tmp>/root/{outside.txt, content/{style.css, sub/inner.css, folder.css/}}
    struct Fixture {
        let root: URL
        let content: URL

        init() throws {
            root = FileManager.default.temporaryDirectory
                .appendingPathComponent("padreader-probe-\(UUID().uuidString)")
            content = root.appendingPathComponent("content")
            let fm = FileManager.default
            try fm.createDirectory(at: content.appendingPathComponent("sub"), withIntermediateDirectories: true)
            try fm.createDirectory(at: content.appendingPathComponent("folder.css"), withIntermediateDirectories: true)
            try Data("secret".utf8).write(to: root.appendingPathComponent("outside.txt"))
            try Data("body{}".utf8).write(to: content.appendingPathComponent("style.css"))
            try Data("inner".utf8).write(to: content.appendingPathComponent("sub/inner.css"))
        }

        func remove() { try? FileManager.default.removeItem(at: root) }

        var isCaseSensitiveVolume: Bool {
            (try? content.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]))?
                .volumeSupportsCaseSensitiveNames ?? false
        }
    }

    @Test("A name with '..' must not read a file outside the directory")
    func parentTraversal() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let match = DirectoryFileLookup.read("../outside.txt", in: fixture.content)
        #expect(match == nil, "read \(match.map { String(decoding: $0.data, as: UTF8.self) } ?? "") from outside the directory")
    }

    @Test("A deeper '..' path must not read a file outside the directory either")
    func deeperTraversal() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        #expect(DirectoryFileLookup.read("sub/../../outside.txt", in: fixture.content) == nil)
    }

    @Test("A symlink inside the directory is followed to its target outside")
    func symlinkFollowed() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try FileManager.default.createSymbolicLink(
            at: fixture.content.appendingPathComponent("link.txt"),
            withDestinationURL: fixture.root.appendingPathComponent("outside.txt"))
        // Pinned: the lookup follows links; the content owner controls what is
        // in the directory, so this is only a note.
        #expect(DirectoryFileLookup.read("link.txt", in: fixture.content)?.data == Data("secret".utf8))
    }

    @Test("A directory with the requested name is not returned as a file")
    func directoryWithName() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        #expect(DirectoryFileLookup.read("folder.css", in: fixture.content) == nil)
        #expect(DirectoryFileLookup.read("FOLDER.CSS", in: fixture.content) == nil)
        #expect(DirectoryFileLookup.read("", in: fixture.content) == nil)
    }

    @Test("A relative name with a subdirectory resolves exactly")
    func subdirectoryExact() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        #expect(DirectoryFileLookup.read("sub/inner.css", in: fixture.content)?.isExact == true)
    }

    @Test("On a case-insensitive volume an exact hit reports the requested name, not the name on disk")
    func caseInsensitiveVolumeName() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try #require(!fixture.isCaseSensitiveVolume, "only meaningful on a case-insensitive volume")
        let match = try #require(DirectoryFileLookup.read("STYLE.CSS", in: fixture.content))
        // Doc: `fileName` is "the name the file has on disk".
        withKnownIssue("exact hit reports the requested name") {
            #expect(match.fileName == "style.css", "reported \(match.fileName), isExact \(match.isExact)")
        }
    }

    @Test("A request in another Unicode normalization form finds the file")
    func normalization() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        try Data("n".utf8).write(to: fixture.content.appendingPathComponent("caf\u{E9}.css"))
        let match = DirectoryFileLookup.read("cafe\u{301}.css", in: fixture.content)
        #expect(match?.data == Data("n".utf8))
    }
}

// MARK: - MIMEType

@Suite
struct MIMETypeProbeTests {

    @Test("Paths with several dots, a trailing slash or a hidden-file name")
    func oddPaths() {
        #expect(MIMEType.forPath("app.min.js") == "application/javascript")
        #expect(MIMEType.forPath("archive.tar.gz") == MIMEType.fallback)
        #expect(MIMEType.forPath(".css") == MIMEType.fallback)
        #expect(MIMEType.forPath("") == MIMEType.fallback)
        #expect(MIMEType.forPath("dir.css/") == "text/css")      // NSString drops the trailing slash
    }

    @Test("Common web types that content ships are in the table", arguments: [
        ("mjs", "text/javascript"), ("txt", "text/plain"), ("mp4", "video/mp4"),
        ("m4a", "audio/mp4"), ("aac", "audio/aac"), ("bmp", "image/bmp"),
        ("xhtml", "application/xhtml+xml"), ("avif", "image/avif"), ("opus", "audio/ogg"),
    ])
    func missingTypes(ext: String, expected: String) {
        // For `mjs` this matters most: WebKit refuses module scripts
        // served with a non-JavaScript type.
        #expect(MIMEType.forPathExtension(ext) == expected)
    }

    @Test("isText for parameters and case")
    func isTextEdges() {
        #expect(MIMEType.isText("text/html; charset=gbk"))
        // MIME types are case-insensitive (RFC 2045).
        #expect(MIMEType.isText("TEXT/CSS"), "an upper-case provider type is treated as binary")
    }
}

// MARK: - Value types

@Suite
struct ValueTypeProbeTests {

    @Test("EntryReference survives a Codable round trip with any Unicode")
    func codable() throws {
        let entry = EntryReference(sourceID: "s\u{0}\n\"", key: "cafe\u{301} 📚 %@")
        let data = try JSONEncoder().encode(entry)
        let decoded = try JSONDecoder().decode(EntryReference.self, from: data)
        #expect(decoded == entry)
        #expect(decoded.key.unicodeScalars.elementsEqual(entry.key.unicodeScalars))
    }

    @Test("EntryReference equality is canonical, not by code units")
    func canonicalEquality() {
        let nfc = EntryReference(sourceID: "s", key: "caf\u{E9}")
        let nfd = EntryReference(sourceID: "s", key: "cafe\u{301}")
        // Pinned: Swift String semantics. Core Data compares bytes; see the
        // data-store probes for where that disagreement shows.
        #expect(nfc == nfd)
        #expect(nfc.hashValue == nfd.hashValue)
    }

    @Test("A source scope and a collection scope with the same id differ")
    func scopes() {
        #expect(LookupScope.source("x") != LookupScope.collection("x"))
        #expect(Set([LookupScope.source("x"), .collection("x")]).count == 2)
    }
}

// MARK: - RemoteDeletePolicy

@Suite
struct RemoteDeletePolicyProbeTests {

    static let t0 = Date(timeIntervalSince1970: 1_000)
    static func t(_ s: TimeInterval) -> Date { t0.addingTimeInterval(s) }

    func evaluate(
        loaded: Set<String>, metadata: Set<String>, pending: [String: Date] = [:],
        recoverable: Set<String>, importEnd: Date?, reset: Bool = false,
        verified: [String: Date] = [:], now: Date
    ) -> RemoteDeleteEvaluation {
        RemoteDeletePolicy.evaluate(
            loadedIds: loaded, metadataIds: metadata, previousPending: pending,
            recoverableFromCloud: recoverable, lastSuccessfulImportEnd: importEnd,
            resetSuspected: reset, lastVerifiedAfter: verified, now: now)
    }

    @Test("A full lifecycle across successive calls")
    func lifecycle() {
        // 1. Row disappears; no import seen yet.
        var e = evaluate(loaded: ["a", "b"], metadata: ["b"], recoverable: ["a"], importEnd: nil, now: Self.t(0))
        #expect(e.pending == ["a": Self.t(0)])
        #expect(e.candidates.isEmpty)

        // 2. A reset is detected: held, first-seen time kept.
        e = evaluate(loaded: ["a", "b"], metadata: ["b"], pending: e.pending, recoverable: ["a"],
                     importEnd: nil, reset: true, now: Self.t(10))
        #expect(e.heldForReset)
        #expect(e.pending == ["a": Self.t(0)])
        #expect(e.candidates.isEmpty && e.unrecoverable.isEmpty)

        // 3. Import completes: candidate.
        e = evaluate(loaded: ["a", "b"], metadata: ["b"], pending: e.pending, recoverable: ["a"],
                     importEnd: Self.t(20), now: Self.t(25))
        #expect(e.candidates == ["a"])
        #expect(e.pending == ["a": Self.t(0)])

        // 4. Verified (still in CloudKit); same import: not re-nominated.
        e = evaluate(loaded: ["a", "b"], metadata: ["b"], pending: e.pending, recoverable: ["a"],
                     importEnd: Self.t(20), verified: ["a": Self.t(20)], now: Self.t(30))
        #expect(e.candidates.isEmpty)

        // 5. A newer import: nominated again.
        e = evaluate(loaded: ["a", "b"], metadata: ["b"], pending: e.pending, recoverable: ["a"],
                     importEnd: Self.t(40), verified: ["a": Self.t(20)], now: Self.t(45))
        #expect(e.candidates == ["a"])

        // 6. Row returns.
        e = evaluate(loaded: ["a", "b"], metadata: ["a", "b"], pending: e.pending, recoverable: ["a"],
                     importEnd: Self.t(40), now: Self.t(50))
        #expect(e.reappeared == ["a"])
        #expect(e.pending.isEmpty)

        // 7. Gone again later: a fresh first-seen time.
        e = evaluate(loaded: ["a", "b"], metadata: ["b"], pending: e.pending, recoverable: ["a"],
                     importEnd: Self.t(40), now: Self.t(60))
        #expect(e.pending == ["a": Self.t(60)])
    }

    @Test("A pending source that is unloaded locally is not a row that came back")
    func unloadedIsNotReappeared() {
        let e = evaluate(loaded: [], metadata: [], pending: ["a": Self.t(0)],
                         recoverable: ["a"], importEnd: Self.t(5), now: Self.t(10))
        #expect(e.pending.isEmpty)
        // Doc: reappeared = "previously pending sources whose row is back".
        withKnownIssue("reappeared = previous pending minus missing, which includes unloaded ids") {
            #expect(!e.reappeared.contains("a"), "reported as reappeared though its row is still missing")
        }
    }

    @Test("Verification stamped later than the import end is respected")
    func verifiedAfterImport() {
        let e = evaluate(loaded: ["a"], metadata: [], recoverable: ["a"], importEnd: Self.t(5),
                         verified: ["a": Self.t(9)], now: Self.t(10))
        #expect(e.candidates.isEmpty)
    }

    @Test("A source missing for the first time is nominated against an import that ended before it went missing")
    func nominatedOnStaleImport() {
        // Pinned: no import has completed since the absence was first seen,
        // yet the source is a candidate at once. Safe only because the caller
        // must verify against CloudKit.
        let e = evaluate(loaded: ["a"], metadata: [], recoverable: ["a"], importEnd: Self.t(0), now: Self.t(100))
        #expect(e.candidates == ["a"])
        #expect(e.pending == ["a": Self.t(100)])
    }

    @Test("Metadata rows for sources that are not loaded are ignored")
    func extraMetadata() {
        let e = evaluate(loaded: ["a"], metadata: ["a", "z"], recoverable: [], importEnd: Self.t(0), now: Self.t(1))
        #expect(e == RemoteDeleteEvaluation())
    }

    @Test("While a reset is suspected, unrecoverable sources are not reported")
    func resetHidesUnrecoverable() {
        let e = evaluate(loaded: ["a"], metadata: [], recoverable: [], importEnd: Self.t(0), reset: true, now: Self.t(1))
        #expect(e.heldForReset)
        #expect(e.unrecoverable.isEmpty)
    }
}
