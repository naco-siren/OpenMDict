//
//  ReaderTabLayout.swift
//  PadReaderCore
//
//  The tabs of the compact layout, in the order the app shows them.
//
//  A reader has two layouts over the same content: columns side by side
//  where the window is wide, a tab bar where it is narrow. The shells name
//  a tab by what it shows, never by where it sits, so an app can reorder
//  its tabs or leave one out; this type turns a name into the tab bar's
//  index and back.
//
//  It also holds the one rule that crosses the layouts: which content the
//  columns show when a window that was narrow becomes wide.
//

import Foundation

/// What a tab of the compact layout shows.
public enum ReaderTab: Equatable, Sendable {
    /// The query field with its list of found entries, and the open pages.
    case query
    /// The entries the user saved.
    case savedEntries
    /// The entries the user opened before.
    case history
    /// The screens that add, edit and arrange sources and collections.
    case management
}

/// The tabs an app shows in its compact layout, first to last.
public struct ReaderTabLayout: Equatable, Sendable {

    /// The tabs, in tab bar order. The index of a tab here is its index in
    /// the tab bar.
    public let tabs: [ReaderTab]

    /// - Parameter tabs: The tabs, first to last, each named at most once.
    ///   A tab named twice is a programming error and stops the program
    ///   here: index and tab would no longer undo each other.
    public init(tabs: [ReaderTab]) {
        precondition(
            tabs.indices.allSatisfy { tabs.firstIndex(of: tabs[$0]) == $0 },
            "A tab layout names each tab at most once")
        self.tabs = tabs
    }

    /// The tab bar index of `tab`, or `nil` when the layout leaves the tab
    /// out.
    public func index(of tab: ReaderTab) -> Int? {
        tabs.firstIndex(of: tab)
    }

    /// The tab at a tab bar index, or `nil` when `index` is none of the
    /// layout's: negative, or `tabs.count` and above. A tab bar with no
    /// selection reports such an index.
    public func tab(at index: Int) -> ReaderTab? {
        tabs.indices.contains(index) ? tabs[index] : nil
    }

    /// The tab whose content the columns show once a compact layout with
    /// `tab` selected has become wide.
    ///
    /// - Saved entries and history keep their own content.
    /// - Management has columns of its own only while the columns are
    ///   already managing; then the answer is `.management`, which means
    ///   the columns stay as they are. Otherwise it gives way to the query.
    /// - The query tab, and no tab, give the query.
    ///
    /// - Parameters:
    ///   - tab: The selected tab, as `tab(at:)` names it; `nil` when the
    ///     tab bar has no selection.
    ///   - columnsAreManaging: Whether the columns show management screens
    ///     at the moment the window becomes wide. Read once, and only for
    ///     the management tab: every other tab gives its own content, also
    ///     while the columns are managing.
    public static func expandTarget(
        from tab: ReaderTab?,
        columnsAreManaging: @autoclosure () -> Bool
    ) -> ReaderTab {
        switch tab {
        case .savedEntries?:
            return .savedEntries
        case .history?:
            return .history
        case .management?:
            return columnsAreManaging() ? .management : .query
        case .query?, nil:
            return .query
        }
    }
}
