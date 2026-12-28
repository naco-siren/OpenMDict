//
//  ShortcutAvailability.swift
//  PadReaderCore
//
//  Which of a reader's key commands can run right now.
//
//  The platform asks the shell about every command before it lists it or
//  runs its key. Most commands are always available. The ones that are
//  not depend on a few facts about the window and the library, which the
//  shell passes in; the rule itself reads nothing else.
//
//  One rule overrides the rest: while a modal screen is shown, the shell
//  offers no command at all, its own or the platform's, so that a key
//  pressed for the modal screen never acts on what is behind it.
//
//  The facts about the layout and the library arrive as closures, and the
//  rule asks only for the one its answer depends on. A shell that passes
//  live state therefore reads nothing for the many commands the rule has
//  no say about.
//

import Foundation

public enum ShortcutAvailability {

    /// The commands whose availability depends on the window or the
    /// library.
    public enum Command: Equatable, Sendable {
        /// Arrange the open pages in another way. Every arrangement has
        /// the same rule.
        case setPageLayout
        /// Search in the first collection of the list.
        case selectFirstCollection
        /// Search in the collection at this index of the list.
        case selectCollection(at: Int)
        /// Search in the source at this index of the list the
        /// select-source commands reach.
        case selectSource(at: Int)
    }

    /// Whether `command` can run, or `nil` when the rule has no say and
    /// the platform's own answer stands.
    ///
    /// - While a modal screen is shown: `false`, for every command and
    ///   for `nil`.
    /// - `.setPageLayout`: when the layout is not compact.
    /// - `.selectFirstCollection`: always, also in a library without
    ///   collections.
    /// - `.selectCollection(at:)`: when the list has that index.
    /// - `.selectSource(at:)`: when the list of sources has that index.
    /// - `nil`, a command the rule does not know: `nil`.
    ///
    /// - Parameters:
    ///   - command: The command asked about, if it is one of the rule's.
    ///   - isModalShown: Whether the shell presents a modal screen.
    ///   - isCompact: Whether the window is in its compact layout, the
    ///     tab bar, where the pages have one arrangement only. Read once,
    ///     and only for `.setPageLayout` without a modal screen.
    ///   - collectionCount: How many collections the library has, the
    ///     default one included. Read once, and only for
    ///     `.selectCollection(at:)` with an index of 0 or more, without a
    ///     modal screen.
    ///   - sourceCount: How many sources the select-source commands can
    ///     reach. Which list that is, is the caller's to know; 0 when
    ///     there is none. Read once, and only for `.selectSource(at:)`
    ///     with an index of 0 or more, without a modal screen.
    public static func isEnabled(
        _ command: Command?,
        isModalShown: Bool,
        isCompact: @autoclosure () -> Bool,
        collectionCount: @autoclosure () -> Int,
        sourceCount: @autoclosure () -> Int
    ) -> Bool? {
        if isModalShown {
            return false
        }
        switch command {
        case .setPageLayout?:
            return !isCompact()
        case .selectFirstCollection?:
            return true
        case .selectCollection(let index)?:
            return index >= 0 && index < collectionCount()
        case .selectSource(let index)?:
            return index >= 0 && index < sourceCount()
        case nil:
            return nil
        }
    }
}
