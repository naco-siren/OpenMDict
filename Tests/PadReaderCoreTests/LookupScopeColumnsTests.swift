import Testing
import Foundation
@testable import PadReaderCore

// MARK: - Reference implementation

/// Transcriptions of the code the `LookupScope` extension replaces. The
/// bodies are verbatim; only the enclosing declarations differ (free
/// functions here, an initialiser and a private static method there).
private enum Reference {

    /// `Apps/iOS/OpenMDict-iOS/OpenMDict-iOS/Services/LookupHistoryService.swift`
    /// lines 85-93, the body of `LookupScope.init?(contextDictId:contextGroupId:)`
    /// (extension at 82-94). `self = …` becomes `return …`. The file is also
    /// compiled into the Action Extension target.
    static func scope(contextDictId: String?, contextGroupId: String?) -> LookupScope? {
        if let contextDictId {                                     // 86
            return .source(contextDictId)                          // 87
        } else if let contextGroupId {                             // 88
            return .collection(contextGroupId)                     // 89
        } else {                                                   // 90
            return nil                                             // 91
        }                                                          // 92
    }

    /// `Sources/PadReaderData/History/LookupHistoryStore.swift` lines
    /// 653-659, `private nonisolated static func columns(for:)`, called from
    /// `record(_:scope:at:)` at line 197.
    static func columns(for scope: LookupScope?) -> (String?, String?) {
        switch scope {                                             // 654
        case .source(let id): return (id, nil)                     // 655
        case .collection(let id): return (nil, id)                 // 656
        case nil: return (nil, nil)                                // 657
        }
    }

    /// `Sources/PadReaderData/History/LookupHistoryStore.swift` lines
    /// 131-135, `Cached.scope`: how the store reads its own two columns
    /// back. This is a DIFFERENT rule (an empty column counts as absent)
    /// and must not be routed through `LookupScope(sourceID:collectionID:)`.
    /// It is transcribed only so the difference stays on record.
    static func storedScope(scopeSourceID: String?, scopeCollectionID: String?) -> LookupScope? {
        if let id = scopeSourceID, !id.isEmpty { return .source(id) }           // 132
        if let id = scopeCollectionID, !id.isEmpty { return .collection(id) }   // 133
        return nil                                                              // 134
    }
}

// MARK: - Deterministic generator

/// Linear congruential generator (Knuth's MMIX constants), fixed seed.
private struct Generator {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state >> 33
    }

    /// A value in `0..<bound`; `bound` must be positive.
    mutating func below(_ bound: Int) -> Int {
        Int(next() % UInt64(bound))
    }

    mutating func pick<T>(_ values: [T]) -> T {
        values[below(values.count)]
    }

    /// `nil` about a third of the time, otherwise a short id that may be
    /// empty, may be the app's default-collection id and may hold
    /// non-ASCII text.
    mutating func optionalID() -> String? {
        if below(3) == 0 { return nil }
        if below(4) == 0 { return pick(["", "all", " ", "a"]) }
        let alphabet: [Character] = ["a", "b", "G", "0", "-", " ", "é", "語", "\u{301}"]
        var id = ""
        let length = below(5)
        for _ in 0..<length { id.append(pick(alphabet)) }
        return id
    }
}

// MARK: - Tests

@Suite
struct LookupScopeColumnsTests {

    /// The ids tried: absent, empty, ordinary, and the id the
    /// app gives its default collection (nothing special in the framework).
    private static let optionalIDs: [String?] = [nil, "", "a", "all"]

    private static var scopes: [LookupScope?] {
        var all: [LookupScope?] = [nil]
        for id in ["", "a", "all"] {
            all.append(.source(id))
            all.append(.collection(id))
        }
        return all
    }

    // MARK: Differential — pair of ids to scope

    @Test("Every pair of the listed ids gives the scope the original initialiser gave")
    func initialiserMatchesOriginalExhaustively() {
        var sourceBranch = 0, collectionBranch = 0, nilBranch = 0, bothPresent = 0

        for sourceID in Self.optionalIDs {
            for collectionID in Self.optionalIDs {
                let expected = Reference.scope(contextDictId: sourceID, contextGroupId: collectionID)
                let actual = LookupScope(sourceID: sourceID, collectionID: collectionID)
                #expect(actual == expected,
                        "(\(String(describing: sourceID)), \(String(describing: collectionID)))")

                if sourceID != nil && collectionID != nil { bothPresent += 1 }
                switch expected {
                case .source: sourceBranch += 1
                case .collection: collectionBranch += 1
                case nil: nilBranch += 1
                }
            }
        }

        #expect(sourceBranch == 12)
        #expect(collectionBranch == 3)
        #expect(nilBranch == 1)
        #expect(bothPresent == 9)
    }

    @Test("Generated pairs of ids give the scope the original initialiser gave")
    func initialiserMatchesOriginalOnGeneratedIDs() {
        var generator = Generator(seed: 0x5C0_9E)
        var sourceBranch = 0, collectionBranch = 0, nilBranch = 0
        var bothPresent = 0, emptySource = 0, emptyCollection = 0

        for _ in 0..<4000 {
            let sourceID = generator.optionalID()
            let collectionID = generator.optionalID()

            let expected = Reference.scope(contextDictId: sourceID, contextGroupId: collectionID)
            let actual = LookupScope(sourceID: sourceID, collectionID: collectionID)
            #expect(actual == expected,
                    "(\(String(describing: sourceID)), \(String(describing: collectionID)))")

            if sourceID != nil && collectionID != nil { bothPresent += 1 }
            switch expected {
            case .source(let id):
                sourceBranch += 1
                if id.isEmpty { emptySource += 1 }
            case .collection(let id):
                collectionBranch += 1
                if id.isEmpty { emptyCollection += 1 }
            case nil:
                nilBranch += 1
            }
        }

        #expect(sourceBranch > 0)
        #expect(collectionBranch > 0)
        #expect(nilBranch > 0)
        #expect(bothPresent > 0)
        #expect(emptySource > 0)
        #expect(emptyCollection > 0)
    }

    // MARK: Differential — scope to pair of ids

    @Test("The two accessors give the columns the store computed")
    func accessorsMatchOriginalColumns() {
        var generator = Generator(seed: 0xC01_0115)
        var candidates = Self.scopes
        for _ in 0..<2000 {
            let id = generator.optionalID() ?? ""
            switch generator.below(3) {
            case 0: candidates.append(.source(id))
            case 1: candidates.append(.collection(id))
            default: candidates.append(nil)
            }
        }

        var sourceBranch = 0, collectionBranch = 0, nilBranch = 0, emptyID = 0

        for scope in candidates {
            let expected = Reference.columns(for: scope)
            let actual = (scope?.sourceID, scope?.collectionID)
            #expect(actual.0 == expected.0, "\(String(describing: scope))")
            #expect(actual.1 == expected.1, "\(String(describing: scope))")

            switch scope {
            case .source(let id):
                sourceBranch += 1
                if id.isEmpty { emptyID += 1 }
            case .collection(let id):
                collectionBranch += 1
                if id.isEmpty { emptyID += 1 }
            case nil:
                nilBranch += 1
            }
        }

        #expect(sourceBranch > 0)
        #expect(collectionBranch > 0)
        #expect(nilBranch > 0)
        #expect(emptyID > 0)
    }

    // MARK: Round trip

    @Test("A scope survives the trip through its two ids")
    func roundTrip() {
        var generator = Generator(seed: 0x7121_9)
        var candidates = Self.scopes
        for _ in 0..<500 {
            let id = generator.optionalID() ?? ""
            candidates.append(generator.below(2) == 0 ? .source(id) : .collection(id))
        }

        var checked = 0
        for scope in candidates {
            let rebuilt = LookupScope(sourceID: scope?.sourceID, collectionID: scope?.collectionID)
            #expect(rebuilt == scope, "\(String(describing: scope))")
            checked += 1
        }
        #expect(checked == candidates.count)
        #expect(checked > 7)
    }

    @Test("A scope never reports both ids")
    func atMostOneID() {
        for scope in Self.scopes {
            guard let scope else { continue }
            #expect((scope.sourceID == nil) != (scope.collectionID == nil), "\(scope)")
        }
    }

    // MARK: Hand-written edges

    @Test("The source id wins when both ids are present")
    func sourceWins() {
        #expect(LookupScope(sourceID: "s", collectionID: "c") == .source("s"))
        #expect(LookupScope(sourceID: "s", collectionID: "") == .source("s"))
    }

    @Test("One id alone selects its own case")
    func singleID() {
        #expect(LookupScope(sourceID: "s", collectionID: nil) == .source("s"))
        #expect(LookupScope(sourceID: nil, collectionID: "c") == .collection("c"))
    }

    @Test("No id at all is no scope")
    func bothNil() {
        #expect(LookupScope(sourceID: nil, collectionID: nil) == nil)
    }

    @Test("An empty string is kept as an ordinary id")
    func emptyStringIsAnID() {
        #expect(LookupScope(sourceID: "", collectionID: nil) == .source(""))
        #expect(LookupScope(sourceID: nil, collectionID: "") == .collection(""))
        #expect(LookupScope(sourceID: "", collectionID: "") == .source(""))
        #expect(LookupScope.source("").sourceID == "")
        #expect(LookupScope.collection("").collectionID == "")
    }

    @Test("No id has a special meaning")
    func noSpecialID() {
        #expect(LookupScope(sourceID: nil, collectionID: "all") == .collection("all"))
        #expect(LookupScope(sourceID: "all", collectionID: nil) == .source("all"))
        #expect(LookupScope.collection("all").collectionID == "all")
        #expect(LookupScope.collection("all").sourceID == nil)
    }

    @Test("Accessors return the id of their own case only")
    func accessors() {
        #expect(LookupScope.source("s").sourceID == "s")
        #expect(LookupScope.source("s").collectionID == nil)
        #expect(LookupScope.collection("c").sourceID == nil)
        #expect(LookupScope.collection("c").collectionID == "c")
    }

    /// The store reads its own columns back with a stricter rule
    /// (`LookupHistoryStore.swift` 131-135): an empty column is absent.
    /// The initialiser deliberately does not do that — it mirrors the app
    /// initialiser — so the two disagree on exactly the pairs below. Anyone
    /// tempted to route the store's read-back through the initialiser would
    /// turn empty stored columns into `.source("")`.
    @Test("Reading stored columns back is a different rule: empty source id")
    func divergesFromStoredReadBack() {
        #expect(LookupScope(sourceID: "", collectionID: "g") == .source(""))
        #expect(Reference.storedScope(scopeSourceID: "", scopeCollectionID: "g") == .collection("g"))

        #expect(LookupScope(sourceID: "", collectionID: nil) == .source(""))
        #expect(Reference.storedScope(scopeSourceID: "", scopeCollectionID: nil) == nil)

        #expect(LookupScope(sourceID: nil, collectionID: "") == .collection(""))
        #expect(Reference.storedScope(scopeSourceID: nil, scopeCollectionID: "") == nil)
    }

    @Test("The two rules agree whenever no id is empty")
    func agreesWithStoredReadBackOnNonEmptyIDs() {
        let ids: [String?] = [nil, "a", "all"]
        var compared = 0
        for sourceID in ids {
            for collectionID in ids {
                #expect(LookupScope(sourceID: sourceID, collectionID: collectionID)
                        == Reference.storedScope(scopeSourceID: sourceID, scopeCollectionID: collectionID))
                compared += 1
            }
        }
        #expect(compared == 9)
    }
}
