//
//  SidebarDestination.swift
//  PadReaderUI
//
//  A place in the app that the sidebar leads to besides its sources, such
//  as a list of saved entries, an import or the settings.
//
//  Why: which places there are, their order and when they are offered is
//  the app's choice, so it gives them as one list of values. The sidebar
//  shows the list in a section of its own, and a layout whose sidebar
//  leaves that section out shows it in a DestinationListViewController.
//

import Foundation

/// The sections of the library sidebar, in order.
public enum LibrarySidebarSection: CaseIterable, Sendable {
    /// The collection of every source, and its sources.
    case sources
    /// The collections the user made, each with its sources, under a
    /// heading.
    case collections
    /// The app's other places, under a heading.
    case destinations
}

/// One place the sidebar leads to.
public struct SidebarDestination: Identifiable, Hashable, Sendable {
    /// Names the place to the app, which decides what a tap does.
    public let id: String
    public let title: String
    /// The SF Symbol beside the title.
    public let symbol: String
    /// Whether the place takes over the columns beside the sidebar. Its row
    /// then stays selected in place of a source or collection; below
    /// another section's rows it clears the selection, too, but is released
    /// itself. Other rows are released at once and leave the selection
    /// alone.
    public let staysSelected: Bool
    /// The section that offers the place once more, below its own rows,
    /// while the sidebar is being edited or the section is empty: where the
    /// user adds what that section lists. `.destinations` has no effect.
    public let inlineSection: LibrarySidebarSection?
    /// Whether the place is outside the app, such as the system's settings.
    /// A sidebar that slides over a compact layout then stays open for the
    /// user to come back to; it closes for every other place.
    public let isOutsideApp: Bool

    public init(
        id: String,
        title: String,
        symbol: String,
        staysSelected: Bool = false,
        inlineSection: LibrarySidebarSection? = nil,
        isOutsideApp: Bool = false
    ) {
        self.id = id
        self.title = title
        self.symbol = symbol
        self.staysSelected = staysSelected
        self.inlineSection = inlineSection
        self.isOutsideApp = isOutsideApp
    }
}
