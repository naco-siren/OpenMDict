import Testing
import Foundation
@testable import PadReaderCore

/// The tab layout against the first app's shells as of commit 185c0fde,
/// which name their four tabs by the literals 0 to 3
/// (`Apps/iOS/OpenMDict-iOS/OpenMDict-iOS/Screens/`). Line numbers are of
/// those files at that commit.
@Suite
struct ReaderTabLayoutTests {

    /// The first app's tab bar: `CompactTabBarController.swift` line 202,
    /// `viewControllers = [lookupNav, bookmarksNav, historyNav, managementNav]`.
    static let fourTabs = ReaderTabLayout(tabs: [.query, .savedEntries, .history, .management])

    /// Every tab there is.
    static let allTabs: [ReaderTab] = [.query, .savedEntries, .history, .management]

    /// An index no tab bar item has: what `UITabBarController.selectedIndex`
    /// reports with nothing selected (`NSNotFound`).
    static let nothingSelected = Int.max

    // MARK: - Index and tab

    @Test("The four tabs sit where the shells' literals had them")
    func indicesOfTheFourTabs() {
        let layout = Self.fourTabs
        // `selectedIndex = 0` (lookup), `= 1` (bookmarks), `= 2` (history),
        // `= 3` (management), each written out, so a swapped pair fails.
        #expect(layout.index(of: .query) == 0)
        #expect(layout.index(of: .savedEntries) == 1)
        #expect(layout.index(of: .history) == 2)
        #expect(layout.index(of: .management) == 3)
        #expect(layout.tabs == [.query, .savedEntries, .history, .management])
    }

    @Test("An index names its tab, and an index outside the layout names none")
    func tabsOfTheFourIndices() {
        let layout = Self.fourTabs
        let expected: [(index: Int, tab: ReaderTab?)] = [
            (Int.min, nil), (-1, nil),
            (0, .query), (1, .savedEntries), (2, .history), (3, .management),
            (4, nil), (5, nil), (Self.nothingSelected, nil),
        ]
        for row in expected {
            #expect(layout.tab(at: row.index) == row.tab, "index \(row.index)")
        }
    }

    @Test("Index and tab undo each other in every order of the four tabs")
    func roundTripInEveryOrder() {
        for tabs in Self.permutations(of: Self.allTabs) {
            let layout = ReaderTabLayout(tabs: tabs)
            for (index, tab) in tabs.enumerated() {
                #expect(layout.index(of: tab) == index, "\(tabs)")
                #expect(layout.tab(at: index) == tab, "\(tabs)")
            }
            #expect(layout.tab(at: tabs.count) == nil)
        }
    }

    @Test("A tab the layout leaves out has no index, and the others close up")
    func tabLeftOut() {
        let layout = ReaderTabLayout(tabs: [.query, .history, .management])
        #expect(layout.index(of: .savedEntries) == nil)
        #expect(layout.index(of: .query) == 0)
        #expect(layout.index(of: .history) == 1)
        #expect(layout.index(of: .management) == 2)
        #expect(layout.tab(at: 2) == .management)
        #expect(layout.tab(at: 3) == nil)
    }

    @Test("A layout without tabs has no index and no tab")
    func noTabs() {
        let layout = ReaderTabLayout(tabs: [])
        for tab in Self.allTabs {
            #expect(layout.index(of: tab) == nil)
        }
        #expect(layout.tab(at: 0) == nil)
    }

    #if os(macOS)
    @Test("A tab named twice stops the program")
    func tabNamedTwice() async {
        await #expect(processExitsWith: .failure) {
            _ = ReaderTabLayout(tabs: [.history, .query, .history])
        }
        await #expect(processExitsWith: .failure) {
            _ = ReaderTabLayout(tabs: [.query, .query])
        }
        await #expect(processExitsWith: .failure) {
            _ = ReaderTabLayout(tabs: [.query, .savedEntries, .history, .query, .management])
        }
    }
    #endif

    // MARK: - Expanding

    /// `MainSplitViewController.swift` lines 1617-1641, the end of
    /// `transferStateFromCompact()`. The shell switches over the selected
    /// index of the first app's four tabs:
    ///
    ///     case 1:   bookmarks column
    ///     case 2:   history column
    ///     case 3:   if currentMode != .management, … { configureColumns(for: .lookup) }
    ///     default:  lookup column
    ///
    /// `.management` stands for case 3 doing nothing.
    static func switchOverIndex(_ selectedTab: Int, managing: Bool) -> ReaderTab {
        switch selectedTab {
        case 1: return .savedEntries                                           // 1619
        case 2: return .history                                                // 1625
        case 3: return managing ? .management : .query                         // 1631-1635
        default: return .query                                                 // 1636
        }
    }

    /// The rule as a table over every tab, and no tab.
    static let expandTable: [(tab: ReaderTab?, managing: Bool, target: ReaderTab)] = [
        (.query, false, .query),
        (.query, true, .query),
        (.savedEntries, false, .savedEntries),
        (.savedEntries, true, .savedEntries),
        (.history, false, .history),
        (.history, true, .history),
        (.management, false, .query),
        (.management, true, .management),
        (nil, false, .query),
        (nil, true, .query),
    ]

    @Test("Expanding gives saved entries and history their own content, and management only over managing columns")
    func expandTargets() {
        for row in Self.expandTable {
            #expect(
                ReaderTabLayout.expandTarget(from: row.tab, columnsAreManaging: row.managing) == row.target,
                "\(String(describing: row.tab)), managing \(row.managing)"
            )
        }
    }

    @Test("Expanding from the tab at an index gives what the shell's switch over the index gave")
    func expandTargetsOfTheFourIndices() {
        for index in [Int.min, -1, 0, 1, 2, 3, 4, 5, Self.nothingSelected] {
            for managing in [false, true] {
                #expect(
                    ReaderTabLayout.expandTarget(from: Self.fourTabs.tab(at: index), columnsAreManaging: managing)
                        == Self.switchOverIndex(index, managing: managing),
                    "index \(index), managing \(managing)"
                )
            }
        }
    }

    /// Line 1633: the shell looks at its mode only in `case 3`.
    @Test("Whether the columns are managing is asked once for the management tab and never for another")
    func managingIsAskedForTheManagementTabOnly() {
        for tab in [ReaderTab?.none] + Self.allTabs.map(Optional.some) {
            for managing in [false, true] {
                var reads = 0
                _ = ReaderTabLayout.expandTarget(from: tab, columnsAreManaging: { reads += 1; return managing }())
                #expect(reads == (tab == .management ? 1 : 0), "\(String(describing: tab))")
            }
        }
    }

    // MARK: - Helpers

    static func permutations(of tabs: [ReaderTab]) -> [[ReaderTab]] {
        guard tabs.count > 1 else { return [tabs] }
        return tabs.indices.flatMap { index -> [[ReaderTab]] in
            var rest = tabs
            let head = rest.remove(at: index)
            return permutations(of: rest).map { [head] + $0 }
        }
    }
}
