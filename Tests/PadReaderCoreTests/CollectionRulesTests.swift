import Testing
import Foundation
@testable import PadReaderCore

// MARK: - Table tests

@Suite
struct CollectionRulesTests {

    // MARK: uniqueName

    @Test("A free base name is returned unchanged; a taken one gets the first free numeric suffix from 2")
    func uniqueNameTable() {
        let cases: [(base: String, existing: Set<String>, expected: String)] = [
            ("New", [], "New"),
            ("New", ["Other"], "New"),
            ("New", ["New"], "New 2"),
            ("New", ["New", "New 2"], "New 3"),
            ("New", ["New", "New 2", "New 3", "New 5"], "New 4"),
            // A gap is only used when the base itself is taken.
            ("New", ["New 2"], "New"),
            // "New 1" is never produced and never consulted.
            ("New", ["New", "New 1"], "New 2"),
            // The base is compared as given: no trimming, case-sensitive.
            ("New ", ["New"], "New "),
            ("new", ["New"], "new"),
            ("", [""], " 2"),
            ("", ["", " 2"], " 3"),
            // A base that already ends in a number gets a second suffix.
            ("New 2", ["New 2"], "New 2 2"),
        ]
        for c in cases {
            #expect(CollectionRules.uniqueName(from: c.base, existing: c.existing) == c.expected,
                    "base \"\(c.base)\" existing \(c.existing.sorted())")
        }
    }

    // MARK: validatedName

    static let three: [(id: String, name: String, isDefault: Bool)] = [
        (id: "all", name: "Everything", isDefault: true),
        (id: "u1", name: "Greek", isDefault: false),
        (id: "u2", name: "Latin", isDefault: false),
    ]

    @Test("The proposed name is trimmed of whitespace and newlines at both ends only")
    func validatedNameTrims() throws {
        let cases: [(proposed: String, expected: String)] = [
            ("Hebrew", "Hebrew"),
            ("  Hebrew\n", "Hebrew"),
            ("\t Old  Norse \r\n", "Old  Norse"),
            ("", ""),
            (" \n\t", ""),
        ]
        for c in cases {
            let name = try CollectionRules.validatedName(c.proposed, forCollection: "u1", among: Self.three)
            #expect(name == c.expected, "proposed \"\(c.proposed)\"")
        }
    }

    @Test("Another user collection with the trimmed name is a conflict that carries the trimmed name")
    func validatedNameConflict() {
        #expect(throws: CollectionRules.NameConflict(name: "Latin")) {
            try CollectionRules.validatedName("Latin", forCollection: "u1", among: Self.three)
        }
        #expect(throws: CollectionRules.NameConflict(name: "Latin")) {
            try CollectionRules.validatedName("  Latin \n", forCollection: "u1", among: Self.three)
        }
    }

    @Test("Own name, the default collection's name and a differently cased name are not conflicts")
    func validatedNameNonConflicts() throws {
        #expect(try CollectionRules.validatedName("Greek", forCollection: "u1", among: Self.three) == "Greek")
        #expect(try CollectionRules.validatedName(" Greek ", forCollection: "u1", among: Self.three) == "Greek")
        #expect(try CollectionRules.validatedName("Everything", forCollection: "u1", among: Self.three) == "Everything")
        #expect(try CollectionRules.validatedName("latin", forCollection: "u1", among: Self.three) == "latin")
        #expect(try CollectionRules.validatedName("X", forCollection: "u1", among: []) == "X")
    }

    @Test("Stored names are compared untrimmed; an empty name conflicts with an empty name")
    func validatedNameComparesStoredAsIs() throws {
        let among: [(id: String, name: String, isDefault: Bool)] = [
            (id: "u1", name: "Greek", isDefault: false),
            (id: "u2", name: " Latin", isDefault: false),
            (id: "u3", name: "", isDefault: false),
        ]
        // " Latin" trims to "Latin", which is not the stored " Latin".
        #expect(try CollectionRules.validatedName(" Latin", forCollection: "u1", among: among) == "Latin")
        #expect(throws: CollectionRules.NameConflict(name: "")) {
            try CollectionRules.validatedName("  ", forCollection: "u1", among: among)
        }
        #expect(try CollectionRules.validatedName("  ", forCollection: "u3", among: among) == "")
    }

    @Test("The collection being renamed is not looked up: an unknown or default id is validated like any other")
    func validatedNameDoesNotCheckTarget() throws {
        #expect(try CollectionRules.validatedName("Hebrew", forCollection: "missing", among: Self.three) == "Hebrew")
        #expect(throws: CollectionRules.NameConflict(name: "Greek")) {
            try CollectionRules.validatedName("Greek", forCollection: "missing", among: Self.three)
        }
        #expect(throws: CollectionRules.NameConflict(name: "Greek")) {
            try CollectionRules.validatedName("Greek", forCollection: "all", among: Self.three)
        }
    }

    // MARK: userCollectionIndex

    @Test("Only a non-default collection is found; the first match wins")
    func userCollectionIndexTable() {
        let list: [(id: String, isDefault: Bool)] = [
            (id: "all", isDefault: true),
            (id: "u1", isDefault: false),
            (id: "u2", isDefault: false),
            (id: "u1", isDefault: false),
            (id: "x", isDefault: true),
            (id: "x", isDefault: false),
        ]
        #expect(CollectionRules.userCollectionIndex(of: "u1", in: list) == 1)
        #expect(CollectionRules.userCollectionIndex(of: "u2", in: list) == 2)
        #expect(CollectionRules.userCollectionIndex(of: "all", in: list) == nil)
        #expect(CollectionRules.userCollectionIndex(of: "missing", in: list) == nil)
        // A default collection with the id is skipped, a later user one found.
        #expect(CollectionRules.userCollectionIndex(of: "x", in: list) == 5)
        #expect(CollectionRules.userCollectionIndex(of: "u1", in: []) == nil)
    }

    // MARK: indicesAfterDeleting

    @Test("Deleting removes every user collection with the id and never a default one")
    func indicesAfterDeletingTable() {
        let list: [(id: String, isDefault: Bool)] = [
            (id: "all", isDefault: true),
            (id: "u1", isDefault: false),
            (id: "u2", isDefault: false),
            (id: "u1", isDefault: false),
        ]
        #expect(CollectionRules.indicesAfterDeleting("u2", from: list) == [0, 1, 3])
        #expect(CollectionRules.indicesAfterDeleting("u1", from: list) == [0, 2])
        #expect(CollectionRules.indicesAfterDeleting("all", from: list) == [0, 1, 2, 3])
        #expect(CollectionRules.indicesAfterDeleting("missing", from: list) == [0, 1, 2, 3])
        #expect(CollectionRules.indicesAfterDeleting("u1", from: []) == [])
    }

    // MARK: reordered

    static let four: [(id: String, isDefault: Bool)] = [
        (id: "all", isDefault: true),
        (id: "u1", isDefault: false),
        (id: "u2", isDefault: false),
        (id: "u3", isDefault: false),
    ]

    @Test("Defaults first in their current order, then the user's order")
    func reorderedTable() {
        let cases: [(userOrder: [String], ids: [String], indices: [Int])] = [
            (["u3", "u1", "u2"], ["all", "u3", "u1", "u2"], [0, 3, 1, 2]),
            (["u1", "u2", "u3"], ["all", "u1", "u2", "u3"], [0, 1, 2, 3]),
            // Unknown ids are skipped.
            (["u2", "gone", "u1", "u3"], ["all", "u2", "u1", "u3"], [0, 2, 1, 3]),
            // A user collection the order does not mention is dropped.
            (["u2"], ["all", "u2"], [0, 2]),
            ([], ["all"], [0]),
            // A repeated id is repeated.
            (["u1", "u1"], ["all", "u1", "u1"], [0, 1, 1]),
            // The default's id in the user order makes it appear twice.
            (["u1", "all"], ["all", "u1", "all"], [0, 1, 0]),
        ]
        for c in cases {
            #expect(CollectionRules.reordered(currentIDs: Self.four, userOrder: c.userOrder) == c.ids,
                    "userOrder \(c.userOrder)")
            #expect(CollectionRules.reorderedIndices(of: Self.four, userOrder: c.userOrder) == c.indices,
                    "userOrder \(c.userOrder)")
        }
    }

    @Test("Defaults are moved to the front wherever they were; several keep their relative order")
    func reorderedMovesDefaultsToFront() {
        let list: [(id: String, isDefault: Bool)] = [
            (id: "u1", isDefault: false),
            (id: "d1", isDefault: true),
            (id: "u2", isDefault: false),
            (id: "d2", isDefault: true),
        ]
        #expect(CollectionRules.reorderedIndices(of: list, userOrder: ["u2", "u1"]) == [1, 3, 2, 0])
        #expect(CollectionRules.reordered(currentIDs: list, userOrder: ["u2", "u1"]) == ["d1", "d2", "u2", "u1"])
        #expect(CollectionRules.reorderedIndices(of: [], userOrder: ["u1"]) == [])
    }

    @Test("With duplicate ids the first collection with the id is taken, default or not")
    func reorderedFirstMatch() {
        let list: [(id: String, isDefault: Bool)] = [
            (id: "x", isDefault: false),
            (id: "x", isDefault: true),
            (id: "x", isDefault: false),
        ]
        #expect(CollectionRules.reorderedIndices(of: list, userOrder: ["x"]) == [1, 0])
    }

    // MARK: members

    @Test("Adding appends once; an existing member means no change at all")
    func appendingTable() {
        #expect(CollectionRules.appending("c", to: ["a", "b"]) == ["a", "b", "c"])
        #expect(CollectionRules.appending("a", to: []) == ["a"])
        #expect(CollectionRules.appending("a", to: ["a", "b"]) == nil)
        #expect(CollectionRules.appending("b", to: ["a", "b", "b"]) == nil)
        // Ids are compared exactly.
        #expect(CollectionRules.appending("A", to: ["a"]) == ["a", "A"])
    }

    @Test("Removing drops every occurrence and keeps the order of the rest")
    func removingTable() {
        #expect(CollectionRules.removing("b", from: ["a", "b", "c"]) == ["a", "c"])
        #expect(CollectionRules.removing("b", from: ["b", "a", "b", "c", "b"]) == ["a", "c"])
        #expect(CollectionRules.removing("x", from: ["a", "b"]) == ["a", "b"])
        #expect(CollectionRules.removing("x", from: []) == [])
        #expect(CollectionRules.removing("a", from: ["a"]) == [])
    }

    @Test("Visible members are the stored ones that are loaded, in stored order, duplicates kept")
    func visibleMembersTable() {
        #expect(CollectionRules.visibleMembers(of: ["a", "b", "c"], loaded: ["a", "b", "c"]) == ["a", "b", "c"])
        #expect(CollectionRules.visibleMembers(of: ["c", "n", "a"], loaded: ["a", "b", "c"]) == ["c", "a"])
        #expect(CollectionRules.visibleMembers(of: ["a", "n", "a"], loaded: ["a"]) == ["a", "a"])
        #expect(CollectionRules.visibleMembers(of: ["a", "b"], loaded: []) == [])
        #expect(CollectionRules.visibleMembers(of: [], loaded: ["a"]) == [])
    }

    @Test("Preserved members are the known ids that are not loaded")
    func preservedMembersTable() {
        #expect(CollectionRules.preservedMembers(known: ["a", "b", "n"], loaded: ["a", "b"]) == ["n"])
        #expect(CollectionRules.preservedMembers(known: ["a"], loaded: ["a", "b"]) == [])
        #expect(CollectionRules.preservedMembers(known: [], loaded: ["a"]) == [])
        #expect(CollectionRules.preservedMembers(known: ["a", "b"], loaded: []) == ["a", "b"])
    }

    @Test("What is hidden by visibleMembers and preserved by preservedMembers survives a merge on write")
    func visibleAndPreservedRoundTrip() {
        let stored = ["a", "n", "b"]
        let loaded: Set<String> = ["a", "b"]
        let known: Set<String> = ["a", "b", "n"]
        let visible = CollectionRules.visibleMembers(of: stored, loaded: loaded)
        #expect(visible == ["a", "b"])
        let written = CollectionMembership.merge(
            incoming: visible, existing: stored,
            preserved: CollectionRules.preservedMembers(known: known, loaded: loaded)
        )
        #expect(written == stored)
    }
}

// MARK: - Differential tests against a transcription of the original

/// Deterministic generator (64-bit linear congruential, constant seed).
private struct LCG {
    var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> Int {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Int(state >> 33)
    }

    mutating func below(_ bound: Int) -> Int { next() % bound }

    mutating func pick<T>(_ values: [T]) -> T { values[below(values.count)] }

    mutating func chance(_ numerator: Int, in denominator: Int) -> Bool {
        below(denominator) < numerator
    }
}

/// Stand-in for the app's reference-typed collection object. `tag` is unique
/// per object so that results can be compared by identity even when ids
/// collide.
private final class RefGroup {
    let tag: Int
    let id: String
    var name: String
    let isDefault: Bool
    var memberIDs: [String]

    init(tag: Int, id: String, name: String, isDefault: Bool, memberIDs: [String]) {
        self.tag = tag
        self.id = id
        self.name = name
        self.isDefault = isDefault
        self.memberIDs = memberIDs
    }
}

private struct RefNameConflict: Error, Equatable {
    let name: String
}

/// Transcription of the collection code of
/// Apps/iOS/OpenMDict-iOS/OpenMDict-iOS/Services/DictionaryService.swift
/// over plain ids. Persistence, logging, timestamps and display refreshes
/// are left out; structure and evaluation order follow the original.
private final class RefService {
    var groups: [RefGroup]
    /// Ids of the loaded sources, in load order (may repeat).
    var allSourceIDs: [String]
    /// Ids that have a metadata row.
    var knownIDs: [String]

    init(groups: [RefGroup], allSourceIDs: [String], knownIDs: [String]) {
        self.groups = groups
        self.allSourceIDs = allSourceIDs
        self.knownIDs = knownIDs
    }

    // Lines 671-674 and 738-742: members restored for one stored collection.
    func validIds(of storedIDs: [String]) -> [String] {
        let validIds = storedIDs.filter { id in
            allSourceIDs.contains { $0 == id }
        }
        return validIds
    }

    // Lines 1409-1410.
    func preserved() -> Set<String> {
        let loaded = Set(allSourceIDs)
        let preserved = Set(knownIDs).subtracting(loaded)
        return preserved
    }

    // Lines 1433-1451. Returns the name the new collection gets.
    func createGroup(name: String, tag: Int, id: String) -> String {
        let finalName = uniqueGroupName(from: name)
        let group = RefGroup(tag: tag, id: id, name: finalName, isDefault: false, memberIDs: [])
        groups.append(group)
        return finalName
    }

    // Lines 1455-1473. Returns false for the silent return of the first guard.
    func renameGroup(id: String, newName: String) throws -> Bool {
        guard let group = groups.first(where: { $0.id == id && !$0.isDefault }) else {
            return false
        }

        let trimmedName = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        if groups.contains(where: { $0.id != id && !$0.isDefault && $0.name == trimmedName }) {
            throw RefNameConflict(name: trimmedName)
        }

        group.name = trimmedName
        return true
    }

    // Lines 1485-1498.
    func uniqueGroupName(from baseName: String) -> String {
        let existingNames = Set(groups.filter { !$0.isDefault }.map { $0.name })

        if !existingNames.contains(baseName) {
            return baseName
        }

        var counter = 2
        while existingNames.contains("\(baseName) \(counter)") {
            counter += 1
        }
        return "\(baseName) \(counter)"
    }

    // Lines 1501-1508.
    func deleteGroup(id: String) {
        groups.removeAll { $0.id == id && !$0.isDefault }
    }

    // Lines 1512-1521.
    func reorderUserGroups(newOrder: [String]) {
        let defaultGroups = groups.filter { $0.isDefault }
        let reordered = newOrder.compactMap { id in groups.first { $0.id == id } }

        groups = defaultGroups + reordered
    }

    // Lines 1524-1540. Returns false when nothing was changed or persisted.
    func addMember(groupId: String, memberId: String) -> Bool {
        guard let group = groups.first(where: { $0.id == groupId && !$0.isDefault }) else {
            return false
        }
        guard !group.memberIDs.contains(memberId) else {
            return false
        }

        group.memberIDs.append(memberId)
        return true
    }

    // Lines 1543-1555. Returns false for the silent return of the guard.
    func removeMember(groupId: String, memberId: String) -> Bool {
        guard let group = groups.first(where: { $0.id == groupId && !$0.isDefault }) else {
            return false
        }

        group.memberIDs.removeAll { $0 == memberId }
        return true
    }

    // Lines 1558-1570. No rule here (the lookup accepts the default
    // collection too and the new order is stored verbatim); transcribed so
    // that generated histories include it.
    func reorderMembers(groupId: String, newOrder: [String]) -> Bool {
        guard let group = groups.first(where: { $0.id == groupId }) else {
            return false
        }

        group.memberIDs = newOrder
        return true
    }
}

/// The same state edited only through `CollectionRules`, the way the service
/// is meant to call it. The rows are objects, as the app's collections are:
/// a reorder that names one id twice lists the same object twice, and a
/// later edit of it shows at both places.
private final class NewRow {
    let tag: Int
    let id: String
    var name: String
    let isDefault: Bool
    var memberIDs: [String]

    init(tag: Int, id: String, name: String, isDefault: Bool, memberIDs: [String]) {
        self.tag = tag
        self.id = id
        self.name = name
        self.isDefault = isDefault
        self.memberIDs = memberIDs
    }
}

private struct NewService {
    var rows: [NewRow]

    var flags: [(id: String, isDefault: Bool)] {
        rows.map { (id: $0.id, isDefault: $0.isDefault) }
    }

    var named: [(id: String, name: String, isDefault: Bool)] {
        rows.map { (id: $0.id, name: $0.name, isDefault: $0.isDefault) }
    }

    func uniqueName(from base: String) -> String {
        CollectionRules.uniqueName(
            from: base,
            existing: Set(rows.filter { !$0.isDefault }.map { $0.name })
        )
    }

    mutating func create(name: String, tag: Int, id: String) -> String {
        let finalName = uniqueName(from: name)
        rows.append(NewRow(tag: tag, id: id, name: finalName, isDefault: false, memberIDs: []))
        return finalName
    }

    mutating func rename(id: String, newName: String) throws -> Bool {
        guard let index = CollectionRules.userCollectionIndex(of: id, in: flags) else {
            return false
        }
        let validated = try CollectionRules.validatedName(newName, forCollection: id, among: named)
        rows[index].name = validated
        return true
    }

    mutating func delete(id: String) {
        let current = rows
        rows = CollectionRules.indicesAfterDeleting(id, from: flags).map { current[$0] }
    }

    mutating func reorder(userOrder: [String]) {
        let current = rows
        rows = CollectionRules.reorderedIndices(of: flags, userOrder: userOrder).map { current[$0] }
    }

    mutating func addMember(collectionID: String, member: String) -> Bool {
        guard let index = CollectionRules.userCollectionIndex(of: collectionID, in: flags) else {
            return false
        }
        guard let members = CollectionRules.appending(member, to: rows[index].memberIDs) else {
            return false
        }
        rows[index].memberIDs = members
        return true
    }

    mutating func removeMember(collectionID: String, member: String) -> Bool {
        guard let index = CollectionRules.userCollectionIndex(of: collectionID, in: flags) else {
            return false
        }
        rows[index].memberIDs = CollectionRules.removing(member, from: rows[index].memberIDs)
        return true
    }

    mutating func reorderMembers(collectionID: String, newOrder: [String]) -> Bool {
        guard let index = rows.firstIndex(where: { $0.id == collectionID }) else {
            return false
        }
        rows[index].memberIDs = newOrder
        return true
    }
}

@Suite
struct CollectionRulesDifferentialTests {

    // Small alphabets so that collisions, duplicates and misses are common.
    static let collectionIDs = ["all", "g1", "g2", "g3", "g4", "g5"]
    static let memberIDs = ["s1", "s2", "s3", "s4", "s5", "s6", "s7"]
    static let names = [
        "New", "New 2", "New 3", "New 4", "New 2 2", "Greek", "Latin",
        "", " 2", "Everything", "new",
    ]
    static let paddings = ["", "", "", " ", "  ", "\n", "\t", " \r\n"]

    private static func name(_ rng: inout LCG) -> String {
        rng.pick(names)
    }

    private static func paddedName(_ rng: inout LCG) -> String {
        rng.pick(paddings) + rng.pick(names) + rng.pick(paddings)
    }

    private static func ids(_ rng: inout LCG, from alphabet: [String], upTo maxCount: Int) -> [String] {
        (0..<rng.below(maxCount + 1)).map { _ in rng.pick(alphabet) }
    }

    /// A random list of collections. Usually one default collection first
    /// with unique ids, as the app keeps it; sometimes no default, several
    /// defaults, defaults in the middle, or repeated ids.
    private static func makeState(_ rng: inout LCG) -> (ref: RefService, new: NewService, nextTag: Int) {
        let wellFormed = rng.chance(2, in: 3)
        var groups: [RefGroup] = []
        var rows: [NewRow] = []
        var tag = 0

        func add(id: String, name: String, isDefault: Bool, members: [String]) {
            groups.append(RefGroup(tag: tag, id: id, name: name, isDefault: isDefault, memberIDs: members))
            rows.append(NewRow(tag: tag, id: id, name: name, isDefault: isDefault, memberIDs: members))
            tag += 1
        }

        if wellFormed {
            add(id: "all", name: "Everything", isDefault: true,
                members: ids(&rng, from: memberIDs, upTo: 5))
            let count = rng.below(5)
            for index in 0..<count {
                add(id: collectionIDs[index + 1], name: name(&rng), isDefault: false,
                    members: ids(&rng, from: memberIDs, upTo: 5))
            }
        } else {
            let count = rng.below(7)
            for _ in 0..<count {
                add(id: rng.pick(collectionIDs), name: name(&rng), isDefault: rng.chance(1, in: 4),
                    members: ids(&rng, from: memberIDs, upTo: 5))
            }
        }

        let ref = RefService(
            groups: groups,
            allSourceIDs: ids(&rng, from: memberIDs, upTo: 6),
            knownIDs: ids(&rng, from: memberIDs, upTo: 6)
        )
        return (ref, NewService(rows: rows), tag)
    }

    private static func snapshot(_ ref: RefService) -> [String] {
        ref.groups.map { "\($0.tag)|\($0.id)|\($0.name)|\($0.isDefault)|\($0.memberIDs.joined(separator: ","))" }
    }

    private static func snapshot(_ new: NewService) -> [String] {
        new.rows.map { "\($0.tag)|\($0.id)|\($0.name)|\($0.isDefault)|\($0.memberIDs.joined(separator: ","))" }
    }

    @Test("uniqueName agrees with the original over generated name sets")
    func uniqueNameDifferential() {
        var rng = LCG(seed: 0x5EED_0001)
        for round in 0..<500 {
            let state = Self.makeState(&rng)
            let base = rng.chance(1, in: 3) ? Self.paddedName(&rng) : Self.name(&rng)
            let expected = state.ref.uniqueGroupName(from: base)
            let actual = state.new.uniqueName(from: base)
            #expect(actual == expected, "round \(round) base \"\(base)\"")
        }
    }

    @Test("validatedName agrees with the original's trimming and conflict rule")
    func validatedNameDifferential() {
        var rng = LCG(seed: 0x5EED_0002)
        var conflicts = 0
        var renames = 0
        var misses = 0
        for round in 0..<600 {
            var state = Self.makeState(&rng)
            let id = rng.pick(Self.collectionIDs + ["missing"])
            let proposed = Self.paddedName(&rng)

            let expected: String
            do {
                expected = try state.ref.renameGroup(id: id, newName: proposed) ? "renamed" : "missing"
            } catch let conflict as RefNameConflict {
                expected = "conflict:\(conflict.name)"
            } catch {
                expected = "unexpected:\(error)"
            }

            let actual: String
            do {
                actual = try state.new.rename(id: id, newName: proposed) ? "renamed" : "missing"
            } catch let conflict as CollectionRules.NameConflict {
                actual = "conflict:\(conflict.name)"
            } catch {
                actual = "unexpected:\(error)"
            }

            #expect(actual == expected, "round \(round) id \(id) proposed \"\(proposed)\"")
            #expect(Self.snapshot(state.new) == Self.snapshot(state.ref), "round \(round)")
            if expected == "renamed" { renames += 1 }
            else if expected == "missing" { misses += 1 }
            else { conflicts += 1 }
        }
        // The generator must reach every outcome, or the comparison is hollow.
        #expect(conflicts > 5)
        #expect(renames > 20)
        #expect(misses > 20)
    }

    @Test("reorderedIndices and reordered agree with the original")
    func reorderedDifferential() {
        var rng = LCG(seed: 0x5EED_0003)
        for round in 0..<500 {
            var state = Self.makeState(&rng)
            let userOrder = Self.ids(&rng, from: Self.collectionIDs + ["missing"], upTo: 7)
            let idsBefore = state.new.flags

            state.ref.reorderUserGroups(newOrder: userOrder)
            let expectedIDs = state.ref.groups.map(\.id)
            #expect(CollectionRules.reordered(currentIDs: idsBefore, userOrder: userOrder) == expectedIDs,
                    "round \(round) userOrder \(userOrder)")

            state.new.reorder(userOrder: userOrder)
            #expect(Self.snapshot(state.new) == Self.snapshot(state.ref),
                    "round \(round) userOrder \(userOrder)")
        }
    }

    @Test("visibleMembers and preservedMembers agree with the original")
    func membersDifferential() {
        var rng = LCG(seed: 0x5EED_0004)
        for round in 0..<500 {
            let state = Self.makeState(&rng)
            let stored = Self.ids(&rng, from: Self.memberIDs + ["gone"], upTo: 8)
            let loaded = Set(state.ref.allSourceIDs)

            #expect(CollectionRules.visibleMembers(of: stored, loaded: loaded) == state.ref.validIds(of: stored),
                    "round \(round) stored \(stored)")
            #expect(CollectionRules.preservedMembers(known: Set(state.ref.knownIDs), loaded: loaded)
                        == state.ref.preserved(),
                    "round \(round)")
        }
    }

    @Test("A generated history of edits leaves both implementations in the same state after every step")
    func historyDifferential() {
        var rng = LCG(seed: 0x5EED_0005)
        var steps = 0
        for round in 0..<300 {
            var state = Self.makeState(&rng)
            var tag = state.nextTag
            #expect(Self.snapshot(state.new) == Self.snapshot(state.ref), "round \(round) initial")

            for step in 0..<12 {
                let id = rng.pick(Self.collectionIDs + ["missing"])
                let label: String
                let expected: String
                let actual: String

                switch rng.below(8) {
                case 0:
                    let base = Self.name(&rng)
                    let newID = "n\(tag)"
                    label = "create \"\(base)\""
                    expected = state.ref.createGroup(name: base, tag: tag, id: newID)
                    actual = state.new.create(name: base, tag: tag, id: newID)
                    tag += 1
                case 1:
                    let proposed = Self.paddedName(&rng)
                    label = "rename \(id) \"\(proposed)\""
                    do {
                        expected = try state.ref.renameGroup(id: id, newName: proposed) ? "renamed" : "missing"
                    } catch let conflict as RefNameConflict {
                        expected = "conflict:\(conflict.name)"
                    } catch {
                        expected = "unexpected:\(error)"
                    }
                    do {
                        actual = try state.new.rename(id: id, newName: proposed) ? "renamed" : "missing"
                    } catch let conflict as CollectionRules.NameConflict {
                        actual = "conflict:\(conflict.name)"
                    } catch {
                        actual = "unexpected:\(error)"
                    }
                case 2:
                    label = "delete \(id)"
                    state.ref.deleteGroup(id: id)
                    state.new.delete(id: id)
                    expected = ""
                    actual = ""
                case 3:
                    // Mostly a permutation of the user collections, as the
                    // list screen sends it; sometimes an arbitrary list.
                    var order: [String]
                    if rng.chance(3, in: 4) {
                        order = state.ref.groups.filter { !$0.isDefault }.map(\.id)
                        if order.count > 1 {
                            for index in stride(from: order.count - 1, to: 0, by: -1) {
                                order.swapAt(index, rng.below(index + 1))
                            }
                        }
                    } else {
                        order = Self.ids(&rng, from: Self.collectionIDs + ["missing"], upTo: 6)
                    }
                    label = "reorder \(order)"
                    state.ref.reorderUserGroups(newOrder: order)
                    state.new.reorder(userOrder: order)
                    expected = ""
                    actual = ""
                case 4, 5:
                    let member = rng.pick(Self.memberIDs)
                    label = "add \(member) to \(id)"
                    expected = "\(state.ref.addMember(groupId: id, memberId: member))"
                    actual = "\(state.new.addMember(collectionID: id, member: member))"
                case 6:
                    let member = rng.pick(Self.memberIDs)
                    label = "remove \(member) from \(id)"
                    expected = "\(state.ref.removeMember(groupId: id, memberId: member))"
                    actual = "\(state.new.removeMember(collectionID: id, member: member))"
                default:
                    let order = Self.ids(&rng, from: Self.memberIDs, upTo: 5)
                    label = "reorder members of \(id) to \(order)"
                    expected = "\(state.ref.reorderMembers(groupId: id, newOrder: order))"
                    actual = "\(state.new.reorderMembers(collectionID: id, newOrder: order))"
                }

                #expect(actual == expected, "round \(round) step \(step): \(label)")
                #expect(Self.snapshot(state.new) == Self.snapshot(state.ref),
                        "round \(round) step \(step): \(label)")
                steps += 1
            }
        }
        #expect(steps == 3600)
    }
}
