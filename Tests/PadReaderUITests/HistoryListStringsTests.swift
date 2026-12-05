import Foundation
import Testing
import PadReaderCore
@testable import PadReaderUI

/// Pins the history list's default copy, which every app that does not
/// localize it shows as it is.
@Suite
struct HistoryListStringsTests {

    @Test("The default strings are plain English")
    func defaultStrings() {
        let strings = HistoryListStrings.english
        #expect(strings.title == "History")
        #expect(strings.clearAll == "Clear All")
        #expect(strings.clearAllTitle == "Clear All History?")
        #expect(strings.clearAllMessage == "All history will be removed. This cannot be undone.")
        #expect(strings.delete == "Delete")
        #expect(strings.cancel == "Cancel")
        #expect(strings.emptyTitle == "No History")
        #expect(strings.emptyMessage == "Pages you open appear here.")
        #expect(strings.sourceUnavailable == "Source not available")
    }

    @Test("The default date heading is the English one")
    func defaultDateTitle() {
        #expect(HistoryListStrings.english.dateTitle(.lastYear) == "Last Year")
        #expect(HistoryListStrings().dateTitle(.today) == "Today")
    }
}
