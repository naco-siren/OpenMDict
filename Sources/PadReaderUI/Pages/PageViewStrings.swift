//
//  PageViewStrings.swift
//  PadReaderUI
//
//  The copy a page view shows: the jump-search menu item, the open-count
//  row, the overlay while a page waits for its source, and the enhance
//  slider popover.
//
//  The framework ships no string catalog, so the defaults are plain
//  English; an app that localizes passes its own strings.
//

import Foundation

/// The text a page view shows.
public struct PageViewStrings: Sendable {
    /// The title of the edit-menu item that searches for the selected text.
    public var jumpSearch: String
    /// The open-count row's text for a count.
    public var openCount: @Sendable (Int) -> String
    /// The pending overlay's title. Receives the page title.
    public var loadingTitle: @Sendable (String) -> String
    /// The pending overlay's detail line. Receives the source title.
    public var loadingMessage: @Sendable (String) -> String
    /// The text of the popover the enhance button opens.
    public var enhanceSlider: EnhanceSliderStrings

    public init(
        jumpSearch: String = "Jump Search",
        openCount: @escaping @Sendable (Int) -> String = { "Opened \($0) times" },
        loadingTitle: @escaping @Sendable (String) -> String = { "Loading \u{201C}\($0)\u{201D}\u{2026}" },
        loadingMessage: @escaping @Sendable (String) -> String = {
            "The page appears once \u{201C}\($0)\u{201D} finishes loading."
        },
        enhanceSlider: EnhanceSliderStrings = .english
    ) {
        self.jumpSearch = jumpSearch
        self.openCount = openCount
        self.loadingTitle = loadingTitle
        self.loadingMessage = loadingMessage
        self.enhanceSlider = enhanceSlider
    }

    /// The English defaults.
    public static let english = PageViewStrings()
}
