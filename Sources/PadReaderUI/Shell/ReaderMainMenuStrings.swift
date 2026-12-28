//
//  ReaderMainMenuStrings.swift
//  PadReaderUI
//
//  The copy and the symbols of a reader's main menu.
//
//  The framework ships no string catalog, so the defaults are plain
//  English; an app that localizes passes its own strings. The symbols have
//  no defaults, because they say what kind of thing a source is.
//

import Foundation

/// The titles of the menus and commands a `ReaderMainMenu` adds. The items
/// an app adds itself bring theirs with them.
public struct ReaderMainMenuStrings: Sendable {
    /// The menu that says what to search in.
    public var queryMenu: String
    /// Activates the query field.
    public var focusQueryField: String
    /// Searches in the first collection of the sidebar.
    public var searchFirstCollection: String
    /// Searches in one of the collections after the first. Receives its
    /// number among those, from 1 to 9.
    public var searchCollection: @Sendable (_ number: Int) -> String
    /// Searches in a source of the default collection. Receives its number,
    /// from 1 to 9.
    public var searchSource: @Sendable (_ number: Int) -> String
    /// Shows the open pages side by side.
    public var columnsLayout: String
    /// Shows the open pages in a grid.
    public var gridLayout: String
    /// Shows the open pages below each other.
    public var listLayout: String
    /// Goes on to the next of light, system and dark.
    public var toggleAppearance: String
    public var zoomOut: String
    /// Takes the zoom back to its normal level.
    public var actualSize: String
    public var zoomIn: String
    /// Searches for text in the open pages, or in the one on screen while
    /// the window is narrow.
    public var findInPage: String
    /// The menu of the saved entries.
    public var savedEntriesMenu: String
    public var showSavedEntries: String
    /// The menu of the history.
    public var historyMenu: String
    public var showHistory: String
    /// Leaves a search field. Like every command it cannot run while a modal
    /// screen is shown.
    public var dismiss: String
    /// Goes to the page before the current one or, in the list layout, one
    /// screen up.
    public var previousPage: String
    /// Goes to the page after the current one or, in the list layout, one
    /// screen down.
    public var nextPage: String
    /// Searches in the collection or source before the current one.
    public var previousScope: String
    /// Searches in the collection or source after the current one.
    public var nextScope: String

    public init(
        queryMenu: String = "Search",
        focusQueryField: String = "Go to Search Field",
        searchFirstCollection: String = "Search in First Collection",
        searchCollection: @escaping @Sendable (_ number: Int) -> String = { "Search in My Collection \($0)" },
        searchSource: @escaping @Sendable (_ number: Int) -> String = { "Search in Source \($0)" },
        columnsLayout: String = "Show Pages as Columns",
        gridLayout: String = "Show Pages as Grid",
        listLayout: String = "Show Pages as List",
        toggleAppearance: String = "Change Appearance",
        zoomOut: String = "Zoom Out",
        actualSize: String = "Actual Size",
        zoomIn: String = "Zoom In",
        findInPage: String = "Find in Page",
        savedEntriesMenu: String = "Bookmarks",
        showSavedEntries: String = "Show Bookmarks",
        historyMenu: String = "History",
        showHistory: String = "Show History",
        dismiss: String = "Dismiss",
        previousPage: String = "Previous Page",
        nextPage: String = "Next Page",
        previousScope: String = "Previous Collection or Source",
        nextScope: String = "Next Collection or Source"
    ) {
        self.queryMenu = queryMenu
        self.focusQueryField = focusQueryField
        self.searchFirstCollection = searchFirstCollection
        self.searchCollection = searchCollection
        self.searchSource = searchSource
        self.columnsLayout = columnsLayout
        self.gridLayout = gridLayout
        self.listLayout = listLayout
        self.toggleAppearance = toggleAppearance
        self.zoomOut = zoomOut
        self.actualSize = actualSize
        self.zoomIn = zoomIn
        self.findInPage = findInPage
        self.savedEntriesMenu = savedEntriesMenu
        self.showSavedEntries = showSavedEntries
        self.historyMenu = historyMenu
        self.showHistory = showHistory
        self.dismiss = dismiss
        self.previousPage = previousPage
        self.nextPage = nextPage
        self.previousScope = previousScope
        self.nextScope = nextScope
    }

    /// The English defaults.
    public static let english = ReaderMainMenuStrings()
}

/// The SF Symbols of the commands that search in a collection or a source.
public struct ReaderMainMenuSymbols: Sendable {
    /// The first collection.
    public var firstCollection: String
    /// The collections after it.
    public var collection: String
    /// The sources.
    public var source: String

    public init(firstCollection: String, collection: String, source: String) {
        self.firstCollection = firstCollection
        self.collection = collection
        self.source = source
    }
}
