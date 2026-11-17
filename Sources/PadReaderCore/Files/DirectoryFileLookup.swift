//
//  DirectoryFileLookup.swift
//  PadReaderCore
//
//  Reads a named file from a directory, tolerating a difference in letter
//  case between the name that content asks for and the name on disk.
//
//  Content authored on a case-insensitive file system routinely references
//  `Style.css` while shipping `style.css`; the storage volume on iOS is
//  case-sensitive, so an exact lookup alone would miss it.
//

import Foundation

public enum DirectoryFileLookup {

    public struct Match: Sendable {
        /// The file's contents.
        public let data: Data
        /// The name the file has on disk (differs from the requested name
        /// only when the match was case-insensitive).
        public let fileName: String
        /// `false` when the file was found by ignoring letter case.
        public let isExact: Bool
    }

    /// - Parameters:
    ///   - fileName: The requested name, relative to `directory`.
    ///   - directory: The directory to look in (not searched recursively).
    ///   - options: Reading options, e.g. `.mappedIfSafe` for large
    ///     read-only files that should stay file-backed.
    /// - Returns: `nil` when the directory or the file does not exist, or
    ///   when `fileName` has a `..` component: a lookup never leaves
    ///   `directory`.
    public static func read(
        _ fileName: String,
        in directory: URL,
        options: Data.ReadingOptions = []
    ) -> Match? {
        guard !fileName.split(separator: "/").contains("..") else { return nil }

        let fileManager = FileManager.default

        let exactURL = directory.appendingPathComponent(fileName)
        if fileManager.fileExists(atPath: exactURL.path),
           let data = try? Data(contentsOf: exactURL, options: options) {
            return Match(data: data, fileName: fileName, isExact: true)
        }

        guard let contents = try? fileManager.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil
        ) else { return nil }

        let lowercased = fileName.lowercased()
        for fileURL in contents where fileURL.lastPathComponent.lowercased() == lowercased {
            if let data = try? Data(contentsOf: fileURL, options: options) {
                return Match(data: data, fileName: fileURL.lastPathComponent, isExact: false)
            }
        }
        return nil
    }
}
