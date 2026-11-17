import Testing
import Foundation

/// The PadReader framework is shared by apps that read different kinds of
/// reference content, so its sources must not name any one of them.
///
/// This scans every Swift file of the framework targets — code, comments and
/// string literals alike — for vocabulary that belongs to a specific content
/// format or product. Say "source", "collection", "entry", "page" and
/// "resource" instead.
@Suite
struct NeutralityTests {

    /// Lowercased substrings that must not appear in framework sources.
    static let bannedVocabulary = [
        // content formats
        "mdict", "mdx", "mdd", "docset", "dsidx",
        // what one product or the other calls its content
        "dictionar", "headword", "lemma", "inflect", "pronunciation",
    ]

    static let frameworkTargets = ["PadReaderCore", "PadReaderData", "PadReaderUI"]

    static var sourcesRoot: URL {
        // <package>/Tests/PadReaderCoreTests/NeutralityTests.swift
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources")
    }

    static func swiftFiles(in target: String) -> [URL] {
        let root = sourcesRoot.appendingPathComponent(target)
        guard let enumerator = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: nil
        ) else { return [] }
        return enumerator.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
    }

    /// Swift's own `Dictionary` type is not domain vocabulary. Uses of it as
    /// a type — `Dictionary(…)`, `Dictionary<…>`, `Dictionary.…` — are taken
    /// out of a line before it is checked; the word anywhere else (a
    /// comment, an identifier, a string) still counts.
    static func removingStandardLibraryTypes(from line: String) -> String {
        line.replacingOccurrences(
            of: #"\bDictionary(?=[(<.])"#, with: "", options: .regularExpression
        )
    }

    @Test("The standard library's own type names are not mistaken for domain vocabulary")
    func standardLibraryTypesAreAllowed() {
        let allowed = [
            "let index = Dictionary(records.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })",
            "var cache: Dictionary<String, Int> = [:]",
            "Dictionary.init(grouping: values, by: \\.key)",
        ]
        for line in allowed {
            #expect(!Self.removingStandardLibraryTypes(from: line).lowercased().contains("dictionar"), "\(line)")
        }
        let stillBanned = [
            "/// Looks the word up in every dictionary.",
            "let dictionaryID = source.id",
            "func loadDictionary() {}",
            "// a Dictionary of words",
        ]
        for line in stillBanned {
            #expect(Self.removingStandardLibraryTypes(from: line).lowercased().contains("dictionar"), "\(line)")
        }
    }

    @Test("Framework targets have sources to scan", arguments: frameworkTargets)
    func targetHasSources(target: String) {
        #expect(!Self.swiftFiles(in: target).isEmpty)
    }

    @Test("Framework sources use format-neutral vocabulary", arguments: frameworkTargets)
    func neutralVocabulary(target: String) throws {
        var violations: [String] = []
        for file in Self.swiftFiles(in: target) {
            let text = try String(contentsOf: file, encoding: .utf8)
            for (index, line) in text.components(separatedBy: "\n").enumerated() {
                let lowercased = Self.removingStandardLibraryTypes(from: line).lowercased()
                for word in Self.bannedVocabulary where lowercased.contains(word) {
                    violations.append("\(file.lastPathComponent):\(index + 1) contains \"\(word)\"")
                }
            }
        }
        #expect(violations.isEmpty, "\(violations.joined(separator: "\n"))")
    }
}
