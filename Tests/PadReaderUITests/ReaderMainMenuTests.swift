#if os(iOS)
import Testing
import UIKit
@testable import PadReaderUI

/// Pins the main menu item by item: its place, title, symbol, key and
/// action, and that the shell or its pages have each action.
@MainActor
@Suite
struct ReaderMainMenuTests {

    private let identifiers = ReaderMainMenu.Identifiers(
        query: .init("archive.search"), savedEntries: .init("archive.slips"), history: .init("archive.visits"))
    private let symbols = ReaderMainMenuSymbols(firstCollection: "tray.2", collection: "tray", source: "envelope")

    private func menu(windowItems: [UIMenuElement] = [], applicationItems: [UIMenuElement] = []) -> ReaderMainMenu {
        ReaderMainMenu(identifiers: identifiers, symbols: symbols,
                       windowItems: windowItems, applicationItems: applicationItems)
    }

    private func item(_ title: String) -> UIAction { UIAction(title: title) { _ in } }

    @Test("What it takes out, moves and adds, in order")
    func everyItem() {
        let builder = FakeMenuBuilder()
        menu(windowItems: [item("Open Another Room"), item("Leave the Room")],
             applicationItems: [item("Call the Archivist")]).fill(builder)
        #expect(builder.notes == [
            "remove file",
            "remove edit",
            "remove format",
            "remove help",
            "after window:",
            "  Help [help] 0",
            "remove new-scene",
            "at the start of root:",
            "  Search [archive.search] 0",
            "    cmd-l Go to Search Field (character.cursor.ibeam) > focusQueryFieldShortcut",
            "    ---",
            "      opt-cmd-` Search in First Collection (tray.2) > searchInFirstCollection",
            "    ---",
            "      opt-cmd-1 Search in My Collection 1 (tray) > searchInCollection1",
            "      opt-cmd-2 Search in My Collection 2 > searchInCollection2",
            "      opt-cmd-3 Search in My Collection 3 > searchInCollection3",
            "      opt-cmd-4 Search in My Collection 4 > searchInCollection4",
            "      opt-cmd-5 Search in My Collection 5 > searchInCollection5",
            "      opt-cmd-6 Search in My Collection 6 > searchInCollection6",
            "      opt-cmd-7 Search in My Collection 7 > searchInCollection7",
            "      opt-cmd-8 Search in My Collection 8 > searchInCollection8",
            "      opt-cmd-9 Search in My Collection 9 > searchInCollection9",
            "    ---",
            "      ctrl-opt-cmd-1 Search in Source 1 (envelope) > searchInSource1",
            "      ctrl-opt-cmd-2 Search in Source 2 > searchInSource2",
            "      ctrl-opt-cmd-3 Search in Source 3 > searchInSource3",
            "      ctrl-opt-cmd-4 Search in Source 4 > searchInSource4",
            "      ctrl-opt-cmd-5 Search in Source 5 > searchInSource5",
            "      ctrl-opt-cmd-6 Search in Source 6 > searchInSource6",
            "      ctrl-opt-cmd-7 Search in Source 7 > searchInSource7",
            "      ctrl-opt-cmd-8 Search in Source 8 > searchInSource8",
            "      ctrl-opt-cmd-9 Search in Source 9 > searchInSource9",
            "at the end of view:",
            "  ---",
            "    ---",
            "      cmd-1 Show Pages as Columns (rectangle.split.3x1) > showColumnsLayout",
            "      cmd-2 Show Pages as Grid (square.grid.2x2) > showGridLayout",
            "      cmd-3 Show Pages as List (list.bullet) > showListLayout",
            "    shift-cmd-a Change Appearance (circle.lefthalf.filled) > toggleAppearanceShortcut",
            "    ---",
            "      cmd-- Zoom Out (minus.magnifyingglass) > zoomOutShortcut",
            "      cmd-0 Actual Size (1.magnifyingglass) > actualSizeShortcut",
            "      cmd-= Zoom In (plus.magnifyingglass) > zoomInShortcut",
            "    cmd-f Find in Page (doc.text.magnifyingglass) > handleFindShortcut",
            "after view:",
            "  Bookmarks [archive.slips] 0",
            "    ctrl-cmd-1 Show Bookmarks (bookmark) > showSavedEntriesShortcut",
            "after archive.slips:",
            "  History [archive.visits] 0",
            "    ctrl-cmd-2 Show History (clock.arrow.circlepath) > showHistoryShortcut",
            "at the end of window:",
            "  ---",
            "    ---",
            "      Open Another Room",
            "      Leave the Room",
            "      esc Dismiss (escape) > dismissShortcut",
            "    ---",
            "      cmd-[ Previous Page (chevron.up) > previousPageShortcut",
            "      cmd-] Next Page (chevron.down) > nextPageShortcut",
            "    ---",
            "      opt-cmd-[ Previous Collection or Source (arrow.left.circle) > searchInPreviousScope",
            "      opt-cmd-] Next Collection or Source (arrow.right.circle) > searchInNextScope",
            "at the end of application:",
            "  ---",
            "    Call the Archivist",
        ])
    }

    @Test("Without items of the app its places stay, and without a Help menu nothing is moved")
    func bare() {
        let builder = FakeMenuBuilder()
        builder.systemMenus = [:]
        menu().fill(builder)
        #expect(!builder.notes.contains { $0.contains("help") })
        #expect(builder.notes.suffix(2) == ["at the end of application:", "  ---"])
    }

    @Test("Each command has a key of its own, and the shell or its pages have its action")
    func actions() {
        let builder = FakeMenuBuilder()
        menu().fill(builder)
        let commands = builder.commands
        #expect(commands.count == 35)
        #expect(Set(commands.map(FakeMenuBuilder.keys)).count == commands.count)
        #expect(Set(commands.map(\.action)).count == commands.count)
        for command in commands {
            #expect(ReaderSplitViewController.instancesRespond(to: command.action)
                    != PageContainerViewController.instancesRespond(to: command.action), "\(command.title)")
        }
    }

    @Test("The builder of another menu is left alone, and on iOS 26 every builder is")
    func otherBuilders() {
        let context = FakeMenuBuilder(system: .context)
        menu().build(with: context)
        #expect(context.notes.isEmpty)

        let main = FakeMenuBuilder()
        menu().build(with: main)
        if #available(iOS 26, *) {
            #expect(main.notes.isEmpty)
        } else {
            #expect(main.commands.count == 35)
        }
    }

    @Test("An app replaces any of the copy")
    func customCopy() {
        let strings = ReaderMainMenuStrings(
            queryMenu: "q", focusQueryField: "f", searchFirstCollection: "c0", searchCollection: { "c\($0)" },
            searchSource: { "s\($0)" }, columnsLayout: "lc", gridLayout: "lg", listLayout: "ll", toggleAppearance: "a",
            zoomOut: "zo", actualSize: "z", zoomIn: "zi", findInPage: "p", savedEntriesMenu: "e", showSavedEntries: "se",
            historyMenu: "h", showHistory: "sh", dismiss: "d", previousPage: "pp", nextPage: "np",
            previousScope: "ps", nextScope: "ns")
        let builder = FakeMenuBuilder()
        ReaderMainMenu(identifiers: identifiers, strings: strings, symbols: symbols).fill(builder)
        #expect(builder.commands.map(\.title) == ["f"] + (0...9).map { "c\($0)" } + (1...9).map { "s\($0)" }
            + ["lc", "lg", "ll", "a", "zo", "z", "zi", "p", "se", "sh", "d", "pp", "np", "ps", "ns"])
        #expect(builder.inserted.map(\.title) == ["Help", "q", "", "e", "h", "", ""])
    }
}
#endif
