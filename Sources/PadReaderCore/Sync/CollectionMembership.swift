//
//  CollectionMembership.swift
//  PadReaderCore
//
//  Which members to store for a collection when this device does not have
//  every source the collection contains.
//

import Foundation

public enum CollectionMembership {

    /// The members to persist for one collection.
    ///
    /// The collections an app holds in memory only list sources that are
    /// loaded on this device. A source that another device added (its
    /// metadata has synced, its files have not arrived yet) is missing from
    /// them, and writing them back as they are would delete its membership
    /// on every device. `preserved` lists such ids: an existing member with
    /// one of them is kept, at the same place relative to its neighbours,
    /// unless `incoming` already contains it.
    ///
    /// - Parameters:
    ///   - incoming: The collection as this device sees it (loaded sources).
    ///   - existing: The stored members, in their stored order.
    ///   - preserved: Ids that are known but not loaded here.
    public static func merge(incoming: [String], existing: [String],
                             preserved: Set<String>) -> [String] {
        var result = incoming
        var present = Set(incoming)
        for (i, id) in existing.enumerated() where preserved.contains(id) && !present.contains(id) {
            // Insert after the closest earlier stored neighbour that is in the
            // result; at the front when there is none.
            var insertAt = 0
            for j in stride(from: i - 1, through: 0, by: -1) {
                if let pos = result.firstIndex(of: existing[j]) {
                    insertAt = pos + 1
                    break
                }
            }
            result.insert(id, at: insertAt)
            present.insert(id)
        }
        return result
    }
}
