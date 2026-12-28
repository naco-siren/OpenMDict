//
//  ReaderHandOff.swift
//  PadReaderUI
//
//  What the two layouts of a window hand each other when it changes width.
//

#if os(iOS)
import PadReaderCore

/// What one layout of a window hands to the other.
struct ReaderHandOff {
    /// What the window searches in; nil when nothing is chosen yet.
    let selection: (any ScopeSelection)?
    /// The open pages, front first.
    let pages: [PageItem]
    /// The index of the page the reader is on.
    let currentPageIndex: Int
    /// What is in front, as a tab; nil when a tab bar has nothing selected.
    let tab: ReaderTab?
}
#endif
