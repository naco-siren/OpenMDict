import Testing
import Foundation

/// The PadReader framework is shared by apps that read different kinds of
/// reference content, so its sources must not name any one of them.
///
/// This scans every Swift file of the framework targets — code, comments and
/// string literals alike — for vocabulary that belongs to a specific content
/// format or product. Say "source", "collection", "entry", "page" and
/// "resource" instead.
///
/// The framework's tests are scanned for the banned whole words only, so
/// short forms do not spread from test code into the framework. Many tests
/// still describe the behaviour they check in an app's own vocabulary, so
/// `bannedVocabulary` does not apply to them.
@Suite
struct NeutralityTests {

    /// Lowercased substrings that must not appear in framework sources.
    static let bannedVocabulary = [
        // content formats
        "mdict", "mdx", "mdd", "docset", "dsidx",
        // what one product or the other calls its content
        "dictionar", "headword", "lemma", "inflect", "pronunciation", "article",
    ]

    /// Lowercased words that must not appear as whole words, in any letter
    /// case, in framework sources and framework tests. A short form of a
    /// banned word goes here rather than in `bannedVocabulary`, because as a
    /// substring it would also catch ordinary words such as "predict".
    static let bannedWords = ["dict"]

    /// A date in a source file tells of something that happened to one app.
    static let datePattern = #"\b20\d\d-\d\d-\d\d\b"#

    static let frameworkTargets = FrameworkSources.targets

    static let frameworkTestTargets = FrameworkSources.testTargets

    /// Test files exempt from `bannedWords`, each named by its test target
    /// and file name, so a file of the same name elsewhere is still checked.
    /// This file lists the words it bans. The others hold transcriptions of
    /// app code, kept in the app's own words so that they can be compared
    /// with the code they replace; the scene state tests also hold a
    /// property list, whose format has the word as a tag.
    static let exemptTestFiles: Set<String> = [
        "PadReaderCoreTests/NeutralityTests.swift",
        "PadReaderCoreTests/ManifestFileStoreTests.swift",
        "PadReaderCoreTests/OpenPagesTests.swift",
        "PadReaderCoreTests/PendingPageResolutionTests.swift",
        "PadReaderCoreTests/SceneStateCodecTests.swift",
    ]

    /// The banned whole words that `line` contains.
    static func bannedWords(in line: String) -> [String] {
        bannedWords.filter { word in
            line.range(
                of: #"\b"# + NSRegularExpression.escapedPattern(for: word) + #"\b"#,
                options: [.regularExpression, .caseInsensitive]
            ) != nil
        }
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

    @Test("Banned short forms match as whole words only")
    func bannedWordsMatchWholeWords() {
        let banned = [
            "// zero-width space defeats dict CSS",
            "let dict = source.lookup(key)",
            "print(\"Dict manifest saved\")",
            "h.pass(\"DICT\", source)",
        ]
        for line in banned {
            #expect(Self.bannedWords(in: line) == ["dict"], "\(line)")
        }
        let allowed = [
            "var cache: Dictionary<String, Int> = [:]",
            "// predict the verdict",
            "let dictionaryLike = 1",
            "let dictID = 2",
            "let dict_id = 3",
        ]
        for line in allowed {
            #expect(Self.bannedWords(in: line).isEmpty, "\(line)")
        }
    }

    @Test("Framework targets have sources to scan", arguments: frameworkTargets)
    func targetHasSources(target: String) {
        #expect(!FrameworkSources.swiftFiles(in: target).isEmpty)
    }

    @Test("Framework sources use format-neutral vocabulary and tell no dated history", arguments: frameworkTargets)
    func neutralVocabulary(target: String) throws {
        var violations: [String] = []
        for file in FrameworkSources.swiftFiles(in: target) {
            let text = try String(contentsOf: file, encoding: .utf8)
            for (index, line) in text.components(separatedBy: "\n").enumerated() {
                let lowercased = Self.removingStandardLibraryTypes(from: line).lowercased()
                for word in Self.bannedVocabulary where lowercased.contains(word) {
                    violations.append("\(file.lastPathComponent):\(index + 1) contains \"\(word)\"")
                }
                for word in Self.bannedWords(in: line) {
                    violations.append("\(file.lastPathComponent):\(index + 1) contains the word \"\(word)\"")
                }
                if line.range(of: Self.datePattern, options: .regularExpression) != nil {
                    violations.append("\(file.lastPathComponent):\(index + 1) contains a date")
                }
            }
        }
        #expect(violations.isEmpty, "\(violations.joined(separator: "\n"))")
    }

    @Test("Framework test targets have sources to scan", arguments: frameworkTestTargets)
    func testTargetHasSources(target: String) {
        #expect(!FrameworkSources.testSwiftFiles(in: target).isEmpty)
    }

    @Test("Framework tests avoid the banned short forms", arguments: frameworkTestTargets)
    func neutralTestWords(target: String) throws {
        var violations: [String] = []
        for file in FrameworkSources.testSwiftFiles(in: target)
        where !Self.exemptTestFiles.contains("\(target)/\(file.lastPathComponent)") {
            let text = try String(contentsOf: file, encoding: .utf8)
            for (index, line) in text.components(separatedBy: "\n").enumerated() {
                for word in Self.bannedWords(in: line) {
                    violations.append("\(file.lastPathComponent):\(index + 1) contains the word \"\(word)\"")
                }
            }
        }
        #expect(violations.isEmpty, "\(violations.joined(separator: "\n"))")
    }
}
