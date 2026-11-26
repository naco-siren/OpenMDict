//
//  FileReplacement.swift
//  PadReaderCore
//
//  Replaces one file in place with a new version of itself, in a way that
//  can be undone and that a kill at any moment leaves repairable.
//
//  Why not simply copy over the file. A source's main file is large and is
//  usually open in a reader while it is being replaced. Copying over it
//  would hand that reader a mix of old and new bytes, and a kill half way
//  would leave a file that is neither version. Renaming a finished copy
//  over it would be whole, but the old version would be gone before anyone
//  knows whether the new one opens.
//
//  What is done instead, for a file called `<name>`:
//
//  1. `stage`: the new version is copied next to the file as
//     `.<name>.updating`. The file itself is untouched, so the copy can be
//     checked, or thrown away, at leisure.
//  2. `swapIn`: `rename(<name>, .<name>.previous)`, then
//     `rename(.<name>.updating, <name>)`. Both renames stay inside one
//     folder, and each is atomic. A reader that has the old file open keeps
//     reading the old bytes: the open file follows the rename and outlives
//     its removal.
//  3. When the new file has opened, `discardPrevious` removes
//     `.<name>.previous`. When it does not open, `restore` renames
//     `.<name>.previous` back over it.
//
//  A kill leaves one of three states behind: a `.<name>.updating` alone
//  (killed before the swap: the file is still the old one, the copy may be
//  partial); a `.<name>.previous` with no `<name>`, and the
//  `.<name>.updating` still beside it (killed between the two renames: the
//  old file must be put back and the staged copy removed); or a
//  `.<name>.previous` next to `<name>` (killed after the swap: the new file
//  stays, the old one goes). `leftover(named:)` tells the kind of item by
//  its name; whether `<name>` exists tells the last two states apart.
//  Walking the folders and acting on what is found is the app's job; this
//  type only says what a name is.
//
//  The four file operations run off the caller's thread, each in a detached
//  task that the call waits for. They do not check that the file and its
//  replacement are regular files, that the names are free of clashes with
//  other hidden files, or that two replacements of the same file do not run
//  at once: the caller arranges that.
//

import Foundation

public enum FileReplacement {

    // MARK: - Names

    /// Where the new version of `file` is staged: `.<name>.updating` in the
    /// same folder, built as
    /// `file.deletingLastPathComponent().appendingPathComponent(".\(file.lastPathComponent).updating")`.
    public static func stagedURL(for file: URL) -> URL {
        file.deletingLastPathComponent().appendingPathComponent(".\(file.lastPathComponent).updating")
    }

    /// Where the old version of `file` is kept after a swap:
    /// `.<name>.previous` in the same folder, built as
    /// `file.deletingLastPathComponent().appendingPathComponent(".\(file.lastPathComponent).previous")`.
    public static func previousURL(for file: URL) -> URL {
        file.deletingLastPathComponent().appendingPathComponent(".\(file.lastPathComponent).previous")
    }

    // MARK: - Replacing

    /// Copies `source` next to `file` under the staged name and returns
    /// that URL. `file` itself is not looked at and need not exist.
    ///
    /// In a detached task of priority `.userInitiated`, in this order:
    /// whatever is at the staged name is removed (an error, such as nothing
    /// being there, is ignored); `source` is copied there with
    /// `FileManager.copyItem(at:to:)`. When the copy throws, whatever it
    /// left at the staged name is removed (errors ignored) and the copy's
    /// error is thrown as it is. A failed call therefore leaves nothing at
    /// the staged name, including a staged file that was there before.
    public static func stage(_ source: URL, for file: URL) async throws -> URL {
        let staged = stagedURL(for: file)
        try await Task.detached(priority: .userInitiated) {
            try? FileManager.default.removeItem(at: staged)
            do {
                try FileManager.default.copyItem(at: source, to: staged)
            } catch {
                // e.g. disk full: do not leave a partial copy behind
                try? FileManager.default.removeItem(at: staged)
                throw error
            }
        }.value
        return staged
    }

    /// Puts `staged` in the place of `file` and keeps the old file under
    /// the previous name.
    ///
    /// In a detached task of priority `.userInitiated`, in this order:
    ///
    /// 1. Whatever is at the previous name is removed (errors ignored).
    /// 2. `rename(file.path, previous.path)`. When it fails, a `POSIXError`
    ///    with the code in `errno` is thrown (`.EIO` when `errno` is not a
    ///    known code) and nothing else is done: `staged` is still there.
    /// 3. `rename(staged.path, file.path)`. When it fails, its `errno` is
    ///    read, then `rename(previous.path, file.path)` puts the old file
    ///    back (the result of that rename is ignored), then a `POSIXError`
    ///    with the code read is thrown.
    ///
    /// `staged` is not removed when the call throws. An old previous file
    /// is gone after step 1 whether or not the rest succeeds.
    public static func swapIn(_ staged: URL, for file: URL) async throws {
        let previous = previousURL(for: file)
        try await Task.detached(priority: .userInitiated) {
            try? FileManager.default.removeItem(at: previous)
            guard rename(file.path, previous.path) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            guard rename(staged.path, file.path) == 0 else {
                let code = POSIXErrorCode(rawValue: errno) ?? .EIO
                _ = rename(previous.path, file.path)
                throw POSIXError(code)
            }
        }.value
    }

    /// Puts the previous file back in the place of `file`, replacing what
    /// is there. For a replacement that did not open.
    ///
    /// In a detached task of priority `.userInitiated`: when
    /// `FileManager.default.fileExists(atPath:)` finds something at the
    /// previous name, `rename(previous.path, file.path)`; its result is
    /// ignored. When nothing is there, nothing is done.
    public static func restore(_ file: URL) async {
        let previous = previousURL(for: file)
        await Task.detached(priority: .userInitiated) {
            if FileManager.default.fileExists(atPath: previous.path) {
                _ = rename(previous.path, file.path)
            }
        }.value
    }

    /// Removes the previous file of `file`. For a replacement that opened.
    ///
    /// In a detached task of priority `.utility`:
    /// `FileManager.default.removeItem(at:)` on the previous name; an
    /// error, such as nothing being there, is ignored.
    public static func discardPrevious(for file: URL) async {
        let previous = previousURL(for: file)
        await Task.detached(priority: .utility) {
            try? FileManager.default.removeItem(at: previous)
        }.value
    }

    // MARK: - After a kill

    /// What the name of an item says about an interrupted replacement.
    public enum Leftover: Equatable, Sendable {
        /// The name is not one this type gives out.
        case notALeftover
        /// A staged copy. The replacement never reached the swap; the copy
        /// may be partial and is to be removed.
        case staged
        /// The old version of the file called `originalName` in the same
        /// folder. When that file exists the swap completed and this item
        /// is to be removed; when it does not, the kill came between the
        /// two renames and this item is to be renamed back to it.
        case previous(originalName: String)
    }

    /// Classifies the name of one item in a folder (the name alone, not a
    /// path).
    ///
    /// The tests are made in this order, and the first that applies decides:
    ///
    /// 1. A name that does not begin with `"."` is `.notALeftover`.
    /// 2. A name that ends with `".updating"` is `.staged`.
    /// 3. A name that ends with `".previous"` is `.previous`. The original
    ///    name is what is left after taking one character off the front and
    ///    then up to nine off the end (nine being the length of
    ///    `".previous"`).
    /// 4. Anything else is `.notALeftover`.
    ///
    /// Nothing checks that the name was made by `stagedURL(for:)` or
    /// `previousURL(for:)`, so some names give answers a caller must be
    /// ready for:
    ///
    /// - `".updating"` is `.staged`: the leading dot and the suffix may be
    ///   the same dot.
    /// - `".previous"` and `"..previous"` are both
    ///   `.previous(originalName: "")`. An empty name appended to a folder
    ///   names the folder itself.
    /// - `".a.updating.previous"` is `.previous(originalName: "a.updating")`
    ///   and `".a.previous.updating"` is `.staged`: only the end counts,
    ///   and `".updating"` is tried first.
    /// - `".x.previous.previous"` is `.previous(originalName: "x.previous")`:
    ///   the suffix is taken off once.
    ///
    /// Beginnings and endings are compared the way `String.hasPrefix` and
    /// `String.hasSuffix` compare, character by character: a dot or a final
    /// letter that carries a combining mark is a different character and
    /// does not match.
    public static func leftover(named name: String) -> Leftover {
        guard name.hasPrefix(".") else { return .notALeftover }
        if name.hasSuffix(".updating") {
            return .staged
        } else if name.hasSuffix(".previous") {
            let original = String(name.dropFirst().dropLast(".previous".count))
            return .previous(originalName: original)
        }
        return .notALeftover
    }
}
