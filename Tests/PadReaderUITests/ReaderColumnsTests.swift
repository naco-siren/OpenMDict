import Testing
import PadReaderCore
@testable import PadReaderUI

/// Pins what follows from which columns show: the tab the compact layout
/// takes over with, and the width of the second column.
@Suite
struct ReaderColumnsTests {

    @Test("Each pair of columns has a tab and a width", arguments: [
        (ReaderColumns.query, ReaderTab.query, false),
        (.savedEntries, .savedEntries, false),
        (.history, .history, false),
        (.source, .management, true),
        (.collection, .management, true),
    ])
    func columns(columns: ReaderColumns, tab: ReaderTab, isManagement: Bool) {
        #expect(columns.tab == tab)
        #expect(columns.isManagement == isManagement)
        #expect(columns.widthFraction == (isManagement ? 0.4 : 0.25))
        #expect(columns.minimumWidth == (isManagement ? 400 : 250))
    }

    @Test("Back in a wide window the columns show what their tab says, whether or not they manage")
    func roundTrip() {
        for columns in ReaderColumns.allCases {
            let back = ReaderTabLayout.expandTarget(from: columns.tab, columnsAreManaging: columns.isManagement)
            #expect(back == columns.tab)
        }
    }
}
