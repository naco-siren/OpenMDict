//
//  ReaderMainMenu.swift
//  PadReaderUI
//
//  The main menu of a reader: the menu bar of the iPad and, while the
//  Command key is held, the list of its keyboard shortcuts.
//
//  It adds a menu for the query, one for the saved entries and one for the
//  history, puts the commands for pages, zoom and layout in the system's
//  View and Window menus, and takes out the system menus a reader has no
//  use for. The app supplies the copy and adds its own items.
//
//  Why: the commands are the split shell's, so which key runs which of
//  them, and in what order they are listed, is the same for every reader.
//

#if os(iOS)
import UIKit

/// A main menu, made anew each time the system builds one.
///
/// iOS 26 asks a handler for it, which `install(_:)` sets; earlier systems
/// ask the app delegate, which passes the builder on to `build(with:)`. An
/// app calls both, and only the one for the running system does something.
///
/// The system's File, Edit and Format menus are taken out, and its New
/// Window command with them.
@MainActor
public struct ReaderMainMenu {

    /// The names of the three menus of its own. They are the app's, in its
    /// reverse-domain notation.
    public struct Identifiers: Sendable {
        public var query: UIMenu.Identifier
        public var savedEntries: UIMenu.Identifier
        public var history: UIMenu.Identifier

        public init(query: UIMenu.Identifier, savedEntries: UIMenu.Identifier, history: UIMenu.Identifier) {
            self.query = query
            self.savedEntries = savedEntries
            self.history = history
        }
    }

    private let identifiers: Identifiers
    private let strings: ReaderMainMenuStrings
    private let symbols: ReaderMainMenuSymbols
    private let windowItems: [UIMenuElement]
    private let applicationItems: [UIMenuElement]

    /// - Parameters:
    ///   - windowItems: The app's commands for windows, which come before
    ///     the shell's in the Window menu. The menu itself has none that
    ///     opens a window or that closes a page or a window, so Command-N
    ///     and Command-W are free for them;
    ///     `ReaderSplitViewController.closeFrontPage()` closes a page.
    ///   - applicationItems: The app's commands at the end of the menu that
    ///     has its name.
    public init(
        identifiers: Identifiers,
        strings: ReaderMainMenuStrings = .english,
        symbols: ReaderMainMenuSymbols,
        windowItems: [UIMenuElement] = [],
        applicationItems: [UIMenuElement] = []
    ) {
        self.identifiers = identifiers
        self.strings = strings
        self.symbols = symbols
        self.windowItems = windowItems
        self.applicationItems = applicationItems
    }

    // MARK: - Building

    /// Has the system build its main menu with `menu` from now on. To be
    /// called once, while the app launches. Does nothing before iOS 26.
    public static func install(_ menu: @escaping @MainActor () -> ReaderMainMenu) {
        guard #available(iOS 26, *) else { return }
        let configuration = UIMainMenuSystem.Configuration()
        configuration.newScenePreference = .removed
        UIMainMenuSystem.shared.setBuildConfiguration(configuration) { menu().fill($0) }
    }

    /// Builds the main menu before iOS 26. To be called from the app
    /// delegate's `buildMenu(with:)`, after `super`. Does nothing for the
    /// builder of another menu, and nothing on iOS 26 and later.
    public func build(with builder: any UIMenuBuilder) {
        guard builder.system == .main else { return }
        if #available(iOS 26, *) { return }
        fill(builder)
    }

    /// Changes the system's menus into those of a reader.
    func fill(_ builder: any UIMenuBuilder) {
        builder.remove(menu: .file)
        builder.remove(menu: .edit)
        builder.remove(menu: .format)

        if let help = builder.menu(for: .help) {
            builder.remove(menu: .help)
            builder.insertSibling(help, afterMenu: .window)
        }

        // The system's New Window would take Command-N. On iOS 26 this is the
        // whole New group, which the preference above alone may leave.
        builder.remove(menu: .newScene)

        builder.insertChild(queryMenu, atStartOfMenu: .root)
        builder.insertChild(viewItems, atEndOfMenu: .view)
        builder.insertSibling(savedEntriesMenu, afterMenu: .view)
        builder.insertSibling(historyMenu, afterMenu: identifiers.savedEntries)
        builder.insertChild(allWindowItems, atEndOfMenu: .window)
        builder.insertChild(group(applicationItems), atEndOfMenu: .application)
    }

    // MARK: - Menus

    private var queryMenu: UIMenu {
        UIMenu(title: strings.queryMenu, identifier: identifiers.query, children: [
            command(strings.focusQueryField, "character.cursor.ibeam",
                    #selector(ReaderSplitViewController.focusQueryField), "l"),
            group([
                command(strings.searchFirstCollection, symbols.firstCollection,
                        ReaderSplitViewController.firstCollectionAction, "`", [.alternate, .command]),
            ]),
            numbered(ReaderSplitViewController.collectionActions, titled: strings.searchCollection,
                     symbol: symbols.collection, [.alternate, .command]),
            numbered(ReaderSplitViewController.sourceActions, titled: strings.searchSource,
                     symbol: symbols.source, [.control, .alternate, .command]),
        ])
    }

    private var viewItems: UIMenu {
        group([
            group([
                command(strings.columnsLayout, "rectangle.split.3x1",
                        #selector(ReaderSplitViewController.showColumnsLayout), "1"),
                command(strings.gridLayout, "square.grid.2x2",
                        #selector(ReaderSplitViewController.showGridLayout), "2"),
                command(strings.listLayout, "list.bullet",
                        #selector(ReaderSplitViewController.showListLayout), "3"),
            ]),
            command(strings.toggleAppearance, "circle.lefthalf.filled",
                    #selector(ReaderSplitViewController.toggleAppearance), "a", [.shift, .command]),
            group([
                command(strings.zoomOut, "minus.magnifyingglass",
                        #selector(ReaderSplitViewController.zoomOut), "-"),
                command(strings.actualSize, "1.magnifyingglass",
                        #selector(ReaderSplitViewController.resetZoom), "0"),
                command(strings.zoomIn, "plus.magnifyingglass",
                        #selector(ReaderSplitViewController.zoomIn), "="),
            ]),
            command(strings.findInPage, "doc.text.magnifyingglass",
                    #selector(PageContainerViewController.handleFindShortcut), "f"),
        ])
    }

    private var savedEntriesMenu: UIMenu {
        UIMenu(title: strings.savedEntriesMenu, identifier: identifiers.savedEntries, children: [
            command(strings.showSavedEntries, "bookmark",
                    #selector(ReaderSplitViewController.showSavedEntries), "1", [.control, .command]),
        ])
    }

    private var historyMenu: UIMenu {
        UIMenu(title: strings.historyMenu, identifier: identifiers.history, children: [
            command(strings.showHistory, "clock.arrow.circlepath",
                    #selector(ReaderSplitViewController.showHistory), "2", [.control, .command]),
        ])
    }

    private var allWindowItems: UIMenu {
        group([
            group(windowItems + [
                command(strings.dismiss, "escape",
                        #selector(ReaderSplitViewController.dismissSearchOrModal), UIKeyCommand.inputEscape, []),
            ]),
            group([
                command(strings.previousPage, "chevron.up",
                        #selector(PageContainerViewController.previousPageShortcut), "["),
                command(strings.nextPage, "chevron.down",
                        #selector(PageContainerViewController.nextPageShortcut), "]"),
            ]),
            group([
                command(strings.previousScope, "arrow.left.circle",
                        #selector(ReaderSplitViewController.searchInPreviousScope), "[", [.alternate, .command]),
                command(strings.nextScope, "arrow.right.circle",
                        #selector(ReaderSplitViewController.searchInNextScope), "]", [.alternate, .command]),
            ]),
        ])
    }

    // MARK: - Pieces

    /// Items set apart from their neighbours by a line.
    private func group(_ items: [UIMenuElement]) -> UIMenu {
        UIMenu(title: "", options: .displayInline, children: items)
    }

    /// One command for each action, with the keys 1, 2, 3 and so on. Only
    /// the first has a symbol, which stands for the whole group.
    private func numbered(
        _ actions: [Selector], titled title: (Int) -> String, symbol: String, _ modifiers: UIKeyModifierFlags
    ) -> UIMenu {
        group(zip(1..., actions).map { number, action in
            command(title(number), number == 1 ? symbol : nil, action, "\(number)", modifiers)
        })
    }

    private func command(
        _ title: String, _ symbol: String?, _ action: Selector, _ key: String,
        _ modifiers: UIKeyModifierFlags = .command
    ) -> UIKeyCommand {
        UIKeyCommand(title: title, image: symbol.flatMap { UIImage(systemName: $0) },
                     action: action, input: key, modifierFlags: modifiers)
    }
}
#endif
