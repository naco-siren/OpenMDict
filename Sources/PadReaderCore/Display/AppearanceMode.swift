//
//  AppearanceMode.swift
//  PadReaderCore
//
//  The reader's light / dark appearance setting.
//
//  The framework declares only the cases and their raw values. Titles,
//  icons and menus are the host's, added as extensions, so the host's
//  members never collide with framework members.
//

import Foundation

/// The appearance pages are shown in.
///
/// Raw values are persisted, so they never change. They are also the segment order of the appearance picker:
/// light on the left, the system setting in the middle, dark on the right.
public enum AppearanceMode: Int, Sendable, CaseIterable {
    case light = 0
    /// Follows the system appearance.
    case system = 1
    case dark = 2
}
