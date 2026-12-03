//
//  PageItem+UniqueIDs.swift
//  PadReaderUI
//
//  The check a page collection makes, in DEBUG builds, on the pages it is
//  given to show.
//

import PadReaderCore

extension PageItem {
    /// Whether no two of `pages` share an id. A page collection shows each
    /// page at most once and tells its pages apart by id.
    static func idsAreUnique(_ pages: [PageItem]) -> Bool {
        Set(pages.map { $0.id }).count == pages.count
    }
}
