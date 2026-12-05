//
//  DateBucket.swift
//  PadReaderCore
//
//  How long ago something happened, in the steps a list groups dated rows
//  by, and the grouping itself.
//
//  Why: lists of saved and opened entries head their rows with how long
//  ago each happened. The steps are the same for any content; the
//  headings' text is each app's, so the grouping takes the headings from
//  the caller and holds no text of its own. Rows whose headings read the
//  same share one group, so a list can use the heading as the group's
//  identity.
//

import Foundation

/// How long before now a date lies, in the steps a list groups by: each of
/// the last seven days, whole weeks within this month, the rest of this
/// month, last month, each earlier month of this year, last year, and each
/// earlier year.
public enum DateBucket: Hashable, Sendable {
    /// Today, or later.
    case today
    /// The day before today.
    case yesterday
    /// Two to six days before today; the payload counts the days.
    case daysAgo(Int)
    /// One or two whole weeks before today, still in this month; the
    /// payload counts the weeks.
    case weeksAgo(Int)
    /// Earlier in this month than that.
    case earlierThisMonth
    /// Last month.
    case lastMonth
    /// A month of this year before last month, named by the moment it
    /// starts in the calendar used for grouping. A heading names the month
    /// from that moment, so in a calendar whose era changes partway through
    /// a month the heading carries the era at the month's start.
    case month(start: Date)
    /// Last year.
    case lastYear
    /// A year before last year, as the calendar numbers it.
    case year(Int)
}

/// Rows that share a heading, in the order they were given.
public struct DateGroup<Item> {
    /// The caller's heading for the bucket of the group's first row, or the
    /// heading of the rows without a date.
    public let title: String
    /// The group's rows.
    public let items: [Item]
}

extension DateGroup: Sendable where Item: Sendable {}

extension DateBucket {

    /// Groups `items` under date headings.
    ///
    /// Dated rows keep their given order inside a group, which need not
    /// be sorted, and rows without a date follow them in their given
    /// order. Groups are ordered by the date of their first row, newest
    /// first, and a group of rows without a date comes last. Rows whose
    /// buckets have the same heading share one group. Rows without a date
    /// are left out when `undatedTitle` is nil; otherwise they form a group
    /// under it, or follow the rows of the dated group that already has
    /// that heading, so no two groups share a heading.
    ///
    /// - Parameters:
    ///   - date: The date a row is grouped by.
    ///   - title: The heading for a bucket, asked once per bucket.
    ///   - undatedTitle: The heading of the rows without a date, or nil to
    ///     leave them out.
    ///   - now: The moment today is taken from.
    ///   - calendar: The calendar, with its time zone, that days, weeks,
    ///     months and years are counted in.
    public static func groupByDate<Item>(
        _ items: [Item],
        date: (Item) -> Date?,
        title: (DateBucket) -> String,
        undatedTitle: String?,
        now: Date,
        calendar: Calendar
    ) -> [DateGroup<Item>] {
        guard !items.isEmpty else { return [] }
        let edges = Edges(now: now, calendar: calendar)

        var groups: [(title: String, items: [Item])] = []
        var groupIndex: [String: Int] = [:]
        var headings: [DateBucket: String] = [:]
        var undated: [Item] = []

        for item in items {
            guard let itemDate = date(item) else {
                undated.append(item)
                continue
            }
            let bucket = edges.bucket(for: itemDate)
            let heading: String
            if let known = headings[bucket] {
                heading = known
            } else {
                heading = title(bucket)
                headings[bucket] = heading
            }
            if let index = groupIndex[heading] {
                groups[index].items.append(item)
            } else {
                groupIndex[heading] = groups.count
                groups.append((title: heading, items: [item]))
            }
        }

        if let undatedTitle, !undated.isEmpty {
            if let index = groupIndex[undatedTitle] {
                groups[index].items.append(contentsOf: undated)
            } else {
                groups.append((title: undatedTitle, items: undated))
            }
        }

        // A group's first row stands for it; one without a date sorts last.
        return groups
            .sorted { a, b in
                let dateA = a.items.first.flatMap(date) ?? .distantPast
                let dateB = b.items.first.flatMap(date) ?? .distantPast
                return dateA > dateB
            }
            .map { DateGroup(title: $0.title, items: $0.items) }
    }

    /// Where today's buckets begin, worked out once per grouping. The
    /// calendar always answers these for a real date.
    struct Edges {
        let calendar: Calendar
        let startOfToday: Date
        let startOfYesterday: Date
        let startOfThisMonth: Date
        let startOfLastMonth: Date
        let startOfThisYear: Date
        let startOfLastYear: Date

        init(now: Date, calendar: Calendar) {
            self.calendar = calendar
            startOfToday = calendar.startOfDay(for: now)
            startOfYesterday = calendar.date(byAdding: .day, value: -1, to: startOfToday)!
            startOfThisMonth = calendar.date(from: calendar.dateComponents([.year, .month], from: now))!
            startOfLastMonth = calendar.date(byAdding: .month, value: -1, to: startOfThisMonth)!
            startOfThisYear = calendar.date(from: calendar.dateComponents([.year], from: now))!
            startOfLastYear = calendar.date(byAdding: .year, value: -1, to: startOfThisYear)!
        }

        func bucket(for date: Date) -> DateBucket {
            if date >= startOfToday { return .today }
            if date >= startOfYesterday { return .yesterday }
            let startOfDay = calendar.startOfDay(for: date)
            let days = calendar.dateComponents([.day], from: startOfDay, to: startOfToday).day ?? 0
            if days <= 6 { return .daysAgo(days) }
            let weeks = calendar.dateComponents([.weekOfYear], from: startOfDay, to: startOfToday).weekOfYear ?? 0
            if weeks <= 2 && date >= startOfThisMonth { return .weeksAgo(weeks) }
            if date >= startOfThisMonth { return .earlierThisMonth }
            if date >= startOfLastMonth { return .lastMonth }
            if date >= startOfThisYear {
                return .month(start: calendar.date(from: calendar.dateComponents([.era, .year, .month], from: date))!)
            }
            if date >= startOfLastYear { return .lastYear }
            return .year(calendar.component(.year, from: date))
        }
    }
}
