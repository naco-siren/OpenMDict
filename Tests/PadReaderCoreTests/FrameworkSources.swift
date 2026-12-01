import Foundation

/// Locates the Swift sources of the framework targets, so tests can check
/// rules that hold for the source text itself rather than for its behaviour.
enum FrameworkSources {

    static let targets = ["PadReaderCore", "PadReaderData", "PadReaderUI"]

    static var root: URL {
        // <package>/Tests/PadReaderCoreTests/FrameworkSources.swift
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources")
    }

    static func swiftFiles(in target: String) -> [URL] {
        let targetRoot = root.appendingPathComponent(target)
        guard let enumerator = FileManager.default.enumerator(
            at: targetRoot, includingPropertiesForKeys: nil
        ) else { return [] }
        return enumerator.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
    }
}
