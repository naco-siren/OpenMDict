//
//  SourceFolderState.swift
//  PadReaderCore
//
//  Two questions about the folders a library keeps its content sources in,
//  answered from facts the app reads off the file system.
//
//  Why "abandoned". Each source lives in a folder of its own. A folder
//  that does not hold a complete source is either an import still being
//  written or the leftovers of one that was killed half way. The two look
//  the same except for age: an import in progress keeps touching its
//  folder, leftovers do not. Leftovers have to be told apart because they
//  would otherwise count as "installed" forever and block a fresh fetch
//  (see `RemoteAddGate.local`), while a folder that is still being written
//  must never be removed.
//
//  Why "any source on disk". The table of metadata rows can be empty for a
//  while although every source is still present (a sync store that is being
//  rebuilt). Code that decides whether this is a first install must
//  therefore also look at the folders themselves.
//
//  The probes that cost a file-system call are closures, made only when
//  the answer depends on them, in the documented order. The list of folder
//  names is the exception: the caller reads it before asking.
//

import Foundation

public enum SourceFolderState {

    /// Whether a source's folder is the leftovers of an import that stopped,
    /// rather than a complete source or an import still in progress.
    ///
    /// Returns `true` only when all three hold:
    /// 1. the folder does not hold a complete source,
    /// 2. the folder's modification date can be read,
    /// 3. `now.timeIntervalSince(lastModified)` is strictly greater than
    ///    `threshold`.
    ///
    /// The comparison is strict: a folder modified exactly `threshold`
    /// seconds ago is not abandoned. A folder whose date cannot be read
    /// (`nil`) is not abandoned. A date in the future gives a negative age,
    /// which is not greater than any non-negative threshold. A `threshold`
    /// that is not a number is never exceeded.
    ///
    /// Evaluation order: `isComplete` first; `lastModified` only when the
    /// folder is not complete; `now` last, only when a date was read. Each
    /// is evaluated at most once.
    ///
    /// - Parameters:
    ///   - isComplete: The folder holds everything needed to load the source.
    ///   - lastModified: The folder's modification date, or `nil` when it
    ///     cannot be read (the folder is missing, its attributes cannot be
    ///     read, or they carry no date).
    ///   - now: Current time. Read after the two probes, so the time they
    ///     take counts towards the folder's age.
    ///   - threshold: Seconds the folder must have been untouched for, not
    ///     inclusive.
    public static func isAbandoned(
        isComplete: @autoclosure () -> Bool,
        lastModified: @autoclosure () -> Date?,
        now: @autoclosure () -> Date,
        threshold: TimeInterval
    ) -> Bool {
        guard !isComplete(), let modified = lastModified() else { return false }
        return now().timeIntervalSince(modified) > threshold
    }

    /// Whether at least one of the listed folders holds a source's manifest.
    ///
    /// Names are examined in the order given. A name that begins with "."
    /// is skipped without asking `hasManifest` (hidden entries and the
    /// library's own working folders are not sources). The prefix test is
    /// `String.hasPrefix`, which compares whole characters: a name whose
    /// first character is a full stop joined with a combining mark does not
    /// begin with "." and is asked about. An empty name is asked about too.
    /// The search stops at the first name for which `hasManifest` returns
    /// `true`; later names are not asked about. An empty list gives `false`
    /// without asking anything.
    ///
    /// - Parameters:
    ///   - folderNames: Names of the entries in the library's root folder.
    ///     Pass an empty list when the folder cannot be listed.
    ///   - hasManifest: Whether the folder of that name contains a manifest
    ///     file.
    public static func hasAnySource(
        folderNames: [String],
        hasManifest: (String) -> Bool
    ) -> Bool {
        folderNames.contains { name in
            !name.hasPrefix(".") && hasManifest(name)
        }
    }
}
