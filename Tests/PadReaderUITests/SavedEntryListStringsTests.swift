import Foundation
import Testing
import PadReaderCore
@testable import PadReaderUI

/// Pins the saved-entry list's default copy and the English date headings
/// both lists start from, which every app that does not localize them
/// shows as they are.
@Suite
struct SavedEntryListStringsTests {

    @Test("The default strings are plain English")
    func defaultStrings() {
        let strings = SavedEntryListStrings.english
        #expect(strings.title == "Bookmarks")
        #expect(strings.sortMenu == "Sort By")
        #expect(strings.bySavedDate == "Date Added")
        #expect(strings.byLastOpened == "Last Opened")
        #expect(strings.byOpenCount == "Times Opened")
        #expect(strings.ascending == "Ascending")
        #expect(strings.descending == "Descending")
        #expect(strings.clearAll == "Clear All")
        #expect(strings.clearAllMessage == "Remove all bookmarks?")
        #expect(strings.remove == "Remove Bookmark")
        #expect(strings.cancel == "Cancel")
        #expect(strings.delete == "Delete")
        #expect(strings.emptyTitle == "No Bookmarks")
        #expect(strings.emptyMessage == "Pages you bookmark appear here.")
        #expect(strings.sourceUnavailable == "Source not available")
        #expect(strings.undatedTitle == "Never Opened")
    }

    @Test("The default removal message is the page grid's, with and without a source name")
    func removalMessage() {
        let list = SavedEntryListStrings.english.removeMessage
        let grid = PageCollectionStrings.english.removeBookmarkMessage
        #expect(list("a", "b") == grid("a", "b"))
        #expect(list("a", "") == grid("a", ""))
        #expect(list("a", "b") == "\u{201C}a\u{201D}\nfrom b\nwill be removed from your bookmarks.")
    }

    @Test("The default date heading is the English one")
    func defaultDateTitle() {
        #expect(SavedEntryListStrings.english.dateTitle(.lastYear) == "Last Year")
        #expect(SavedEntryListStrings().dateTitle(.today) == "Today")
    }

    @Test("Each bucket has its English heading")
    func englishHeadings() {
        #expect(EntryListDates.englishTitle(.today) == "Today")
        #expect(EntryListDates.englishTitle(.yesterday) == "Yesterday")
        #expect(EntryListDates.englishTitle(.daysAgo(3)) == "3 Days Ago")
        #expect(EntryListDates.englishTitle(.weeksAgo(1)) == "1 Week Ago")
        #expect(EntryListDates.englishTitle(.weeksAgo(2)) == "2 Weeks Ago")
        #expect(EntryListDates.englishTitle(.earlierThisMonth) == "Earlier This Month")
        #expect(EntryListDates.englishTitle(.lastMonth) == "Last Month")
        #expect(EntryListDates.englishTitle(.lastYear) == "Last Year")
        #expect(EntryListDates.englishTitle(.year(2019)) == "2019")
    }

    @Test("A month's heading names the month its start lies in, in the current calendar")
    func monthHeading() throws {
        let calendar = Calendar.current
        let midMonth = try #require(calendar.date(from: DateComponents(year: 2026, month: 6, day: 15, hour: 12)))
        let start = try #require(calendar.date(from: calendar.dateComponents([.era, .year, .month], from: midMonth)))

        let reference = DateFormatter()
        reference.locale = Locale(identifier: "en_US")
        reference.calendar = calendar
        reference.timeZone = calendar.timeZone
        reference.setLocalizedDateFormatFromTemplate("MMMM yyyy")

        let heading = EntryListDates.englishTitle(.month(start: start))
        #expect(heading == reference.string(from: midMonth))
        if calendar.identifier == .gregorian {
            #expect(heading == "June 2026")
        }
    }
}
