//
//  PageLayoutMode.swift
//  PadReaderCore
//
//  How the open pages are arranged on screen.
//
//  The framework declares only the cases and their raw values. Titles and
//  icons are the host's, added as extensions, so the host's members never
//  collide with framework members.
//

import Foundation

/// The arrangement of the open pages.
///
/// Raw values are persisted in scene state, so they never change. They are
/// also the segment order of the layout picker.
public enum PageLayoutMode: Int, Sendable, CaseIterable {
    /// Pages side by side in a horizontal strip, each scrolling on its own.
    case columns = 0
    /// Pages as non-scrolling tiles; selecting one focuses it.
    case grid = 1
    /// One full-height page per screen, paged through vertically.
    case list = 2
}
