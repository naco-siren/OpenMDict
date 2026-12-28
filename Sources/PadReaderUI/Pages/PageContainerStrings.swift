//
//  PageContainerStrings.swift
//  PadReaderUI
//
//  The copy of the page container: its navigation bar and the edit-menu
//  item it registers.
//
//  The framework ships no string catalog, so the defaults are plain
//  English; an app that localizes passes its own strings.
//

import Foundation

/// The text the page container shows.
public struct PageContainerStrings: Sendable {
    /// The zoom and appearance menus, and before iOS 16 the zoom buttons
    /// and the appearance button.
    public var menus: DisplayMenuStrings
    /// The title of the layout control's group and of the layout menu.
    public var layoutGroup: String
    /// The layout menu's name for the columns layout.
    public var columnsLayout: String
    /// The layout menu's name for the grid layout.
    public var gridLayout: String
    /// The layout menu's name for the list layout.
    public var listLayout: String
    /// The title of the zoom control in regular width, and of the zoom
    /// menu's button in compact width before iOS 16.
    public var zoomGroup: String
    /// The title of the zoom control in compact width. Receives the
    /// current step as shown to the user, such as "125%".
    public var currentZoomLevel: @Sendable (String) -> String
    /// The placeholder of the search bar that highlights text in the pages.
    public var highlightPlaceholder: String
    /// The title of the edit-menu item that searches for the selected
    /// text, which the container registers before iOS 26. Pass the same
    /// text as the page views' `PageViewStrings.jumpSearch`: before iOS 26
    /// the edit menu shows this title, from iOS 26 the page view's.
    public var jumpSearch: String

    public init(
        menus: DisplayMenuStrings = .english,
        layoutGroup: String = "Layout",
        columnsLayout: String = "Columns",
        gridLayout: String = "Grid",
        listLayout: String = "List",
        zoomGroup: String = "Zoom",
        currentZoomLevel: @escaping @Sendable (String) -> String = { "Current level: \($0)" },
        highlightPlaceholder: String = "Keywords to highlight\u{2026}",
        jumpSearch: String = "Jump Search"
    ) {
        self.menus = menus
        self.layoutGroup = layoutGroup
        self.columnsLayout = columnsLayout
        self.gridLayout = gridLayout
        self.listLayout = listLayout
        self.zoomGroup = zoomGroup
        self.currentZoomLevel = currentZoomLevel
        self.highlightPlaceholder = highlightPlaceholder
        self.jumpSearch = jumpSearch
    }

    /// The English defaults.
    public static let english = PageContainerStrings()
}
