//
//  EntryReference.swift
//  PadReaderCore
//
//  The framework's vocabulary for "a thing the reader can look up":
//
//    source   one installed body of content, identified by an opaque id
//    entry    one item a lookup in a source can land on
//
//  An entry is addressed by the pair (source id, key). What the key *is* —
//  a term, a path with an anchor, a numeric id — is the source's business;
//  the framework only stores it, compares it and hands it back.
//

import Foundation

public struct EntryReference: Hashable, Sendable, Codable {

    /// The source the entry belongs to.
    public let sourceID: String

    /// Identifies the entry within its source. Opaque to the framework.
    public let key: String

    public init(sourceID: String, key: String) {
        self.sourceID = sourceID
        self.key = key
    }
}
