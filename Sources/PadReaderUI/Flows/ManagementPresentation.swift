//
//  ManagementPresentation.swift
//  PadReaderUI
//
//  Where the shell shows a management screen.
//
//  A screen reads it to choose its own chrome: in a column or a modal
//  sheet it needs its own way out, while a pushed screen can rely on the
//  navigation bar's back button. The shell chooses it when it asks the
//  factory for the screen, and it never changes afterwards.
//

import Foundation

/// How the shell shows a management screen.
public enum ManagementPresentation: Hashable, Sendable {
    /// A column of a split view, beside the reading or library content.
    case column
    /// A screen pushed onto a navigation stack, which provides the back
    /// button.
    case pushed
    /// A modal sheet over the current screen.
    case modal
}
