import Testing
import Foundation

/// The framework's tests run with `swift test` on macOS, where UIKit does not
/// exist. A bare `import UIKit` in a target that macOS also builds stops that
/// target, and every test that depends on it, from compiling there.
///
/// This scans the targets that may touch UIKit and requires every UIKit
/// import to sit inside an `#if os(iOS)` or `#if canImport(UIKit)` block.
/// Foundation, WebKit, Combine and os exist on both platforms and need no
/// guard.
@Suite
struct PlatformGuardTests {

    static let checkedTargets = ["PadReaderData", "PadReaderUI"]

    /// Conditions that hold only where UIKit can be imported.
    static let guardConditions: Set<String> = ["os(iOS)", "canImport(UIKit)"]

    /// Whether code under `condition` compiles only where UIKit exists: the
    /// condition is a conjunction with a guard condition as one of its terms.
    /// A disjunction or a negation could still let another platform in.
    static func guardsUIKit(_ condition: String) -> Bool {
        let compact = condition.filter { !$0.isWhitespace }
        guard !compact.contains("||") else { return false }
        return compact.components(separatedBy: "&&").contains { term in
            var term = Substring(term)
            while term.hasPrefix("("), term.hasSuffix(")") {
                term = term.dropFirst().dropLast()
            }
            return guardConditions.contains(String(term))
        }
    }

    static func isUIKitImport(_ line: String) -> Bool {
        line.range(
            of: #"^(@\w+(\([^)]*\))?\s+)*import\s+((typealias|struct|class|enum|protocol|let|var|func)\s+)?UIKit\b"#,
            options: .regularExpression
        ) != nil
    }

    /// One-based numbers of the lines in `text` that import UIKit outside a
    /// guarded `#if` branch. An `#else` branch is never a guard, because it
    /// compiles exactly where the guarded condition fails.
    static func unguardedUIKitImports(in text: String) -> [Int] {
        // One entry per open `#if` block: whether the branch being read is guarded.
        var branches: [Bool] = []
        var violations: [Int] = []
        for (index, rawLine) in text.components(separatedBy: "\n").enumerated() {
            var line = Substring(rawLine)
            if let comment = line.range(of: "//") {
                line = line[..<comment.lowerBound]
            }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("#if") {
                branches.append(guardsUIKit(String(trimmed.dropFirst("#if".count))))
            } else if trimmed.hasPrefix("#elseif") {
                if !branches.isEmpty {
                    branches[branches.count - 1] = guardsUIKit(String(trimmed.dropFirst("#elseif".count)))
                }
            } else if trimmed.hasPrefix("#else") {
                if !branches.isEmpty {
                    branches[branches.count - 1] = false
                }
            } else if trimmed.hasPrefix("#endif") {
                _ = branches.popLast()
            } else if isUIKitImport(trimmed), !branches.contains(true) {
                violations.append(index + 1)
            }
        }
        return violations
    }

    @Test("Guarded UIKit imports are accepted")
    func guardedSampleIsAccepted() {
        let sample = """
        import Foundation
        import WebKit
        #if canImport(UIKit)
        import UIKit
        #endif
        #if os(iOS)
        @preconcurrency import UIKit
        #endif
        #if DEBUG
        #if canImport(UIKit) && !os(watchOS) // nested inside an unrelated block
        import UIKit
        #endif
        #endif
        """
        #expect(Self.unguardedUIKitImports(in: sample).isEmpty)
    }

    @Test("Bare UIKit imports are reported with their line numbers")
    func bareSampleIsReported() {
        let sample = """
        import Foundation
        import UIKit
        #if !os(iOS)
        import UIKit
        #endif
        #if os(iOS) || os(macOS)
        import UIKit
        #endif
        #if canImport(UIKit)
        #else
        import UIKit
        #endif
        #if DEBUG
        import class UIKit.UIColor
        #endif
        """
        #expect(Self.unguardedUIKitImports(in: sample) == [2, 4, 7, 11, 14])
    }

    @Test("UIKit imports are guarded so the target builds on macOS", arguments: checkedTargets)
    func uikitImportsAreGuarded(target: String) throws {
        let files = FrameworkSources.swiftFiles(in: target)
        #expect(!files.isEmpty)
        var violations: [String] = []
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            for line in Self.unguardedUIKitImports(in: text) {
                violations.append("\(file.lastPathComponent):\(line) imports UIKit outside an os(iOS) or canImport(UIKit) block")
            }
        }
        #expect(violations.isEmpty, "\(violations.joined(separator: "\n"))")
    }
}
