import Testing
import Foundation
import PadReaderCore

/// Lists head dated rows with how long ago each happened, so every edge
/// between two buckets must fall where the calendar says, and the grouping
/// must keep the rows' order, order the groups newest first and ask the
/// caller for each heading once.
@Suite
struct DateBucketTests {

    // MARK: - Fixtures

    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return calendar
    }()

    static func date(
        _ year: Int, _ month: Int, _ day: Int,
        _ hour: Int = 0, _ minute: Int = 0, _ second: Int = 0
    ) -> Date {
        calendar.date(from: DateComponents(
            year: year, month: month, day: day,
            hour: hour, minute: minute, second: second
        ))!
    }

    /// 2026-03-18 15:00 in Los Angeles.
    static let now = date(2026, 3, 18, 15)

    /// The bucket `groupByDate` puts `date` in, read back through the
    /// heading closure.
    static func bucket(of date: Date, now: Date = now) -> DateBucket? {
        var asked: [DateBucket] = []
        _ = DateBucket.groupByDate(
            [date],
            date: { $0 },
            title: { asked.append($0); return "heading" },
            undatedTitle: nil,
            now: now,
            calendar: calendar
        )
        return asked.count == 1 ? asked[0] : nil
    }

    struct Row: Equatable {
        let name: String
        let date: Date?
    }

    /// Headings that name the bucket's position without its payload, so a
    /// test can tell the groups apart.
    nonisolated static func heading(_ bucket: DateBucket) -> String {
        switch bucket {
        case .today: return "today"
        case .yesterday: return "yesterday"
        case .daysAgo(let days): return "days \(days)"
        case .weeksAgo(let weeks): return "weeks \(weeks)"
        case .earlierThisMonth: return "earlier this month"
        case .lastMonth: return "last month"
        case .month(let start): return "month \(start.timeIntervalSinceReferenceDate)"
        case .lastYear: return "last year"
        case .year(let year): return "year \(year)"
        }
    }

    static func group(_ rows: [Row], undatedTitle: String? = nil) -> [DateGroup<Row>] {
        DateBucket.groupByDate(
            rows,
            date: { $0.date },
            title: heading,
            undatedTitle: undatedTitle,
            now: now,
            calendar: calendar
        )
    }

    // MARK: - Buckets

    @Test("Today covers the start of today and anything later")
    func today() {
        let startOfToday = Self.date(2026, 3, 18)
        #expect(Self.bucket(of: Self.now.addingTimeInterval(3600)) == .today)
        #expect(Self.bucket(of: startOfToday) == .today)
    }

    @Test("Yesterday runs from its start to the second before today")
    func yesterday() {
        #expect(Self.bucket(of: Self.date(2026, 3, 18).addingTimeInterval(-1)) == .yesterday)
        #expect(Self.bucket(of: Self.date(2026, 3, 17)) == .yesterday)
    }

    @Test("The days before yesterday count up to six")
    func daysAgo() {
        #expect(Self.bucket(of: Self.date(2026, 3, 17).addingTimeInterval(-1)) == .daysAgo(2))
        #expect(Self.bucket(of: Self.date(2026, 3, 12, 15)) == .daysAgo(6))
    }

    @Test("Whole weeks count within this month")
    func weeksAgo() {
        #expect(Self.bucket(of: Self.date(2026, 3, 11, 15)) == .weeksAgo(1))
        #expect(Self.bucket(of: Self.date(2026, 3, 4, 15)) == .weeksAgo(2))
        #expect(Self.bucket(of: Self.date(2026, 3, 1)) == .weeksAgo(2))
    }

    @Test("Three weeks back in this month is earlier this month")
    func earlierThisMonth() {
        let now = Self.date(2026, 3, 25, 15)
        #expect(Self.bucket(of: Self.date(2026, 3, 4, 12), now: now) == .earlierThisMonth)
    }

    @Test("Last month covers its first and last days")
    func lastMonth() {
        #expect(Self.bucket(of: Self.date(2026, 2, 28, 12)) == .lastMonth)
        #expect(Self.bucket(of: Self.date(2026, 2, 1)) == .lastMonth)
    }

    @Test("A week ago in last month is last month, not a week")
    func weekAgoInLastMonth() {
        let now = Self.date(2026, 1, 5, 15)
        #expect(Self.bucket(of: Self.date(2025, 12, 29, 12), now: now) == .lastMonth)
        #expect(Self.bucket(of: Self.date(2025, 11, 30, 12), now: now) == .lastYear)
    }

    @Test("An earlier month of this year carries its local start")
    func monthOfThisYear() {
        #expect(Self.bucket(of: Self.date(2026, 1, 31, 12)) == .month(start: Self.date(2026, 1, 1)))
    }

    @Test("This year starts at its first second; the second before is last year")
    func startOfThisYear() {
        let startOfYear = Self.date(2026, 1, 1)
        #expect(Self.bucket(of: startOfYear) == .month(start: startOfYear))
        #expect(Self.bucket(of: startOfYear.addingTimeInterval(-1)) == .lastYear)
    }

    @Test("Last year covers its first and last days; earlier years carry their number")
    func years() {
        #expect(Self.bucket(of: Self.date(2025, 12, 31, 12)) == .lastYear)
        #expect(Self.bucket(of: Self.date(2025, 1, 1)) == .lastYear)
        #expect(Self.bucket(of: Self.date(2024, 12, 31, 12)) == .year(2024))
    }

    @Test("Days count in calendar days across a daylight-saving change")
    func daylightSaving() {
        let now = Self.date(2026, 3, 9, 10)
        #expect(Self.bucket(of: Self.date(2026, 3, 8, 1), now: now) == .yesterday)
        #expect(Self.bucket(of: Self.date(2026, 3, 7, 12), now: now) == .daysAgo(2))
    }

    // MARK: - Grouping

    static let rows = [
        Row(name: "a", date: date(2026, 3, 18, 9)),
        Row(name: "b", date: date(2026, 2, 10)),
        Row(name: "c", date: date(2026, 3, 18, 14)),
        Row(name: "d", date: date(2026, 3, 17, 8)),
        Row(name: "e", date: date(2026, 2, 20)),
    ]

    @Test("Groups run newest first and keep the given order inside")
    func groupOrder() {
        let groups = Self.group(Self.rows)
        #expect(groups.map(\.title) == ["today", "yesterday", "last month"])
        #expect(groups.map { $0.items.map(\.name) } == [["a", "c"], ["d"], ["b", "e"]])
    }

    @Test("Oldest-first rows still give the newest group first")
    func ascendingInput() {
        let rows = Self.rows.sorted { $0.date! < $1.date! }
        let groups = Self.group(rows)
        #expect(groups.map(\.title) == ["today", "yesterday", "last month"])
        #expect(groups.map { $0.items.map(\.name) } == [["a", "c"], ["d"], ["b", "e"]])
    }

    @Test("Rows without a date are left out without an undated title")
    func undatedDropped() {
        let rows = Self.rows + [Row(name: "x", date: nil)]
        let groups = Self.group(rows)
        #expect(groups.flatMap { $0.items.map(\.name) }.contains("x") == false)
        #expect(groups.count == 3)
    }

    @Test("Rows without a date form the last group under the undated title")
    func undatedLast() {
        let rows = [Row(name: "x", date: nil)] + Self.rows + [Row(name: "y", date: nil)]
        let groups = Self.group(rows, undatedTitle: "no date")
        #expect(groups.map(\.title) == ["today", "yesterday", "last month", "no date"])
        #expect(groups.last?.items.map(\.name) == ["x", "y"])
    }

    @Test("An undated title adds no group when every row has a date")
    func undatedTitleWithoutUndatedRows() {
        let groups = Self.group(Self.rows, undatedTitle: "no date")
        #expect(groups.map(\.title) == ["today", "yesterday", "last month"])
    }

    @Test("Rows without a date follow the rows of a dated group that has the undated title")
    func undatedJoinsSameHeading() {
        let rows = [Row(name: "x", date: nil)] + Self.rows + [Row(name: "y", date: nil)]
        let groups = Self.group(rows, undatedTitle: "yesterday")
        #expect(groups.map(\.title) == ["today", "yesterday", "last month"])
        #expect(groups.map { $0.items.map(\.name) } == [["a", "c"], ["d", "x", "y"], ["b", "e"]])
    }

    @Test("Buckets with one heading share a group in the order first seen")
    func sharedHeading() {
        let groups = DateBucket.groupByDate(
            Self.rows,
            date: { $0.date },
            title: { $0 == .lastMonth ? "older" : "recent" },
            undatedTitle: nil,
            now: Self.now,
            calendar: Self.calendar
        )
        #expect(groups.map(\.title) == ["recent", "older"])
        #expect(groups.map { $0.items.map(\.name) } == [["a", "c", "d"], ["b", "e"]])
    }

    @Test("A shared heading over buckets apart is placed by its first row's date")
    func sharedHeadingPlacedByFirstRow() {
        let rows = [
            Row(name: "a", date: Self.date(2026, 3, 18, 9)),
            Row(name: "d", date: Self.date(2026, 3, 17, 8)),
            Row(name: "b", date: Self.date(2026, 2, 10)),
        ]
        let groups = DateBucket.groupByDate(
            rows,
            date: { $0.date },
            title: { $0 == .yesterday ? "middle" : "ends" },
            undatedTitle: nil,
            now: Self.now,
            calendar: Self.calendar
        )
        #expect(groups.map(\.title) == ["ends", "middle"])
        #expect(groups.map { $0.items.map(\.name) } == [["a", "b"], ["d"]])
    }

    @Test("Each distinct bucket's heading is asked once")
    func headingAskedOnce() {
        var asked: [DateBucket] = []
        _ = DateBucket.groupByDate(
            Self.rows + Self.rows,
            date: { $0.date },
            title: { asked.append($0); return Self.heading($0) },
            undatedTitle: nil,
            now: Self.now,
            calendar: Self.calendar
        )
        #expect(asked == [.today, .lastMonth, .yesterday])
    }

    @Test("No rows give no groups and ask no heading")
    func empty() {
        var asked = 0
        let groups = DateBucket.groupByDate(
            [Row](),
            date: { $0.date },
            title: { _ in asked += 1; return "" },
            undatedTitle: "no date",
            now: Self.now,
            calendar: Self.calendar
        )
        #expect(groups.isEmpty)
        #expect(asked == 0)
    }
}
