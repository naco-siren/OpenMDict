import Testing
import Foundation
@testable import PadReaderCore

// MARK: - Transcribed original

/// The four kinds of resource the app can add to a source. Each has its own
/// copy of the add function and its own pair of manifest lookups.
private enum ResAddKind: CaseIterable {
    case mdd, css, js, fonts
}

/// The part of the app's manifest entry the add functions read
/// (DictionaryManifest.swift, `DictManifest.ResourceEntry`, lines 108-130).
private struct ResAddEntry: Equatable {
    let fileName: String
    let hash: String
}

/// The app's manifest reduced to its four resource lists, with the eight
/// lookups transcribed verbatim (DictionaryManifest.swift, lines 138-176).
private struct ResAddManifest {
    var mdd: [ResAddEntry] = []
    var css: [ResAddEntry] = []
    var js: [ResAddEntry] = []
    var fonts: [ResAddEntry] = []

    func mddEntry(fileName: String) -> ResAddEntry? {
        mdd.first { $0.fileName == fileName }                               // 140
    }

    func mddEntry(hash: String) -> ResAddEntry? {
        mdd.first { $0.hash == hash }                                       // 145
    }

    func cssEntry(fileName: String) -> ResAddEntry? {
        css.first { $0.fileName == fileName }                               // 150
    }

    func cssEntry(hash: String) -> ResAddEntry? {
        css.first { $0.hash == hash }                                       // 155
    }

    func jsEntry(fileName: String) -> ResAddEntry? {
        js.first { $0.fileName == fileName }                                // 160
    }

    func jsEntry(hash: String) -> ResAddEntry? {
        js.first { $0.hash == hash }                                        // 165
    }

    func fontEntry(fileName: String) -> ResAddEntry? {
        fonts.first { $0.fileName == fileName }                             // 170
    }

    func fontEntry(hash: String) -> ResAddEntry? {
        fonts.first { $0.hash == hash }                                     // 175
    }

    /// The list one kind is kept in.
    func entries(of kind: ResAddKind) -> [ResAddEntry] {
        switch kind {
        case .mdd: return mdd
        case .css: return css
        case .js: return js
        case .fonts: return fonts
        }
    }

    /// A manifest whose list for `kind` is `entries`. The other three lists
    /// are filled with `decoys`, which the add function for `kind` must not
    /// look at.
    static func holding(_ entries: [ResAddEntry], as kind: ResAddKind,
                        decoys: [ResAddEntry] = []) -> ResAddManifest {
        var manifest = ResAddManifest(mdd: decoys, css: decoys, js: decoys, fonts: decoys)
        switch kind {
        case .mdd: manifest.mdd = entries
        case .css: manifest.css = entries
        case .js: manifest.js = entries
        case .fonts: manifest.fonts = entries
        }
        return manifest
    }
}

/// The two errors the checks can throw (DictionaryStorageService.swift,
/// `ResourceError`, lines 103 and 105), with their payloads.
private enum ResAddError: Error, Equatable {
    case duplicateContent(fileName: String)
    case fileNameConflict(fileName: String, existingHash: String, newHash: String)
}

/// Faithful transcription of the two checks in each of the app's four add
/// functions (DictionaryStorageService.swift), from the point where the
/// manifest, the file name and the hash are known. Returning normally
/// stands for going on to copy the file and list it.
private func referenceAddCheck(
    _ kind: ResAddKind, _ dictManifest: ResAddManifest, fileName: String, hash: String
) throws {
    switch kind {
    case .mdd:                                                              // addMDDResource
        if dictManifest.mddEntry(hash: hash) != nil {                       // 1032
            throw ResAddError.duplicateContent(fileName: fileName)          // 1033
        }

        if let existing = dictManifest.mddEntry(fileName: fileName) {       // 1037
            throw ResAddError.fileNameConflict(                             // 1038
                fileName: fileName,
                existingHash: existing.hash,
                newHash: hash
            )
        }

    case .css:                                                              // addCSSResource
        if dictManifest.cssEntry(hash: hash) != nil {                       // 1181
            throw ResAddError.duplicateContent(fileName: fileName)          // 1182
        }

        if let existing = dictManifest.cssEntry(fileName: fileName) {       // 1185
            throw ResAddError.fileNameConflict(fileName: fileName, existingHash: existing.hash, newHash: hash)
        }

    case .js:                                                               // addJSResource
        if dictManifest.jsEntry(hash: hash) != nil {                        // 1301
            throw ResAddError.duplicateContent(fileName: fileName)          // 1302
        }

        if let existing = dictManifest.jsEntry(fileName: fileName) {        // 1305
            throw ResAddError.fileNameConflict(fileName: fileName, existingHash: existing.hash, newHash: hash)
        }

    case .fonts:                                                            // addFontResource
        if dictManifest.fontEntry(hash: hash) != nil {                      // 1421
            throw ResAddError.duplicateContent(fileName: fileName)          // 1422
        }

        if let existing = dictManifest.fontEntry(fileName: fileName) {      // 1425
            throw ResAddError.fileNameConflict(fileName: fileName, existingHash: existing.hash, newHash: hash)
        }
    }
}

/// The same two checks written the way the app is meant to call the
/// decision: one switch, the same for every kind.
private func decidedAddCheck(
    _ kind: ResAddKind, _ dictManifest: ResAddManifest, fileName: String, hash: String
) throws {
    let listed = dictManifest.entries(of: kind).map { (fileName: $0.fileName, hash: $0.hash) }
    switch ResourceAddDecision.decide(existing: listed, incomingName: fileName, incomingHash: hash) {
    case .accept:
        break
    case .duplicateContent:
        throw ResAddError.duplicateContent(fileName: fileName)
    case .nameConflict(let existingHash):
        throw ResAddError.fileNameConflict(fileName: fileName, existingHash: existingHash, newHash: hash)
    }
}

/// What a check did: `nil` when it let the file through, the error
/// otherwise.
private func resAddOutcome(_ check: () throws -> Void) -> ResAddError? {
    do {
        try check()
        return nil
    } catch let error as ResAddError {
        return error
    } catch {
        preconditionFailure("unexpected error \(error)")
    }
}

/// Small deterministic generator (64-bit linear congruential, constant seed).
private struct ResAddLCG {
    var state: UInt64

    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state >> 33
    }

    mutating func pick<T>(_ values: [T]) -> T {
        values[Int(next() % UInt64(values.count))]
    }
}

// MARK: - Tests

@Suite
struct ResourceAddDecisionTests {

    private static func listed(_ pairs: [(String, String)]) -> [(fileName: String, hash: String)] {
        pairs.map { (fileName: $0.0, hash: $0.1) }
    }

    // MARK: fixed cases

    @Test("An empty list accepts anything")
    func emptyListAccepts() {
        #expect(ResourceAddDecision.decide(existing: [], incomingName: "a.css", incomingHash: "h1") == .accept)
        #expect(ResourceAddDecision.decide(existing: [], incomingName: "", incomingHash: "") == .accept)
    }

    @Test("A new name with new content is accepted")
    func newNameNewContent() {
        let existing = Self.listed([("a.css", "h1"), ("b.css", "h2")])
        #expect(ResourceAddDecision.decide(existing: existing, incomingName: "c.css", incomingHash: "h3") == .accept)
    }

    @Test("Listed content is a duplicate under a new name")
    func sameContentOtherName() {
        let existing = Self.listed([("a.css", "h1"), ("b.css", "h2")])
        #expect(ResourceAddDecision.decide(existing: existing, incomingName: "c.css", incomingHash: "h2")
                == .duplicateContent)
    }

    @Test("The same name with the same content is a duplicate, not a name conflict")
    func sameNameSameContent() {
        let existing = Self.listed([("a.css", "h1")])
        #expect(ResourceAddDecision.decide(existing: existing, incomingName: "a.css", incomingHash: "h1")
                == .duplicateContent)
    }

    @Test("A taken name with new content is a name conflict carrying the stored digest")
    func sameNameOtherContent() {
        let existing = Self.listed([("a.css", "h1"), ("b.css", "h2")])
        #expect(ResourceAddDecision.decide(existing: existing, incomingName: "b.css", incomingHash: "h9")
                == .nameConflict(existingHash: "h2"))
    }

    @Test("Content is checked before the name: a name taken by one resource and content held by another is a duplicate")
    func contentBeforeName() {
        let existing = Self.listed([("a.css", "h1"), ("b.css", "h2")])
        #expect(ResourceAddDecision.decide(existing: existing, incomingName: "a.css", incomingHash: "h2")
                == .duplicateContent)
        // The same holds whichever of the two is listed first.
        let reversed = Self.listed([("b.css", "h2"), ("a.css", "h1")])
        #expect(ResourceAddDecision.decide(existing: reversed, incomingName: "a.css", incomingHash: "h2")
                == .duplicateContent)
    }

    @Test("With several resources of the same name, the first in list order supplies the digest")
    func firstSameNameWins() {
        let existing = Self.listed([("x.js", "h0"), ("a.js", "h1"), ("a.js", "h2"), ("a.js", "h3")])
        #expect(ResourceAddDecision.decide(existing: existing, incomingName: "a.js", incomingHash: "h9")
                == .nameConflict(existingHash: "h1"))
        let reordered = Self.listed([("a.js", "h3"), ("a.js", "h1")])
        #expect(ResourceAddDecision.decide(existing: reordered, incomingName: "a.js", incomingHash: "h9")
                == .nameConflict(existingHash: "h3"))
    }

    @Test("Names are compared case-sensitively")
    func nameCaseSensitive() {
        let existing = Self.listed([("Style.css", "h1")])
        #expect(ResourceAddDecision.decide(existing: existing, incomingName: "style.css", incomingHash: "h2")
                == .accept)
        #expect(ResourceAddDecision.decide(existing: existing, incomingName: "Style.CSS", incomingHash: "h2")
                == .accept)
        #expect(ResourceAddDecision.decide(existing: existing, incomingName: "Style.css", incomingHash: "h2")
                == .nameConflict(existingHash: "h1"))
    }

    @Test("Digests are compared case-sensitively")
    func hashCaseSensitive() {
        let existing = Self.listed([("a.css", "abcdef")])
        #expect(ResourceAddDecision.decide(existing: existing, incomingName: "b.css", incomingHash: "ABCDEF")
                == .accept)
        #expect(ResourceAddDecision.decide(existing: existing, incomingName: "a.css", incomingHash: "ABCDEF")
                == .nameConflict(existingHash: "abcdef"))
    }

    @Test("Names that differ only in how an accented character is composed are the same name")
    func nameCanonicalEquivalence() {
        let precomposed = "caf\u{00E9}.css"
        let decomposed = "cafe\u{0301}.css"
        #expect(precomposed.unicodeScalars.count != decomposed.unicodeScalars.count)
        let existing = Self.listed([(precomposed, "h1")])
        #expect(ResourceAddDecision.decide(existing: existing, incomingName: decomposed, incomingHash: "h2")
                == .nameConflict(existingHash: "h1"))
    }

    @Test("Nothing is trimmed: surrounding spaces make a different name and a different digest")
    func nothingTrimmed() {
        let existing = Self.listed([("a.css", "h1")])
        #expect(ResourceAddDecision.decide(existing: existing, incomingName: " a.css", incomingHash: "h1 ")
                == .accept)
        #expect(ResourceAddDecision.decide(existing: existing, incomingName: "a.css ", incomingHash: " h1")
                == .accept)
    }

    @Test("Empty strings are compared like any other")
    func emptyStrings() {
        // A listed resource with an empty digest makes an empty incoming digest a duplicate.
        let unknownDigest = Self.listed([("a.css", "")])
        #expect(ResourceAddDecision.decide(existing: unknownDigest, incomingName: "b.css", incomingHash: "")
                == .duplicateContent)
        // ... and is reported as the stored digest of a name conflict.
        #expect(ResourceAddDecision.decide(existing: unknownDigest, incomingName: "a.css", incomingHash: "h1")
                == .nameConflict(existingHash: ""))
        // An empty name conflicts with a listed empty name.
        let unnamed = Self.listed([("", "h1")])
        #expect(ResourceAddDecision.decide(existing: unnamed, incomingName: "", incomingHash: "h2")
                == .nameConflict(existingHash: "h1"))
    }

    @Test("The decision is equatable on its payload")
    func equatable() {
        #expect(ResourceAddDecision.nameConflict(existingHash: "h1") == .nameConflict(existingHash: "h1"))
        #expect(ResourceAddDecision.nameConflict(existingHash: "h1") != .nameConflict(existingHash: "h2"))
        #expect(ResourceAddDecision.accept != .duplicateContent)
        #expect(ResourceAddDecision.duplicateContent != .nameConflict(existingHash: ""))
    }

    // MARK: the original, kind by kind

    @Test("The original's four copies agree with one another on every small list")
    func originalCopiesAgree() {
        let names = ["a", "b"]
        let hashes = ["h1", "h2"]
        let pool = names.flatMap { name in hashes.map { ResAddEntry(fileName: name, hash: $0) } }
        var lists: [[ResAddEntry]] = [[]]
        for first in pool {
            lists.append([first])
            for second in pool { lists.append([first, second]) }
        }
        var checked = 0
        for list in lists {
            for name in names + ["c"] {
                for hash in hashes + ["h3"] {
                    let outcomes = ResAddKind.allCases.map { kind in
                        resAddOutcome {
                            try referenceAddCheck(kind, .holding(list, as: kind), fileName: name, hash: hash)
                        }
                    }
                    #expect(outcomes.allSatisfy { $0 == outcomes[0] }, "\(list) + \(name)/\(hash)")
                    checked += 1
                }
            }
        }
        #expect(checked == 21 * 9)
    }

    @Test("Each kind looks only at its own list", arguments: [0, 1, 2, 3])
    func kindsAreIndependent(index: Int) {
        let kind = ResAddKind.allCases[index]
        // The other three lists hold both the incoming name and the incoming content.
        let decoys = [ResAddEntry(fileName: "a", hash: "h1")]
        let manifest = ResAddManifest.holding([ResAddEntry(fileName: "z", hash: "h0")], as: kind, decoys: decoys)
        let expected = resAddOutcome { try referenceAddCheck(kind, manifest, fileName: "a", hash: "h1") }
        let actual = resAddOutcome { try decidedAddCheck(kind, manifest, fileName: "a", hash: "h1") }
        #expect(expected == nil)
        #expect(actual == nil)
    }

    // MARK: differential

    @Test("Differential: exhaustive over every list of up to three resources, for every kind")
    func differentialExhaustive() {
        let names = ["a", "b", "A"]
        let hashes = ["h1", "h2", ""]
        let pool = names.flatMap { name in hashes.map { ResAddEntry(fileName: name, hash: $0) } }
        var lists: [[ResAddEntry]] = [[]]
        for first in pool {
            lists.append([first])
            for second in pool {
                lists.append([first, second])
                for third in pool { lists.append([first, second, third]) }
            }
        }
        var checked = 0
        var seen: Set<String> = []
        for kind in ResAddKind.allCases {
            for list in lists {
                let manifest = ResAddManifest.holding(list, as: kind,
                                                      decoys: [ResAddEntry(fileName: "c", hash: "h3")])
                for name in names + ["c"] {
                    for hash in hashes + ["h3"] {
                        let expected = resAddOutcome {
                            try referenceAddCheck(kind, manifest, fileName: name, hash: hash)
                        }
                        let actual = resAddOutcome {
                            try decidedAddCheck(kind, manifest, fileName: name, hash: hash)
                        }
                        #expect(actual == expected, "\(kind) \(list) + \(name)/\(hash)")
                        switch expected {
                        case nil: seen.insert("accept")
                        case .duplicateContent: seen.insert("duplicateContent")
                        case .fileNameConflict: seen.insert("fileNameConflict")
                        }
                        checked += 1
                    }
                }
            }
        }
        #expect(checked == 4 * (1 + 9 + 81 + 729) * 16)
        #expect(seen == ["accept", "duplicateContent", "fileNameConflict"])
    }

    @Test("Differential: generated lists and files match the original, error for error")
    func differentialGenerated() {
        var rng = ResAddLCG(state: 0x5EED_ADD0_F11E_0001)
        // Names that collide exactly, by case only, by composition only, by
        // surrounding space only, and not at all.
        let names = [
            "a.css", "A.css", "a.CSS", "b.js", "font.ttf", "font.otf", "",
            " a.css", "a.css ", "caf\u{00E9}.css", "cafe\u{0301}.css", "\u{5B57}\u{5178}.css",
        ]
        let hashes = [
            "", "0", "00", "deadbeef", "DEADBEEF", "deadbeef ",
            "9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08",
            "9F86D081884C7D659A2FEAA0C55AD015A3BF4F1B2B0B822CD15D6C15B0F00A08",
        ]
        var outcomes: [String: Int] = [:]
        var conflictsNotFromLastSameName = 0

        for _ in 0..<4000 {
            let kind = rng.pick(ResAddKind.allCases)
            let count = Int(rng.next() % 7)
            var list: [ResAddEntry] = []
            for _ in 0..<count {
                list.append(ResAddEntry(fileName: rng.pick(names), hash: rng.pick(hashes)))
            }
            var decoys: [ResAddEntry] = []
            for _ in 0..<Int(rng.next() % 3) {
                decoys.append(ResAddEntry(fileName: rng.pick(names), hash: rng.pick(hashes)))
            }
            let manifest = ResAddManifest.holding(list, as: kind, decoys: decoys)
            let name = rng.pick(names)
            let hash = rng.pick(hashes)

            let expected = resAddOutcome { try referenceAddCheck(kind, manifest, fileName: name, hash: hash) }
            let actual = resAddOutcome { try decidedAddCheck(kind, manifest, fileName: name, hash: hash) }
            #expect(actual == expected, "\(kind) \(list) + \(name)/\(hash)")

            switch expected {
            case nil:
                outcomes["accept", default: 0] += 1
            case .duplicateContent:
                outcomes["duplicateContent", default: 0] += 1
            case .fileNameConflict(_, let existingHash, _):
                outcomes["fileNameConflict", default: 0] += 1
                if let last = list.last(where: { $0.fileName == name }), last.hash != existingHash {
                    conflictsNotFromLastSameName += 1
                }
            }
        }

        // The generator reached every way the original can end, each of them
        // often, and reached name conflicts where "first" and "last" resource
        // of that name would have given different digests.
        #expect(Set(outcomes.keys) == ["accept", "duplicateContent", "fileNameConflict"])
        #expect(outcomes.values.allSatisfy { $0 >= 200 }, "\(outcomes)")
        #expect(conflictsNotFromLastSameName >= 20)
    }
}
