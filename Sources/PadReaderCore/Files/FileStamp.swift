//
//  FileStamp.swift
//  PadReaderCore
//
//  A cheap way to tell whether a file is still the one that was looked at
//  before, and a small record that ties a content hash to the file it was
//  computed from.
//
//  Why a stamp. Hashing a large file reads all of it, which takes seconds.
//  An app that wants to know which build of a file it has therefore hashes
//  it once and writes the answer down. The answer is only good for as long
//  as the file is not replaced, and a file can be replaced in place under
//  the same name. The file's size and modification date are read in one
//  call and change whenever the file is replaced in the ordinary ways, so
//  the hash is written down together with them and trusted only while they
//  still match.
//
//  What a stamp does not prove. Two different files of the same size with
//  the same modification date have equal stamps. A stamp says "very likely
//  unchanged", not "identical".
//
//  What stays with the caller: where the record file is, which file it
//  describes, and when to hash. Nothing here creates a folder, removes a
//  file or logs.
//
//  The rules, which callers rely on:
//
//  - `FileStamp.of` makes exactly one file-system call. `read(at:)` makes
//    one read; `write(to:)` makes one write, through a temporary file that
//    is then renamed over the old one.
//  - Stamps are compared with `==` on both members. The modification date
//    is kept as the `Double` the system reports, fraction included, and is
//    never rounded: a date that differs by a fraction of a second is a
//    different stamp.
//  - A record read from a file is used as it was written. In particular the
//    hash is returned with the letter case found in the file; only
//    `init(hash:stamp:)` lowercases.
//  - The JSON form of both types is fixed, because records written by
//    earlier builds are on users' devices: a record is an object with the
//    keys "sha256" (a string) and "stamp" (an object with the keys "size",
//    an integer, and "modified", a number of seconds since 1970). The key
//    "sha256" is kept for every kind of hash.
//

import Foundation

/// The size and modification date of a file at one moment.
public struct FileStamp: Codable, Equatable, Sendable {

    /// The size in bytes, as the file system reports it.
    public let size: Int64
    /// The modification date in seconds since 1970, fraction included.
    public let modified: Double

    public init(size: Int64, modified: Double) {
        self.size = size
        self.modified = modified
    }

    /// The stamp of the item at `url` as it is now.
    ///
    /// Makes one call, `FileManager.default.attributesOfItem(atPath:)` with
    /// `url.path`, and returns `nil` when it throws (nothing at the path, or
    /// the path cannot be examined) or when the attributes lack a size or a
    /// modification date. A symbolic link is not followed: the stamp is the
    /// link's own. A folder has a stamp too; its size is whatever the file
    /// system reports for a folder.
    public static func of(_ url: URL) -> FileStamp? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = (attrs[.size] as? NSNumber)?.int64Value,
              let date = attrs[.modificationDate] as? Date else { return nil }
        return FileStamp(size: size, modified: date.timeIntervalSince1970)
    }
}

/// A content hash together with the stamp of the file it was computed from.
public struct StampedContentHash: Codable, Equatable, Sendable {

    /// The hash. Lowercase when the value was made with `init(hash:stamp:)`;
    /// as found in the file when the value was read or decoded.
    public let hash: String
    /// The stamp the file had when it was hashed.
    public let stamp: FileStamp

    /// The names in the JSON form. They are what earlier builds wrote and
    /// must not change.
    private enum CodingKeys: String, CodingKey {
        case hash = "sha256"
        case stamp
    }

    /// A record of `hash`, stored as `hash.lowercased()`, for a file that
    /// had `stamp`. Touches nothing on disk.
    public init(hash: String, stamp: FileStamp) {
        self.hash = hash.lowercased()
        self.stamp = stamp
    }

    /// The recorded hash when the file still has the stamp it was hashed
    /// with, else `nil`.
    ///
    /// - Parameter current: The file's stamp now, or `nil` when it has none
    ///   (the file is gone). `nil` always gives `nil`.
    public func hash(ifCurrentFor current: FileStamp?) -> String? {
        guard let current, current == stamp else { return nil }
        return hash
    }

    // MARK: - Reading

    /// Reads a record from the file at `url`.
    ///
    /// Two steps, the second only when the first succeeded: `Data(contentsOf:)`,
    /// then `JSONDecoder()` with its default settings. Returns `nil` when
    /// either throws: nothing at the path, a folder at the path, bytes that
    /// are not JSON, or JSON of another shape. Keys other than the two that
    /// are expected are ignored.
    public static func read(at url: URL) -> StampedContentHash? {
        guard let data = try? Data(contentsOf: url),
              let record = try? JSONDecoder().decode(StampedContentHash.self, from: data) else { return nil }
        return record
    }

    // MARK: - Writing

    /// The bytes of the record's file: `JSONEncoder()` with its default
    /// settings. Throws only for a stamp whose modification date is not a
    /// finite number, which JSON cannot hold.
    public func encoded() throws -> Data {
        try JSONEncoder().encode(self)
    }

    /// Writes the record to the file at `url`, replacing what is there.
    ///
    /// Two steps, the second only when the first succeeded: `encoded()`,
    /// then `Data.write(to:options: .atomic)`. No folder is created.
    ///
    /// - Returns: `true` when the file was written. `false` when encoding
    ///   or the write threw; the item at the path is then left as it was.
    @discardableResult
    public func write(to url: URL) -> Bool {
        guard let data = try? encoded() else { return false }
        do {
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }
}
