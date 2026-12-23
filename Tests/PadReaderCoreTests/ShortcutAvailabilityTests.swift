import Testing
import Foundation
@testable import PadReaderCore

// MARK: - The original, transcribed

/// `canPerformAction(_:withSender:)` of the first app's
/// `Apps/iOS/OpenMDict-iOS/OpenMDict-iOS/Screens/MainSplitViewController.swift`,
/// lines 1332-1376 as of commit 185c0fde, copied with its line numbers
/// at that commit.
///
/// What differs from the app:
///
/// - A selector is its name as a string.
/// - `presentedViewController != nil`, `isCollapsed`,
///   `DictionaryService.shared.groups.count` and
///   `DictionaryService.shared.defaultGroup?.items.count` are stored
///   values (`defaultGroupItemCount` is `nil` without a default group).
/// - `super.canPerformAction(action, withSender: sender)` is `nil`: the
///   answer is UIKit's.
private struct Reference {
    var isModalPresented: Bool
    var isCollapsed: Bool
    var groupCount: Int
    var defaultGroupItemCount: Int?

    func canPerformAction(_ action: String) -> Bool? {
        if isModalPresented {                                                  // 1336
            return false                                                       // 1337
        }

        let layoutSelectors: [String] = [                                      // 1341
            "switchToColumnsLayout",
            "switchToGridLayout",
            "switchToListLayout",
        ]
        if layoutSelectors.contains(action) {                                  // 1346
            return !isCollapsed                                                // 1347
        }

        if action == "selectAllDictionaries" {                                 // 1351
            return true                                                        // 1352
        }

        let groupSelectors: [String] = [                                       // 1356
            "selectGroup1", "selectGroup2", "selectGroup3",
            "selectGroup4", "selectGroup5", "selectGroup6",
            "selectGroup7", "selectGroup8", "selectGroup9",
        ]
        if let idx = groupSelectors.firstIndex(of: action) {                   // 1361
            return (idx + 1) < groupCount                                      // 1362
        }

        let dictSelectors: [String] = [                                        // 1366
            "selectDictionary1", "selectDictionary2", "selectDictionary3",
            "selectDictionary4", "selectDictionary5", "selectDictionary6",
            "selectDictionary7", "selectDictionary8", "selectDictionary9",
        ]
        if let idx = dictSelectors.firstIndex(of: action) {                    // 1371
            return idx < (defaultGroupItemCount ?? 0)                          // 1372
        }

        return nil                                                             // 1375
    }
}

// MARK: - Tests

@Suite
struct ShortcutAvailabilityTests {

    typealias Command = ShortcutAvailability.Command

    /// The facts a shell answers with, and a record of which were asked
    /// for.
    final class Window {
        var modal = false
        var compact = false
        var collections = 3
        var sources = 3
        var asked: [String] = []

        init(modal: Bool = false, compact: Bool = false, collections: Int = 3, sources: Int = 3) {
            self.modal = modal
            self.compact = compact
            self.collections = collections
            self.sources = sources
        }

        func answer<Value>(_ name: String, _ value: Value) -> Value {
            asked.append(name)
            return value
        }

        func isEnabled(_ command: Command?) -> Bool? {
            ShortcutAvailability.isEnabled(
                command,
                isModalShown: modal,
                isCompact: answer("compact", compact),
                collectionCount: answer("collections", collections),
                sourceCount: answer("sources", sources))
        }

        /// The indices from -1 to 10 for which a numbered command is
        /// enabled.
        func enabledIndices(_ command: (Int) -> Command) -> [Int] {
            (-1...10).filter { isEnabled(command($0)) == true }
        }
    }

    @Test("While a modal screen is shown nothing is enabled, not even what the rule does not know")
    func modalScreen() {
        for compact in [false, true] {
            let window = Window(modal: true, compact: compact, collections: 10, sources: 9)
            #expect(window.isEnabled(nil) == false)
            #expect(window.isEnabled(.setPageLayout) == false)
            #expect(window.isEnabled(.selectFirstCollection) == false)
            #expect(window.enabledIndices { .selectCollection(at: $0) } == [])
            #expect(window.enabledIndices { .selectSource(at: $0) } == [])
            // Nothing about the layout or the library was read.
            #expect(window.asked == [])
        }
    }

    @Test("A command the rule does not know is left to the platform, and nothing is read for it")
    func unknownCommand() {
        for compact in [false, true] {
            for count in [0, 5] {
                let window = Window(compact: compact, collections: count, sources: count)
                #expect(window.isEnabled(nil) == nil)
                #expect(window.asked == [])
            }
        }
    }

    @Test("Page layouts are offered when the layout is not compact")
    func pageLayout() {
        let regular = Window(compact: false)
        #expect(regular.isEnabled(.setPageLayout) == true)
        #expect(regular.asked == ["compact"])

        let compact = Window(compact: true)
        #expect(compact.isEnabled(.setPageLayout) == false)
        #expect(compact.asked == ["compact"])

        // Nothing else looks at the layout.
        #expect(compact.isEnabled(.selectFirstCollection) == true)
        #expect(compact.isEnabled(.selectCollection(at: 1)) == true)
        #expect(compact.isEnabled(.selectSource(at: 1)) == true)
        #expect(compact.asked == ["compact", "collections", "sources"])
    }

    @Test("The first collection is offered always, also in a library without collections")
    func firstCollection() {
        for (collections, sources) in [(0, 0), (1, 0), (7, 7)] {
            let window = Window(collections: collections, sources: sources)
            #expect(window.isEnabled(.selectFirstCollection) == true)
            #expect(window.asked == [])
        }
        // The same collection asked for by index is not.
        #expect(Window(collections: 0).isEnabled(.selectCollection(at: 0)) == false)
    }

    @Test("A collection is offered by index when the list has that index", arguments: [
        // collections, enabled indices from -1 to 10
        (0, [Int]()),
        (1, [0]),
        (2, [0, 1]),
        (3, [0, 1, 2]),
        (9, [0, 1, 2, 3, 4, 5, 6, 7, 8]),
        (10, [0, 1, 2, 3, 4, 5, 6, 7, 8, 9]),
        (11, [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10]),
        (40, [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10]),
    ])
    func collectionsByIndex(collections: Int, enabled: [Int]) {
        // The number of sources plays no part.
        for sources in [0, 20] {
            let window = Window(collections: collections, sources: sources)
            #expect(window.enabledIndices { .selectCollection(at: $0) } == enabled)
            // Asked once per index from 0 on; not for -1.
            #expect(window.asked == Array(repeating: "collections", count: 11))
        }
    }

    @Test("A source is offered by index when the list of sources has that index", arguments: [
        // members, enabled indices from -1 to 10
        (0, [Int]()),
        (1, [0]),
        (2, [0, 1]),
        (8, [0, 1, 2, 3, 4, 5, 6, 7]),
        (9, [0, 1, 2, 3, 4, 5, 6, 7, 8]),
        (10, [0, 1, 2, 3, 4, 5, 6, 7, 8, 9]),
        (40, [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10]),
    ])
    func sourcesByIndex(sources: Int, enabled: [Int]) {
        // The number of collections plays no part.
        for collections in [0, 20] {
            let window = Window(collections: collections, sources: sources)
            #expect(window.enabledIndices { .selectSource(at: $0) } == enabled)
            #expect(window.asked == Array(repeating: "sources", count: 11))
        }
    }

    @Test("An index at the ends of the integers is offered by neither")
    func extremeIndices() {
        let window = Window(collections: 3, sources: 3)
        #expect(window.isEnabled(.selectCollection(at: Int.min)) == false)
        #expect(window.isEnabled(.selectCollection(at: Int.max)) == false)
        #expect(window.isEnabled(.selectSource(at: Int.min)) == false)
        #expect(window.isEnabled(.selectSource(at: Int.max)) == false)
    }

    // MARK: - Against the original

    /// The selector names of the original with the command the shell maps
    /// each to; a name the shell does not map has none. Key N of the
    /// collections stands for index N, key N of the sources for index
    /// N - 1.
    static let commands: [(action: String, command: Command?)] = {
        var list: [(String, Command?)] = [
            ("switchToColumnsLayout", .setPageLayout),
            ("switchToGridLayout", .setPageLayout),
            ("switchToListLayout", .setPageLayout),
            ("selectAllDictionaries", .selectFirstCollection),
            ("focusLookupShortcut", nil),
            ("dismissShortcut", nil),
            ("copy:", nil),
        ]
        for number in 1...9 {
            list.append(("selectGroup\(number)", .selectCollection(at: number)))
            list.append(("selectDictionary\(number)", .selectSource(at: number - 1)))
        }
        return list
    }()

    @Test("The rule answers as the original does for every command, layout and library size")
    func matchesOriginal() {
        var compared = 0
        for modal in [false, true] {
            for collapsed in [false, true] {
                for groupCount in 0...12 {
                    for itemCount in [Int?.none] + (0...12).map(Optional.some) {
                        let original = Reference(
                            isModalPresented: modal, isCollapsed: collapsed,
                            groupCount: groupCount, defaultGroupItemCount: itemCount)
                        let window = Window(
                            modal: modal, compact: collapsed, collections: groupCount, sources: itemCount ?? 0)
                        for entry in Self.commands {
                            compared += 1
                            #expect(
                                window.isEnabled(entry.command) == original.canPerformAction(entry.action),
                                "\(entry.action) \(original)")
                        }
                    }
                }
            }
        }
        // 2 x 2 x 13 x 14 windows, 25 selectors each.
        #expect(compared == 2 * 2 * 13 * 14 * 25)
    }
}
