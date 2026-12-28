//
//  EntryRow.swift
//  PadReaderUI
//
//  One row of a saved-entry or history list, and how often and how
//  recently an entry was opened.
//
//  Why: a row's place in a list must not move when its title, date, source
//  name or availability change, so rows compare by entry alone; a list
//  reads every row again at each reload and redraws them all.
//

import Foundation
import PadReaderCore

/// One row of a saved-entry or history list: an entry, the title to show
/// for it, the date the list orders it by, and its source.
///
/// Two rows are equal when they are for the same entry, whatever else they
/// carry.
public struct EntryRow: Hashable, Sendable {
    /// The entry the row stands for.
    public let entry: EntryReference
    /// The title to show; nil shows the entry's key. Keys are opaque, so a
    /// provider whose keys are not meant to be read gives a title.
    public let title: String?
    /// When the entry was saved, or, in a history list, last opened; nil
    /// when not known.
    public let date: Date?
    /// The name of the entry's source; empty when the provider knows none.
    public let sourceTitle: String
    /// Whether the entry's source is available. The saved-entry and history
    /// lists dim the rows of sources that are not, and still pass taps on
    /// them on; a query list leaves such rows out.
    public let isSourceAvailable: Bool
    /// What the provider needs to remove the stored record the row stands
    /// for; nil when there is none yet. Only the provider that made the
    /// row reads it.
    public let recordID: (any Sendable)?

    public init(
        entry: EntryReference,
        title: String? = nil,
        date: Date?,
        sourceTitle: String,
        isSourceAvailable: Bool,
        recordID: (any Sendable)? = nil
    ) {
        self.entry = entry
        self.title = title
        self.date = date
        self.sourceTitle = sourceTitle
        self.isSourceAvailable = isSourceAvailable
        self.recordID = recordID
    }

    public static func == (lhs: EntryRow, rhs: EntryRow) -> Bool {
        lhs.entry == rhs.entry
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(entry)
    }
}

/// How often and how recently an entry was opened.
public struct EntryUsage: Equatable, Sendable {
    /// The most recent opening.
    public let lastOpenedAt: Date
    /// Every opening counted together.
    public let openCount: Int

    public init(lastOpenedAt: Date, openCount: Int) {
        self.lastOpenedAt = lastOpenedAt
        self.openCount = openCount
    }
}
