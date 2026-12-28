import Foundation

/// Locates the Swift sources of the framework targets, so tests can check
/// rules that hold for the source text itself rather than for its behaviour.
enum FrameworkSources {

    static let targets = ["PadReaderCore", "PadReaderData", "PadReaderUI"]

    /// The test targets of the framework, under `Tests/`.
    static let testTargets = ["PadReaderCoreTests", "PadReaderDataTests", "PadReaderUITests"]

    static var root: URL {
        // <package>/Tests/PadReaderCoreTests/FrameworkSources.swift
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources")
    }

    static var testsRoot: URL {
        root.deletingLastPathComponent().appendingPathComponent("Tests")
    }

    static func swiftFiles(in target: String) -> [URL] {
        swiftFiles(under: root.appendingPathComponent(target))
    }

    static func testSwiftFiles(in target: String) -> [URL] {
        swiftFiles(under: testsRoot.appendingPathComponent(target))
    }

    private static func swiftFiles(under targetRoot: URL) -> [URL] {
        guard let enumerator = FileManager.default.enumerator(
            at: targetRoot, includingPropertiesForKeys: nil
        ) else { return [] }
        return enumerator.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
    }
}
