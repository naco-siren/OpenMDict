import Foundation
import Testing
import PadReaderCore
import PadReaderUI

/// Pins the query list's default copy, which every app that does not
/// localize it shows as it is.
@Suite
struct QueryListStringsTests {

    @Test("The default strings are plain English")
    func defaultStrings() {
        let strings = QueryListStrings.english
        #expect(strings.searchPlaceholder == "Search")
        #expect(strings.backButton == "Search")
        #expect(strings.clipboardHeader == "Clipboard")
        #expect(strings.pasteToSearch == "Paste to search")
        #expect(strings.pasteFromClipboard == "Paste from clipboard")
        #expect(strings.searching == "Searching\u{2026}")
        #expect(strings.noResults("harbour") == "No results for \u{201C}harbour\u{201D}")
        #expect(strings.noContext == "Choose what to search")
        #expect(strings.noHistory("Letters") == "No history in \u{201C}Letters\u{201D}")
        #expect(strings.noHistoryMessage == "Pages you open from here appear as recent history.")
        #expect(strings.viewAllHistory == "View All History")
        #expect(strings.dateTitle(.lastYear) == "Last Year")
    }
}
