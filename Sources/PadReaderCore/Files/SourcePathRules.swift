//
//  SourcePathRules.swift
//  PadReaderCore
//
//  Whether a string that did not originate on this device may be used as
//  part of a path under a library's folders.
//
//  Why. A source's id names its folder, and the names of its files come
//  from a manifest. Both can arrive from elsewhere: a synced record, a
//  manifest fetched from another device, a link inside a page. A path is
//  built by appending such a string to a folder, and the file system gives
//  some strings a meaning of their own: an empty string names the folder
//  itself, ".." names its parent, a "/" starts another level. Code that
//  then removes "the source's folder" removes something else — with an
//  empty id, the whole library.
//
//  The rules never look at the disk, and they compare UTF-8 bytes, because
//  that is what the file system splits on: as a `Character`, a "/" that is
//  followed by a combining mark is not equal to "/", yet on disk it still
//  ends a path component.
//

import Foundation

public enum SourcePathRules {

    /// Longest source id accepted, in UTF-8 bytes. Leaves room for an app
    /// to derive record or file names from the id without passing the
    /// 255-byte limit of a file name.
    static let maximumSourceIDLength = 128

    /// Whether `name` is exactly one level of a path: not empty, not "."
    /// and not "..", and containing neither "/" nor a NUL byte.
    static func isSingleComponent(_ name: String) -> Bool {
        let bytes = name.utf8
        guard !bytes.isEmpty, !bytes.contains(where: { $0 == 0x2F || $0 == 0 }) else {
            return false
        }
        return !bytes.elementsEqual(".".utf8) && !bytes.elementsEqual("..".utf8)
    }

    /// Whether `id` can name a source's folder directly inside the
    /// library's root.
    ///
    /// An id is 1 to 128 bytes, each an ASCII letter, a digit, ".", "_" or
    /// "-", and the first is not ".".
    ///
    /// The rule lists what is allowed rather than what is not. Besides
    /// ruling out an empty id, ".", ".." and "/", that leaves no room for
    /// names the file system or its listings spell in more than one way
    /// (composed and decomposed accents, invisible characters), which
    /// would let two different ids name the same folder. A leading "." is
    /// refused because such names are hidden, and a library keeps its own
    /// working folders under them.
    public static func isUsableSourceID(_ id: String) -> Bool {
        let bytes = id.utf8
        guard let first = bytes.first, first != 0x2E, bytes.count <= maximumSourceIDLength else {
            return false
        }
        return bytes.allSatisfy { byte in
            switch byte {
            case 0x30...0x39, 0x41...0x5A, 0x61...0x7A, 0x2E, 0x5F, 0x2D: return true
            default: return false
            }
        }
    }

    /// Whether `name` can name a file directly inside the folder it is
    /// appended to: not empty, not "." and not "..", and containing neither
    /// "/" nor a NUL byte. A leading dot, spaces and any length are allowed,
    /// since files a reader picks can have them.
    public static func isUsableFileName(_ name: String) -> Bool {
        isSingleComponent(name)
    }

    /// Whether a relative path such as "img/a.png" has a ".." level, which
    /// would let it climb out of the folder it is appended to.
    ///
    /// Levels are what lies between "/" bytes; empty levels ("a//b", a
    /// leading or trailing "/") are ignored.
    public static func hasParentLevel(_ path: String) -> Bool {
        path.utf8.split(separator: 0x2F).contains { $0.elementsEqual("..".utf8) }
    }
}
