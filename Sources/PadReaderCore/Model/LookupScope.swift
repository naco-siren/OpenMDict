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
//  A scope is often carried around or written down as two optional ids, one
//  per case, of which at most one is set. The extension below converts in
//  both directions: a scope to its pair of ids, and a caller's pair of ids
//  to a scope. Ids are opaque here — an empty string is an id like any
//  other, and no id has a special meaning.
//

import Foundation

public enum LookupScope: Hashable, Sendable {

    /// The search was limited to the source with this id.
    case source(String)

    /// The search ran across the collection with this id.
    case collection(String)
}

extension LookupScope {

    /// The scope for a caller's pair of optional ids.
    ///
    /// The source id wins when both are present; the result is `nil` when
    /// both are `nil`. Only `nil` means "absent": an empty string is kept as
    /// an ordinary id.
    ///
    /// This is the rule for ids a caller holds in memory. A store reading
    /// its own persisted columns back may apply a stricter rule (for
    /// example, counting an empty column as absent) and should keep doing
    /// so itself rather than go through this initialiser.
    public init?(sourceID: String?, collectionID: String?) {
        if let sourceID {
            self = .source(sourceID)
        } else if let collectionID {
            self = .collection(collectionID)
        } else {
            return nil
        }
    }

    /// The id when this is `.source`, otherwise `nil`.
    public var sourceID: String? {
        switch self {
        case .source(let id): return id
        case .collection: return nil
        }
    }

    /// The id when this is `.collection`, otherwise `nil`.
    public var collectionID: String? {
        switch self {
        case .source: return nil
        case .collection(let id): return id
        }
    }
}
