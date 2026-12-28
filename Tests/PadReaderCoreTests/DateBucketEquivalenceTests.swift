import Testing
import Foundation
import PadReaderCore

// MARK: - The one-pass grouping

/// A grouping that heads each row as it goes, naming a month of this year
/// by formatting the row's own date. `DateBucket.groupByDate` must group
/// exactly as this does when its headings are the same strings. `maxWeeks`
/// is there only for the negative control.
nonisolated func transcribedGrouping<T>(
    _ items: [T],
    date itemDate: (T) -> Date?,
    undatedTitle unknownSectionTitle: String?,
    now: Date,
    calendar: Calendar,
    monthTitle: (Date) -> String,
    maxWeeks: Int = 2
) -> [(title: String, items: [T])] {
    guard !items.isEmpty else { return [] }

    let startOfToday = calendar.startOfDay(for: now)

    // Pre-compute boundary dates
    let startOfYesterday = calendar.date(byAdding: .day, value: -1, to: startOfToday)!
    let startOfThisMonth = calendar.date(from: calendar.dateComponents([.year, .month], from: now))!
    let startOfLastMonth = calendar.date(byAdding: .month, value: -1, to: startOfThisMonth)!
    let startOfThisYear = calendar.date(from: calendar.dateComponents([.year], from: now))!
    let startOfLastYear = calendar.date(byAdding: .year, value: -1, to: startOfThisYear)!

    // Groups in the order first seen
    var sections: [(key: String, items: [T])] = []
    var sectionMap: [String: Int] = [:]
    var unknownItems: [T] = []

    func appendToSection(key: String, item: T) {
        if let idx = sectionMap[key] {
            sections[idx].items.append(item)
        } else {
            sectionMap[key] = sections.count
            sections.append((key: key, items: [item]))
        }
    }

    for item in items {
        guard let date = itemDate(item) else {
            unknownItems.append(item)
            continue
        }

        let key: String
        if date >= startOfToday {
            key = "Today"
        } else if date >= startOfYesterday {
            key = "Yesterday"
        } else {
            let daysAgo = calendar.dateComponents(
                [.day], from: calendar.startOfDay(for: date), to: startOfToday
            ).day ?? 0
            if daysAgo <= 6 {
                key = "\(daysAgo) Days Ago"
            } else {
                let weeksAgo = calendar.dateComponents(
                    [.weekOfYear], from: calendar.startOfDay(for: date), to: startOfToday
                ).weekOfYear ?? 0
                if weeksAgo <= maxWeeks && date >= startOfThisMonth {
                    key = "\(weeksAgo) Weeks Ago"
                } else if date >= startOfThisMonth {
                    key = "Earlier This Month"
                } else if date >= startOfLastMonth {
                    key = "Last Month"
                } else if date >= startOfThisYear {
                    key = monthTitle(date)
                } else if date >= startOfLastYear {
                    key = "Last Year"
                } else {
                    let year = calendar.component(.year, from: date)
                    key = "\(year)"
                }
            }
        }

        appendToSection(key: key, item: item)
    }

    // Append "Unknown" section if needed
    if let unknownTitle = unknownSectionTitle, !unknownItems.isEmpty {
        sectionMap[unknownTitle] = sections.count
        sections.append((key: unknownTitle, items: unknownItems))
    }

    // Sort sections by their representative date (newest section first).
    // Use the first item's date in each section; .distantPast for undated.
    let sorted = sections.sorted { a, b in
        let dateA = a.items.first.flatMap(itemDate) ?? .distantPast
        let dateB = b.items.first.flatMap(itemDate) ?? .distantPast
        return dateA > dateB
    }

    return sorted.map { (title: $0.key, items: $0.items) }
}

/// The same literal headings for `DateBucket.groupByDate`, with a month of
/// this year named by formatting the month's start.
nonisolated func equivalentHeading(_ bucket: DateBucket, monthTitle: (Date) -> String) -> String {
    switch bucket {
    case .today: return "Today"
    case .yesterday: return "Yesterday"
    case .daysAgo(let days): return "\(days) Days Ago"
    case .weeksAgo(let weeks): return "\(weeks) Weeks Ago"
    case .earlierThisMonth: return "Earlier This Month"
    case .lastMonth: return "Last Month"
    case .month(let start): return monthTitle(start)
    case .lastYear: return "Last Year"
    case .year(let year): return "\(year)"
    }
}

// MARK: - Suite

/// `DateBucket.groupByDate` asks for a heading once per bucket and names a
/// month of this year from the month's start, where the one-pass grouping
/// formats each row's own date. Over many calendars, time zones, moments
/// and row orders, both must give the same groups with the same headings
/// and rows, including when the month is named with a localized
/// month-and-year template.
///
/// The cases run one at a time: calendar arithmetic contends across
/// threads, so parallel cases finish no sooner.
@Suite(.serialized)
struct DateBucketEquivalenceTests {

    struct Case: CustomTestStringConvertible, Sendable {
        let name: String
        let identifier: Calendar.Identifier
        let zone: String
        /// The locale whose localized template names a month, also given to
        /// the grouping calendar, or nil for a fixed format.
        let localeIdentifier: String?

        var testDescription: String { name }

        /// The grouping calendar: the case's calendar in its time zone,
        /// with the template's locale when there is one.
        func makeCalendar() -> Calendar {
            var calendar = Calendar(identifier: identifier)
            calendar.timeZone = TimeZone(identifier: zone)!
            if let localeIdentifier {
                calendar.locale = Locale(identifier: localeIdentifier)
            }
            return calendar
        }

        func monthFormatter(for calendar: Calendar) -> DateFormatter {
            let formatter = DateFormatter()
            if let localeIdentifier {
                formatter.locale = Locale(identifier: localeIdentifier)
                formatter.calendar = calendar
                formatter.timeZone = calendar.timeZone
                formatter.setLocalizedDateFormatFromTemplate("MMMM yyyy")
            } else {
                formatter.locale = Locale(identifier: "en_US_POSIX")
                formatter.calendar = calendar
                formatter.timeZone = calendar.timeZone
                formatter.dateFormat = "MMMM yyyy"
            }
            return formatter
        }
    }

    static let fixedFormatCases: [Case] = [
        Case(name: "Gregorian UTC", identifier: .gregorian, zone: "UTC", localeIdentifier: nil),
        Case(name: "Gregorian Los Angeles", identifier: .gregorian, zone: "America/Los_Angeles", localeIdentifier: nil),
        Case(name: "Gregorian Auckland", identifier: .gregorian, zone: "Pacific/Auckland", localeIdentifier: nil),
        Case(name: "Gregorian Kolkata", identifier: .gregorian, zone: "Asia/Kolkata", localeIdentifier: nil),
        Case(name: "Buddhist Bangkok", identifier: .buddhist, zone: "Asia/Bangkok", localeIdentifier: nil),
    ]

    static let localizedTemplateCases: [Case] = [
        Case(
            name: "en_US Gregorian Los Angeles", identifier: .gregorian,
            zone: "America/Los_Angeles", localeIdentifier: "en_US"
        ),
        Case(
            name: "ja_JP Japanese Tokyo", identifier: .japanese,
            zone: "Asia/Tokyo", localeIdentifier: "ja_JP@calendar=japanese"
        ),
        Case(
            name: "th_TH Buddhist Bangkok", identifier: .buddhist,
            zone: "Asia/Bangkok", localeIdentifier: "th_TH@calendar=buddhist"
        ),
        Case(
            name: "ar_SA Islamic Riyadh", identifier: .islamic,
            zone: "Asia/Riyadh", localeIdentifier: "ar_SA@calendar=islamic"
        ),
    ]

    /// A moment in 2026, read in the case's time zone with a Gregorian
    /// calendar.
    struct Moment: CustomTestStringConvertible, Sendable {
        let month: Int
        let day: Int
        let hour: Int
        let minute: Int
        let second: Int

        var testDescription: String {
            "2026-\(month)-\(day) \(hour):\(minute):\(second)"
        }

        func date(in zone: TimeZone) -> Date {
            var gregorian = Calendar(identifier: .gregorian)
            gregorian.timeZone = zone
            return gregorian.date(from: DateComponents(
                year: 2026, month: month, day: day,
                hour: hour, minute: minute, second: second
            ))!
        }
    }

    static let moments: [Moment] = [
        Moment(month: 1, day: 1, hour: 0, minute: 0, second: 30),
        Moment(month: 1, day: 15, hour: 12, minute: 0, second: 0),
        Moment(month: 3, day: 8, hour: 3, minute: 30, second: 0),
        Moment(month: 3, day: 31, hour: 23, minute: 59, second: 0),
        Moment(month: 4, day: 5, hour: 2, minute: 30, second: 0),
        Moment(month: 12, day: 31, hour: 23, minute: 59, second: 59),
    ]

    /// Row dates from 36 hours after `now` back 900 days, with five rows
    /// without a date at fixed positions. Rows lie 7 hours apart for the
    /// first 35 days, where the day and week buckets are, and 61 hours
    /// apart after that, so every hour of the day and every weekday still
    /// comes up while the suite stays fast: calendar arithmetic costs tens
    /// of microseconds a row.
    static func rowDates(now: Date) -> [Date?] {
        let first = now.addingTimeInterval(36 * 3600)
        let denseEnd = now.addingTimeInterval(-35 * 86400)
        let last = now.addingTimeInterval(-900 * 86400)
        var dates: [Date?] = []
        var next = first
        while next >= last {
            dates.append(next)
            let step: TimeInterval = next > denseEnd ? 7 * 3600 : 61 * 3600
            next = next.addingTimeInterval(-step)
        }
        for position in [0, 17, 100, 300, dates.count] {
            dates.insert(nil, at: position)
        }
        return dates
    }

    /// A fixed shuffle from a small linear congruential generator, so every
    /// run sees the same order.
    static func seededShuffle(_ count: Int) -> [Int] {
        var order = Array(0..<count)
        var state: UInt64 = 0x2545_F491_4F6C_DD1D
        for index in stride(from: count - 1, to: 0, by: -1) {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let other = Int((state >> 33) % UInt64(index + 1))
            order.swapAt(index, other)
        }
        return order
    }

    static func orders(_ count: Int) -> [(String, [Int])] {
        let generated = Array(0..<count)
        return [
            ("as generated", generated),
            ("reversed", generated.reversed()),
            ("shuffled", seededShuffle(count)),
        ]
    }

    /// Both groupings over every row order and both undated titles.
    static func compare(_ testCase: Case, at moment: Moment) {
        let calendar = testCase.makeCalendar()
        let formatter = testCase.monthFormatter(for: calendar)
        let monthTitle: (Date) -> String = { formatter.string(from: $0) }
        let now = moment.date(in: calendar.timeZone)
        let dates = rowDates(now: now)
        for (orderName, order) in orders(dates.count) {
            for undatedTitle in [nil, "Unknown"] as [String?] {
                let expected = transcribedGrouping(
                    order,
                    date: { dates[$0] },
                    undatedTitle: undatedTitle,
                    now: now,
                    calendar: calendar,
                    monthTitle: monthTitle
                )
                let actual = DateBucket.groupByDate(
                    order,
                    date: { dates[$0] },
                    title: { equivalentHeading($0, monthTitle: monthTitle) },
                    undatedTitle: undatedTitle,
                    now: now,
                    calendar: calendar
                )
                let context = "\(orderName), undated \(undatedTitle ?? "nil")"
                #expect(actual.map(\.title) == expected.map(\.title), "\(context)")
                #expect(actual.map(\.items) == expected.map(\.items), "\(context)")
            }
        }
    }

    @Test(
        "Same groups as the one-pass grouping with fixed-format month headings",
        arguments: fixedFormatCases, moments
    )
    func fixedFormat(_ testCase: Case, _ moment: Moment) {
        Self.compare(testCase, at: moment)
    }

    @Test(
        "Same groups as the one-pass grouping with a localized month-and-year template",
        arguments: localizedTemplateCases, moments
    )
    func localizedTemplate(_ testCase: Case, _ moment: Moment) {
        Self.compare(testCase, at: moment)
    }

    @Test("The data reaches every kind of bucket")
    func coverage() {
        let calendar = Self.fixedFormatCases[1].makeCalendar()
        let now = Self.moments[5].date(in: calendar.timeZone)
        let dates = Self.rowDates(now: now)
        var seen: Set<String> = []
        _ = DateBucket.groupByDate(
            Array(dates.indices),
            date: { dates[$0] },
            title: { seen.insert(Self.kind(of: $0)); return Self.kind(of: $0) + "\($0)" },
            undatedTitle: nil,
            now: now,
            calendar: calendar
        )
        #expect(seen == ["today", "yesterday", "days", "weeks", "earlier", "last month", "month", "last year", "year"])
    }

    nonisolated static func kind(of bucket: DateBucket) -> String {
        switch bucket {
        case .today: return "today"
        case .yesterday: return "yesterday"
        case .daysAgo: return "days"
        case .weeksAgo: return "weeks"
        case .earlierThisMonth: return "earlier"
        case .lastMonth: return "last month"
        case .month: return "month"
        case .lastYear: return "last year"
        case .year: return "year"
        }
    }

    @Test("A grouping with three-week headings differs, so the comparison can fail")
    func negativeControl() {
        let calendar = Self.fixedFormatCases[1].makeCalendar()
        let formatter = Self.fixedFormatCases[1].monthFormatter(for: calendar)
        let monthTitle: (Date) -> String = { formatter.string(from: $0) }
        let now = Self.moments[3].date(in: calendar.timeZone)
        let dates = Self.rowDates(now: now)
        let order = Array(dates.indices)
        let control = transcribedGrouping(
            order,
            date: { dates[$0] },
            undatedTitle: nil,
            now: now,
            calendar: calendar,
            monthTitle: monthTitle,
            maxWeeks: 3
        )
        let actual = DateBucket.groupByDate(
            order,
            date: { dates[$0] },
            title: { equivalentHeading($0, monthTitle: monthTitle) },
            undatedTitle: nil,
            now: now,
            calendar: calendar
        )
        #expect(control.map(\.title) != actual.map(\.title))
        #expect(control.map(\.title).contains("3 Weeks Ago"))
    }
}
