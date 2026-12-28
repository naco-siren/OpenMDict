//
//  DisplayMenuStrings.swift
//  PadReaderUI
//
//  The copy of the zoom and appearance menus.
//
//  The framework ships no string catalog, so the defaults are plain
//  English; an app that localizes passes its own strings.
//

import Foundation

/// The text the zoom and appearance menus show.
public struct DisplayMenuStrings: Sendable {
    /// The zoom menu's title. It receives the current step as shown to the
    /// user, such as "125%".
    public var zoomTitle: @Sendable (String) -> String
    /// The action that moves one zoom step up.
    public var zoomIn: String
    /// The action that returns to the default zoom step.
    public var resetZoom: String
    /// The action that moves one zoom step down.
    public var zoomOut: String
    /// The appearance menu's title.
    public var appearanceTitle: String
    /// The action that forces the light appearance.
    public var light: String
    /// The action that follows the system appearance.
    public var system: String
    /// The action that forces the dark appearance.
    public var dark: String

    public init(
        zoomTitle: @escaping @Sendable (String) -> String = { "Current zoom level: \($0)" },
        zoomIn: String = "Zoom In",
        resetZoom: String = "Reset",
        zoomOut: String = "Zoom Out",
        appearanceTitle: String = "Appearance",
        light: String = "Light",
        system: String = "Auto",
        dark: String = "Dark"
    ) {
        self.zoomTitle = zoomTitle
        self.zoomIn = zoomIn
        self.resetZoom = resetZoom
        self.zoomOut = zoomOut
        self.appearanceTitle = appearanceTitle
        self.light = light
        self.system = system
        self.dark = dark
    }

    /// The plain English copy, used when an app passes none.
    public static let english = DisplayMenuStrings()
}
