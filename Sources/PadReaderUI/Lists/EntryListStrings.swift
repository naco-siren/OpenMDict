//
//  EntryListStrings.swift
//  PadReaderUI
//
//  The copy of the saved-entry list and the history list, and the English
//  date headings both start from.
//
//  The framework ships no string catalog, so the defaults are plain
//  English; an app that localizes passes its own strings. A sentence that
//  names an entry and its source is one closure, so a translation can
//  order and phrase the whole sentence its own way.
//

import Foundation
import PadReaderCore

/// The text the saved-entry list shows.
public struct SavedEntryListStrings: Sendable {
    /// The list's title.
    public var title: String
    /// The title of the button that opens the sort menu.
    public var sortMenu: String
    /// The sort menu's name for ordering by the date each entry was saved.
    public var bySavedDate: String
    /// The sort menu's name for ordering by the date each entry was last
    /// opened.
    public var byLastOpened: String
    /// The sort menu's name for ordering by how often each entry was opened.
    public var byOpenCount: String
    /// The sort menu's name for oldest or least opened first.
    public var ascending: String
    /// The sort menu's name for newest or most opened first.
    public var descending: String
    /// The title of the button that removes every row, and of its
    /// confirmation.
    public var clearAll: String
    /// The message of the confirmation before every row is removed.
    public var clearAllMessage: String
    /// The title of a row's remove action, and of its confirmation.
    public var remove: String
    /// The message of the confirmation before a row is removed. Receives
    /// the row's title, or its key when it has none, and its source's
    /// name, which may be empty.
    public var removeMessage: @Sendable (_ title: String, _ sourceTitle: String) -> String
    /// The confirmations' button that keeps the rows.
    public var cancel: String
    /// The confirmations' destructive button.
    public var delete: String
    /// The title shown when nothing is saved.
    public var emptyTitle: String
    /// The message shown when nothing is saved.
    public var emptyMessage: String
    /// Shown under a row whose source is not available, after the source's
    /// name when it has one.
    public var sourceUnavailable: String
    /// The heading of each date group.
    public var dateTitle: @Sendable (DateBucket) -> String
    /// The heading of the rows never opened, last in the last-opened order.
    public var undatedTitle: String

    public init(
        title: String = "Bookmarks",
        sortMenu: String = "Sort By",
        bySavedDate: String = "Date Added",
        byLastOpened: String = "Last Opened",
        byOpenCount: String = "Times Opened",
        ascending: String = "Ascending",
        descending: String = "Descending",
        clearAll: String = "Clear All",
        clearAllMessage: String = "Remove all bookmarks?",
        remove: String = "Remove Bookmark",
        removeMessage: @escaping @Sendable (_ title: String, _ sourceTitle: String) -> String = { title, sourceTitle in
            "\u{201C}\(title)\u{201D}\nfrom \(sourceTitle)\nwill be removed from your bookmarks."
        },
        cancel: String = "Cancel",
        delete: String = "Delete",
        emptyTitle: String = "No Bookmarks",
        emptyMessage: String = "Pages you bookmark appear here.",
        sourceUnavailable: String = "Source not available",
        dateTitle: @escaping @Sendable (DateBucket) -> String = { EntryListDates.englishTitle($0) },
        undatedTitle: String = "Never Opened"
    ) {
        self.title = title
        self.sortMenu = sortMenu
        self.bySavedDate = bySavedDate
        self.byLastOpened = byLastOpened
        self.byOpenCount = byOpenCount
        self.ascending = ascending
        self.descending = descending
        self.clearAll = clearAll
        self.clearAllMessage = clearAllMessage
        self.remove = remove
        self.removeMessage = removeMessage
        self.cancel = cancel
        self.delete = delete
        self.emptyTitle = emptyTitle
        self.emptyMessage = emptyMessage
        self.sourceUnavailable = sourceUnavailable
        self.dateTitle = dateTitle
        self.undatedTitle = undatedTitle
    }

    /// The English defaults.
    public static let english = SavedEntryListStrings()
}

/// The text the history list shows.
public struct HistoryListStrings: Sendable {
    /// The list's title.
    public var title: String
    /// The title of the button, and before iOS 16 of the menu item, that
    /// removes the whole history.
    public var clearAll: String
    /// The title of the confirmation before the whole history is removed.
    public var clearAllTitle: String
    /// The message of that confirmation.
    public var clearAllMessage: String
    /// A row's delete action, and the confirmation's destructive button.
    public var delete: String
    /// The confirmation's button that keeps the history.
    public var cancel: String
    /// The title shown when the history is empty.
    public var emptyTitle: String
    /// The message shown when the history is empty.
    public var emptyMessage: String
    /// Shown under a row whose source is not available, after the source's
    /// name when it has one.
    public var sourceUnavailable: String
    /// The heading of each date group.
    public var dateTitle: @Sendable (DateBucket) -> String

    public init(
        title: String = "History",
        clearAll: String = "Clear All",
        clearAllTitle: String = "Clear All History?",
        clearAllMessage: String = "All history will be removed. This cannot be undone.",
        delete: String = "Delete",
        cancel: String = "Cancel",
        emptyTitle: String = "No History",
        emptyMessage: String = "Pages you open appear here.",
        sourceUnavailable: String = "Source not available",
        dateTitle: @escaping @Sendable (DateBucket) -> String = { EntryListDates.englishTitle($0) }
    ) {
        self.title = title
        self.clearAll = clearAll
        self.clearAllTitle = clearAllTitle
        self.clearAllMessage = clearAllMessage
        self.delete = delete
        self.cancel = cancel
        self.emptyTitle = emptyTitle
        self.emptyMessage = emptyMessage
        self.sourceUnavailable = sourceUnavailable
        self.dateTitle = dateTitle
    }

    /// The English defaults.
    public static let english = HistoryListStrings()
}

/// The English date headings the lists' strings start from. Default
/// arguments of the public initializers call it, so it is usable from
/// inlinable code.
@usableFromInline
enum EntryListDates {
    @usableFromInline
    static func englishTitle(_ bucket: DateBucket) -> String {
        switch bucket {
        case .today: return "Today"
        case .yesterday: return "Yesterday"
        case .daysAgo(let days): return "\(days) Days Ago"
        case .weeksAgo(let weeks): return weeks == 1 ? "1 Week Ago" : "\(weeks) Weeks Ago"
        case .earlierThisMonth: return "Earlier This Month"
        case .lastMonth: return "Last Month"
        case .month(let start): return englishMonth(start)
        case .lastYear: return "Last Year"
        case .year(let year): return "\(year)"
        }
    }

    /// A month and its year in English, named in the current calendar and
    /// its time zone: the lists' default calendar, so the month named is
    /// the one the rows were grouped into. A list grouped in another
    /// calendar passes its own `dateTitle`.
    static func englishMonth(_ start: Date) -> String {
        let calendar = Calendar.current
        let formatter = DateFormatter()
        // The locale first: setting it resets the formatter's calendar.
        formatter.locale = Locale(identifier: "en_US")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.setLocalizedDateFormatFromTemplate("MMMM yyyy")
        return formatter.string(from: start)
    }
}
