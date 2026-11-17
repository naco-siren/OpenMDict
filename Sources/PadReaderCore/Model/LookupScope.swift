//
//  LookupScope.swift
//  PadReaderCore
//
//  Where the user was searching when they landed on an entry:
//
//    source       one source on its own
//    collection   a named set of sources searched together
//
//  A lookup can also have no scope at all — the entry was opened from a
//  list, a link or another app rather than from a search. APIs express that
//  with an optional `LookupScope`.
//

import Foundation

public enum LookupScope: Hashable, Sendable {

    /// The search was limited to the source with this id.
    case source(String)

    /// The search ran across the collection with this id.
    case collection(String)
}
