import Testing
import Foundation
@testable import PadReaderCore

// MARK: - The original, transcribed

/// `cycleContext(direction:)` of the first app's
/// `Apps/iOS/OpenMDict-iOS/OpenMDict-iOS/Screens/MainSplitViewController.swift`,
/// lines 1288-1316 as of commit 185c0fde, copied with its line numbers
/// at that commit.
///
/// What differs from the app:
///
/// - `DictionaryService.shared.groups` and `.defaultGroup` are stored
///   values, and a group and its members are structs with the `id` the
///   code compares and a `serial` that tells two elements with one id
///   apart.
/// - `select(group:)` and `select(dictionary:)` record the serial of what
///   they are given instead of showing it.
/// - Line 1289, `exitToLookupModeIfNeeded()`, is left out: it runs before
///   anything is decided.
private struct Reference {
    struct Member { var id: String; var serial: Int }
    struct Group { var id: String; var serial: Int; var items: [Member] }

    var groups: [Group]
    var defaultGroup: Group?
    var currentGroup: Group?
    var currentDict: Member?
    var selected: [String] = []

    mutating func select(group: Group) { selected.append("group \(group.serial)") }
    mutating func select(dictionary: Member) { selected.append("member \(dictionary.serial)") }

    mutating func cycleContext(direction: Int) {
        let groups = self.groups                                               // 1290
        guard !groups.isEmpty else { return }                                  // 1291

        if let currentGroup {                                                  // 1293
            guard let idx = groups.firstIndex(where: { $0.id == currentGroup.id }) else {   // 1295
                if let dg = defaultGroup { select(group: dg) }                 // 1296
                return
            }
            select(group: groups[(idx + direction + groups.count) % groups.count])          // 1299

        } else if let currentDict {                                            // 1301
            let containingGroup = groups.first { $0.items.contains { $0.id == currentDict.id } }   // 1303
            guard let containingGroup,                                         // 1304
                  let idx = containingGroup.items.firstIndex(where: { $0.id == currentDict.id }) else {   // 1305
                if let dg = defaultGroup { select(group: dg) }                 // 1306
                return
            }
            let items = containingGroup.items                                  // 1309
            select(dictionary: items[(idx + direction + items.count) % items.count])        // 1310

        } else {
            if let dg = defaultGroup { select(group: dg) }                     // 1314
        }
    }
}

// MARK: - Tests

@Suite
struct ScopeCycleTests {

    typealias Step = ScopeCycle.Step

    static let bothDirections: [ScopeCycle.Direction] = [.previous, .next]

    static func collection(_ id: String, _ sourceIDs: [String]) -> SourceCollection {
        SourceCollection(id: id, name: "", sourceIDs: sourceIDs)
    }

    static func to(collection index: Int) -> Step {
        Step(kind: .collection, collectionIndex: index, sourceIndex: 0)
    }

    static func to(source index: Int, in collectionIndex: Int) -> Step {
        Step(kind: .source, collectionIndex: collectionIndex, sourceIndex: index)
    }

    static let stay = Step(kind: .stay, collectionIndex: 0, sourceIndex: 0)
    static let fallBack = Step(kind: .fallback, collectionIndex: 0, sourceIndex: 0)

    /// Four collections: one of three members, one of one, an empty one,
    /// and one that shares a member with the first.
    static let shelves = [
        collection("all", ["a", "b", "c"]),
        collection("one", ["d"]),
        collection("empty", []),
        collection("mixed", ["b", "e"]),
    ]

    @Test("From a collection the step leads to its neighbour in the list and wraps at both ends", arguments: [
        // current, previous, next
        ("all", to(collection: 3), to(collection: 1)),
        ("one", to(collection: 0), to(collection: 2)),
        ("empty", to(collection: 1), to(collection: 3)),
        ("mixed", to(collection: 2), to(collection: 0)),
        ("gone", fallBack, fallBack),
        ("", fallBack, fallBack),
        // Ids are compared exactly.
        ("ALL", fallBack, fallBack),
        (" all", fallBack, fallBack),
    ])
    func fromCollection(id: String, previous: Step, next: Step) {
        #expect(ScopeCycle.step(from: .collection(id), .previous, in: Self.shelves) == previous)
        #expect(ScopeCycle.step(from: .collection(id), .next, in: Self.shelves) == next)
    }

    @Test("From a source the step leads to its neighbour in the first collection that has it and wraps at both ends", arguments: [
        // current, previous, next
        ("a", to(source: 2, in: 0), to(source: 1, in: 0)),
        ("b", to(source: 0, in: 0), to(source: 2, in: 0)),
        ("c", to(source: 1, in: 0), to(source: 0, in: 0)),
        // The only member of its collection leads back to itself.
        ("d", to(source: 0, in: 1), to(source: 0, in: 1)),
        ("e", to(source: 0, in: 3), to(source: 0, in: 3)),
        ("gone", fallBack, fallBack),
        // A collection's id is no source.
        ("all", fallBack, fallBack),
        // Ids are compared exactly.
        ("A", fallBack, fallBack),
    ])
    func fromSource(id: String, previous: Step, next: Step) {
        #expect(ScopeCycle.step(from: .source(id), .previous, in: Self.shelves) == previous)
        #expect(ScopeCycle.step(from: .source(id), .next, in: Self.shelves) == next)
    }

    @Test("Without a scope the step falls back")
    func noScope() {
        #expect(ScopeCycle.step(from: nil, .previous, in: Self.shelves) == Self.fallBack)
        #expect(ScopeCycle.step(from: nil, .next, in: Self.shelves) == Self.fallBack)
    }

    @Test("Without collections the step leads nowhere, whatever the scope", arguments: [
        LookupScope?.none, .collection("all"), .source("a"),
    ])
    func noCollections(current: LookupScope?) {
        for direction in Self.bothDirections {
            #expect(ScopeCycle.step(from: current, direction, in: []) == Self.stay)
        }
    }

    @Test("A single collection leads back to itself")
    func singleCollection() {
        let only = [Self.collection("all", ["a"])]
        for direction in Self.bothDirections {
            #expect(ScopeCycle.step(from: .collection("all"), direction, in: only) == Self.to(collection: 0))
            #expect(ScopeCycle.step(from: .source("a"), direction, in: only) == Self.to(source: 0, in: 0))
        }
    }

    @Test("Two collections swap in either direction")
    func twoCollections() {
        let two = [Self.collection("all", ["a", "b"]), Self.collection("one", ["b"])]
        for direction in Self.bothDirections {
            #expect(ScopeCycle.step(from: .collection("all"), direction, in: two) == Self.to(collection: 1))
            #expect(ScopeCycle.step(from: .collection("one"), direction, in: two) == Self.to(collection: 0))
            #expect(ScopeCycle.step(from: .source("a"), direction, in: two) == Self.to(source: 1, in: 0))
            #expect(ScopeCycle.step(from: .source("b"), direction, in: two) == Self.to(source: 0, in: 0))
        }
    }

    @Test("An id that occurs twice counts at its first place")
    func repeatedIDs() {
        let repeated = [
            Self.collection("x", ["a", "b", "a", "c"]),
            Self.collection("y", []),
            Self.collection("x", ["c"]),
        ]
        #expect(ScopeCycle.step(from: .collection("x"), .next, in: repeated) == Self.to(collection: 1))
        #expect(ScopeCycle.step(from: .collection("x"), .previous, in: repeated) == Self.to(collection: 2))
        #expect(ScopeCycle.step(from: .source("a"), .next, in: repeated) == Self.to(source: 1, in: 0))
        #expect(ScopeCycle.step(from: .source("a"), .previous, in: repeated) == Self.to(source: 3, in: 0))
        #expect(ScopeCycle.step(from: .source("c"), .next, in: repeated) == Self.to(source: 0, in: 0))
    }

    /// The shell passes its collections whole. A default collection,
    /// names that are other collections' or sources' ids, and dates lead
    /// to the same steps as the bare `shelves`.
    @Test("Only ids and members are read: a default collection, names and dates change nothing")
    func onlyIDsAndMembersAreRead() {
        let dressed = [
            SourceCollection(
                id: "all", name: "one", isDefault: true, sourceIDs: ["a", "b", "c"],
                createdAt: Date(timeIntervalSince1970: 1), modifiedAt: Date(timeIntervalSince1970: 2)),
            SourceCollection(id: "one", name: "gone", isDefault: false, sourceIDs: ["d"]),
            SourceCollection(id: "empty", name: "a", isDefault: true, sourceIDs: []),
            SourceCollection(id: "mixed", name: "all", isDefault: false, sourceIDs: ["b", "e"]),
        ]
        let scopes: [LookupScope?] = [nil]
            + ["all", "one", "empty", "mixed", "gone", ""].map { .collection($0) }
            + ["a", "b", "c", "d", "e", "gone", "all"].map { .source($0) }
        for scope in scopes {
            for direction in Self.bothDirections {
                #expect(
                    ScopeCycle.step(from: scope, direction, in: dressed)
                        == ScopeCycle.step(from: scope, direction, in: Self.shelves),
                    "\(String(describing: scope)) \(direction)")
            }
        }
    }

    // MARK: - Against the original

    /// Every library of up to two collections over the ids `x`, `y`, each
    /// with any list of up to three members over `a`, `b`, `c`, and every
    /// library of three collections with at most one member each. Ids may
    /// repeat, in the list and inside a collection.
    private static func libraries() -> [[Reference.Group]] {
        let anyMembers = sequences(of: ["a", "b", "c"], upTo: 3)
        let fewMembers = sequences(of: ["a", "b", "c"], upTo: 1)
        var serial = 0
        var result: [[Reference.Group]] = []
        for ids in sequences(of: ["x", "y"], upTo: 3) {
            var libraries: [[Reference.Group]] = [[]]
            for id in ids {
                libraries = libraries.flatMap { head in
                    (ids.count < 3 ? anyMembers : fewMembers).map { memberIDs in
                        let members = memberIDs.map { memberID -> Reference.Member in
                            serial += 1
                            return Reference.Member(id: memberID, serial: serial)
                        }
                        serial += 1
                        return head + [Reference.Group(id: id, serial: serial, items: members)]
                    }
                }
            }
            result += libraries
        }
        return result
    }

    private static func sequences(of ids: [String], upTo length: Int) -> [[String]] {
        var result: [[String]] = [[]]
        var last: [[String]] = [[]]
        for _ in 0..<length {
            last = last.flatMap { head in ids.map { head + [$0] } }
            result += last
        }
        return result
    }

    @Test("The step selects what the original selected, for every small library, scope and direction")
    func matchesOriginal() {
        var compared = 0
        var kinds: [Step.Kind] = []
        for groups in Self.libraries() {
            // As the shell lists them: the first collection is the
            // default one, and each has a name (here an id of the list).
            let collections = groups.enumerated().map { index, group in
                SourceCollection(
                    id: group.id, name: groups[(index + 1) % groups.count].id, isDefault: index == 0,
                    sourceIDs: group.items.map(\.id))
            }
            let defaults: [Reference.Group?] = [nil, groups.first, Reference.Group(id: "z", serial: -1, items: [])]
            let currentGroups: [Reference.Group?] = [nil]
                + ["x", "y", "z"].map { Reference.Group(id: $0, serial: -2, items: []) }
            let currentMembers: [Reference.Member?] = [nil]
                + ["a", "b", "c", "z"].map { Reference.Member(id: $0, serial: -3) }
            for defaultGroup in defaults {
                for currentGroup in currentGroups {
                    for currentMember in currentMembers {
                        for (direction, offset) in [(ScopeCycle.Direction.previous, -1), (.next, 1)] {
                            var original = Reference(
                                groups: groups, defaultGroup: defaultGroup,
                                currentGroup: currentGroup, currentDict: currentMember)
                            original.cycleContext(direction: offset)

                            // The shell's side: the group wins over the member.
                            let current: LookupScope? = currentGroup.map { .collection($0.id) }
                                ?? currentMember.map { .source($0.id) }
                            let step = ScopeCycle.step(from: current, direction, in: collections)
                            var selected: [String] = []
                            switch step.kind {
                            case .stay:
                                break
                            case .collection:
                                selected.append("group \(groups[step.collectionIndex].serial)")
                            case .source:
                                selected.append("member \(groups[step.collectionIndex].items[step.sourceIndex].serial)")
                            case .fallback:
                                if let defaultGroup { selected.append("group \(defaultGroup.serial)") }
                            }
                            compared += 1
                            if !kinds.contains(step.kind) { kinds.append(step.kind) }
                            if selected != original.selected {
                                Issue.record("\(groups) \(String(describing: current)) \(direction): \(selected) vs \(original.selected)")
                                return
                            }
                        }
                    }
                }
            }
        }
        // Every kind of step came up.
        #expect(kinds.count == 4)
        // Libraries: 1 without collections, 2 x 40 of one, 4 x 40 x 40 of
        // two, 8 x 4 x 4 x 4 of three. Each with 3 defaults, 4 current
        // collections, 5 current sources and 2 directions.
        #expect(compared == (1 + 80 + 6400 + 512) * 120)
    }
}
