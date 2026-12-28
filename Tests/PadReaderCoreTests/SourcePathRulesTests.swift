import Foundation
import Testing
@testable import PadReaderCore

@Suite("SourcePathRules")
struct SourcePathRulesTests {

    static let digest = String(repeating: "0123456789abcdef", count: 4)

    // MARK: Source ids

    @Test("A 64-character digest, and other plain names, are usable ids", arguments: [
        digest, "a", "A1", "sample-set", "__tutorial__", "a.b", "a..b", "x.", "-", "_",
    ])
    func usableIDs(id: String) {
        #expect(SourcePathRules.isUsableSourceID(id))
    }

    @Test("Ids that name something other than one visible folder in the root are refused", arguments: [
        "", ".", "..", "/", "a/b", "../x", "x/..", "./\(digest)", "\(digest)/", "\(digest)/css",
        ".downloading", ".hidden", "..x", "a\u{0}b", "\u{0}",
        "\u{301}/x", "x/\u{301}", "../\u{301}x", ".\u{301}abc",
        // Not ASCII letters, digits, ".", "_" or "-": names that can be
        // spelled, or listed, in more than one way.
        "名前", "with space", "a:b", "a\\b", "caf\u{E9}", "cafe\u{301}", "\u{FEFF}", "\u{FEFF}..",
        "\u{FEFF}\(digest)", "a\u{200D}b", "a\tb", "a\nb", "~", "a%2Fb",
    ])
    func refusedIDs(id: String) {
        #expect(!SourcePathRules.isUsableSourceID(id))
    }

    @Test("An id is limited by its UTF-8 length, inclusive")
    func idLength() {
        let limit = SourcePathRules.maximumSourceIDLength
        #expect(SourcePathRules.isUsableSourceID(String(repeating: "a", count: limit)))
        #expect(!SourcePathRules.isUsableSourceID(String(repeating: "a", count: limit + 1)))
    }

    @Test("Every usable id resolves to a direct child of the root, and no refused traversal does")
    func layoutAgreement() {
        let root = URL(fileURLWithPath: "/library/root", isDirectory: true)
        let layout = SourceFolderLayout(root: root, manifestFileName: "manifest.json", stagingFolderName: ".staging")
        for id in [Self.digest, "a", "sample-set", "A_1", "a.b"] {
            #expect(SourcePathRules.isUsableSourceID(id))
            let folder = layout.folder(for: id).standardizedFileURL
            #expect(folder.deletingLastPathComponent().path == root.standardizedFileURL.path)
            #expect(folder.lastPathComponent == id)
        }
        for id in ["", ".", "..", "../x", "a/b", "x/.."] {
            #expect(!SourcePathRules.isUsableSourceID(id))
            let folder = layout.folder(for: id).standardizedFileURL
            let isDirectChild = folder.deletingLastPathComponent().path == root.standardizedFileURL.path
                && folder.lastPathComponent == id
            #expect(!isDirectChild, "\(id) → \(folder.path)")
        }
    }

    // MARK: File names

    @Test("File names a reader can pick are usable", arguments: [
        "a.css", ".hidden", "with space.js", "名前.ttf", "a..b", "...", "a:b",
        String(repeating: "n", count: 300),
    ])
    func usableFileNames(name: String) {
        #expect(SourcePathRules.isUsableFileName(name))
    }

    @Test("File names that leave their folder, or name it, are refused", arguments: [
        "", ".", "..", "a/b", "../a", "/a", "a/", "a\u{0}", "../\u{301}x",
    ])
    func refusedFileNames(name: String) {
        #expect(!SourcePathRules.isUsableFileName(name))
    }

    // MARK: Relative paths

    @Test("Relative paths without a parent level", arguments: [
        "a.png", "img/a.png", "/img/a.png", "img//a.png", "img/", "a..b/c", "..a/b", "a/..b", "./a", "a/.../b",
    ])
    func contained(path: String) {
        #expect(!SourcePathRules.hasParentLevel(path))
    }

    @Test("Relative paths with a parent level", arguments: [
        "..", "../a", "a/..", "a/../b", "/..", "a//..//b", "../\u{301}x", "a/../\u{301}",
    ])
    func climbing(path: String) {
        #expect(SourcePathRules.hasParentLevel(path))
    }

    @Test("A slash joined with a combining mark still ends a level on disk; a Character comparison misses it")
    func bytesNotCharacters() {
        let path = "../\u{301}x"
        // What the earlier checks did: split on the Character "/".
        let byCharacter = path.split(separator: "/").contains("..")
        #expect(!byCharacter)
        #expect(SourcePathRules.hasParentLevel(path))
        // The file system agrees with the bytes.
        let base = URL(fileURLWithPath: "/base/inner", isDirectory: true)
        let resolved = base.appendingPathComponent(path).standardizedFileURL.path
        // Compared as bytes: as Characters, "/" joined with the mark would
        // never match a "/base/inner/" prefix, whether the path climbed or not.
        #expect(Array(resolved.utf8) == Array("/base/\u{301}x".utf8))
    }

    @Test("Differential: for paths without a slash-plus-mark, the byte rule equals the Character rule")
    func differentialAgainstCharacterRule() {
        var generator = SystemRandomNumberGenerator()
        let pieces = ["a", "..", ".", "", "b.c", "名", "..x", "x..", " "]
        for _ in 0..<5_000 {
            let count = Int.random(in: 0...5, using: &generator)
            let path = (0..<count).map { _ in pieces.randomElement(using: &generator)! }.joined(separator: "/")
            let byCharacter = path.split(separator: "/", omittingEmptySubsequences: true).contains("..")
            #expect(SourcePathRules.hasParentLevel(path) == byCharacter, "\(path)")
        }
    }
}
