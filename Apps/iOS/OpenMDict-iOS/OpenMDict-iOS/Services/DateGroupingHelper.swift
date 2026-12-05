//
//  DateGroupingHelper.swift
//  OpenMDict-iOS
//
//  Groups dated items into sections under OpenMDict's date headings
//  (Today, Yesterday, 2 Days Ago, …): PadReaderCore's DateBucket finds
//  each item's bucket, and `DateBucket.openMDictTitle` names it.
//
//  The history service groups lookup records with it, and OpenMDict's
//  bookmarks and history lists show these headings. The Action Extension
//  compiles this file because HistoryItem adopts DateGroupable; it groups
//  nothing itself.
//
//  Thread-safety: all types and the free function are `nonisolated`,
//  safe to call from any isolation context.
//

import Foundation
import PadReaderCore

// MARK: - Protocol

/// Conforming types can be grouped into date-based sections.
nonisolated protocol DateGroupable {
    var groupingDate: Date? { get }
}

// MARK: - Section Type

/// A single date section produced by `groupItemsByDate`.
nonisolated struct DateSection<Item> {
    let title: String
    var items: [Item]
}

// MARK: - Grouping Function

/// Groups items into date sections under `DateBucket.openMDictTitle`'s
/// headings, counted in the current calendar from now.
///
/// Sections are ordered by their first item's date, newest first; items
/// keep their input order, which need not be sorted. Items whose
/// `groupingDate` is nil form a last section titled `unknownSectionTitle`,
/// or are dropped when it is nil.
nonisolated func groupItemsByDate<T: DateGroupable>(
    _ items: [T],
    unknownSectionTitle: String? = nil
) -> [DateSection<T>] {
    DateBucket.groupByDate(
        items,
        date: { $0.groupingDate },
        title: { $0.openMDictTitle },
        undatedTitle: unknownSectionTitle,
        now: Date(),
        calendar: .current
    )
    .map { DateSection(title: $0.title, items: $0.items) }
}

// MARK: - Headings

extension DateBucket {
    /// The heading OpenMDict shows for the bucket. A month of this year is
    /// named from the moment it starts, in the current locale, calendar and
    /// time zone: the calendar the buckets are counted in.
    nonisolated var openMDictTitle: String {
        switch self {
        case .today: return L10n.HistorySection.today
        case .yesterday: return L10n.HistorySection.yesterday
        case .daysAgo(let days): return L10n.HistorySection.daysAgo(days)
        case .weeksAgo(let weeks): return L10n.HistorySection.weeksAgo(weeks)
        case .earlierThisMonth: return L10n.HistorySection.earlierThisMonth
        case .lastMonth: return L10n.HistorySection.lastMonth
        case .month(let start):
            let formatter = DateFormatter()
            formatter.setLocalizedDateFormatFromTemplate("MMMM yyyy")
            return formatter.string(from: start)
        case .lastYear: return L10n.HistorySection.lastYear
        case .year(let year): return "\(year)"
        }
    }
}
