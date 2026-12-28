//
//  CollectionRules.swift
//  PadReaderCore
//
//  The rules for editing the list of collections and the members of one
//  collection: which names are free, how the user's order is applied, and
//  which stored members a device can show.
//
//  Why these are rules rather than plain array edits:
//
//  - The default collection is built in. Its name is supplied by the app
//    (localised), it always comes first, and the user can neither rename nor
//    delete it. Every rule below therefore treats "default" as a property
//    that takes a collection out of the user's reach, and out of the name
//    space: a user collection may carry the same name as the default one.
//  - A collection stores ids of sources. A stored id may point at a source
//    this device has not loaded (its files are still on their way from
//    another device), so what is shown is a filtered view of what is stored,
//    and what is written back must not lose the ids that were filtered out.
//
//  Everything here is a pure function of ids, names and flags. The caller
//  owns the collections, applies the result, stamps modification times and
//  persists.
//

import Foundation

public enum CollectionRules {

    // MARK: - Names

    /// A proposed name is already used by another user collection.
    public struct NameConflict: Error, Equatable, Sendable {
        /// The conflicting name, after trimming.
        public let name: String

        public init(name: String) {
            self.name = name
        }
    }

    /// A name for a new collection that no user collection has yet.
    ///
    /// `base` is returned unchanged when it is free. Otherwise the first
    /// free name of the form `"<base> 2"`, `"<base> 3"`, … is returned.
    /// `base` is compared as given: it is not trimmed, and the comparison is
    /// case-sensitive.
    ///
    /// - Parameters:
    ///   - base: The name the user or the app asked for.
    ///   - existing: Names of the user collections. The default collection's
    ///     name must not be included: it does not reserve a name.
    public static func uniqueName(from base: String, existing: Set<String>) -> String {
        if !existing.contains(base) {
            return base
        }
        var counter = 2
        while existing.contains("\(base) \(counter)") {
            counter += 1
        }
        return "\(base) \(counter)"
    }

    /// The name to store when the user renames a collection.
    ///
    /// The proposed name is trimmed of surrounding whitespace and newlines.
    /// It conflicts when another user collection (a different id, not the
    /// default) already has exactly the trimmed name. Renaming a collection
    /// to its current name is allowed, an empty result is allowed, and the
    /// default collection's name never conflicts.
    ///
    /// This does not check that `id` names a collection the user may rename.
    /// A caller for which a missing or default collection is a silent no-op
    /// must first look for a collection with that id that is not the
    /// default, and only then call this.
    ///
    /// - Parameters:
    ///   - proposed: The name as typed.
    ///   - id: The collection being renamed.
    ///   - among: Every collection, including the one being renamed.
    /// - Returns: The trimmed name.
    /// - Throws: ``NameConflict`` carrying the trimmed name.
    public static func validatedName(
        _ proposed: String,
        forCollection id: String,
        among: [(id: String, name: String, isDefault: Bool)]
    ) throws -> String {
        let trimmed = proposed.trimmingCharacters(in: .whitespacesAndNewlines)
        if among.contains(where: { $0.id != id && !$0.isDefault && $0.name == trimmed }) {
            throw NameConflict(name: trimmed)
        }
        return trimmed
    }

    // MARK: - The list of collections

    /// The new arrangement of the collections after the user reorders the
    /// ones they made, as positions into `collections`.
    ///
    /// Default collections come first, in their current order. They are
    /// followed by one position per id of `userOrder`, in that order: the
    /// first collection that has the id. An id that matches nothing is
    /// skipped.
    ///
    /// `userOrder` is taken as the complete list. A user collection it does
    /// not mention is absent from the result, an id it repeats appears once
    /// per repetition, and the id of a default collection makes that
    /// collection appear a second time after the leading defaults.
    public static func reorderedIndices(
        of collections: [(id: String, isDefault: Bool)],
        userOrder: [String]
    ) -> [Int] {
        let defaults = collections.indices.filter { collections[$0].isDefault }
        let reordered = userOrder.compactMap { id in
            collections.firstIndex(where: { $0.id == id })
        }
        return defaults + reordered
    }

    // MARK: - Members of one collection

    /// The stored members a device can show: those whose source is loaded.
    /// Stored order is kept, and a member stored twice is returned twice.
    public static func visibleMembers(of stored: [String], loaded: Set<String>) -> [String] {
        stored.filter { loaded.contains($0) }
    }

    /// Ids whose stored memberships must survive a write although no
    /// collection in memory lists them: sources this device knows about but
    /// has not loaded. See ``CollectionMembership/merge(incoming:existing:preserved:)``.
    public static func preservedMembers(known: Set<String>, loaded: Set<String>) -> Set<String> {
        known.subtracting(loaded)
    }
}
