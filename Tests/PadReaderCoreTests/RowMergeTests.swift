import Testing
import Foundation
@testable import PadReaderCore

/// A stand-in for the app's result row
/// (`Apps/iOS/OpenMDict-iOS/OpenMDict-iOS/Data/ViewModels/WordDisplayItem.swift`
/// lines 13-22): the same four stored fields, the same derived id, and
/// equality synthesized over all four.
///
///     word        ← word      (line 14)
///     sourceID    ← dictId    (line 15)
///     sourceTitle ← dictName  (line 16)
///     tag         ← fallback  (line 19; optional, nil for a direct row)
private struct RowMergeRow: Identifiable, Hashable, Sendable, CustomStringConvertible {
    let word: String
    let sourceID: String
    let sourceTitle: String
    var tag: Int? = nil

    // Line 21: `var id: String { "\(dictId):\(word)" }`.
    var id: String { "\(sourceID):\(word)" }

    init(_ word: String, _ sourceID: String = "a", title: String = "A", tag: Int? = nil) {
        self.word = word
        self.sourceID = sourceID
        self.sourceTitle = title
        self.tag = tag
    }

    var description: String {
        "\(id)[\(sourceTitle)\(tag.map { ",\($0)" } ?? "")]"
    }
}

// MARK: - Reference implementation

/// A transcription of the app code this type replaces:
/// `Apps/iOS/OpenMDict-iOS/OpenMDict-iOS/Services/Sessions/SpellingLookupSession.swift`
/// lines 138-144 (`publishRelatedRows`), with the session reduced to the
/// three properties that function touches. The property names are the
/// session's own. `emissions` counts assignments to the published
/// property, which is what its observers see.
private struct RowMergeReference {
    var relatedForms: [RowMergeRow] = []
    var fallbackResults: [RowMergeRow] = []
    /// Original: `@Published private(set) var lemmaResults`.
    var lemmaResults: [RowMergeRow] = [] {
        didSet { emissions += 1 }
    }
    var emissions = 0

    mutating func publishRelatedRows() {                                             // 138
        let shown = Set(relatedForms.map(\.id))                                      // 139
        let rows = relatedForms + fallbackResults.filter { !shown.contains($0.id) }  // 140
        if rows != lemmaResults {                                                    // 141
            lemmaResults = rows                                                      // 142
        }                                                                            // 143
    }                                                                                // 144

    /// Lines 139-140 alone, on a fresh session: after one publish the
    /// published property holds exactly `rows`, whether or not line 142 ran.
    static func rows(primary: [RowMergeRow], secondary: [RowMergeRow]) -> [RowMergeRow] {
        var session = RowMergeReference()
        session.relatedForms = primary
        session.fallbackResults = secondary
        session.publishRelatedRows()
        return session.lemmaResults
    }
}

/// The same session with lines 139-140 replaced by the framework call, as
/// the app writes it. Lines 141-143 stay as they are.
private struct RowMergeRewired {
    var relatedForms: [RowMergeRow] = []
    var fallbackResults: [RowMergeRow] = []
    var lemmaResults: [RowMergeRow] = [] {
        didSet { emissions += 1 }
    }
    var emissions = 0

    mutating func publishRelatedRows() {
        let rows = RowMerge.appending(fallbackResults, to: relatedForms, id: { $0.id })
        if rows != lemmaResults {
            lemmaResults = rows
        }
    }
}

// MARK: - Deterministic generator

/// Linear congruential generator (Knuth's MMIX constants), fixed seed.
private struct RowMergeGenerator {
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

    /// A row from a pool small enough that ids collide often: five words
    /// (two of them differing only in case) in two sources, with a title
    /// and a tag that vary independently of the id.
    mutating func row() -> RowMergeRow {
        let word = pick(["run", "Run", "ran", "running", "go"])
        let source = pick(["a", "b"])
        let title = pick(["A", "A", "A", "A2"])
        let tag: Int? = pick([nil, nil, 1, 2])
        return RowMergeRow(word, source, title: title, tag: tag)
    }

    /// Zero to six rows, drawn with replacement; one list in six is empty.
    mutating func rows() -> [RowMergeRow] {
        if below(6) == 0 { return [] }
        let count = below(7)
        var result: [RowMergeRow] = []
        for _ in 0..<count { result.append(row()) }
        return result
    }
}

// MARK: - Tests

@Suite("Row merge")
struct RowMergeTests {

    private static func merge(_ secondary: [RowMergeRow], to primary: [RowMergeRow]) -> [RowMergeRow] {
        RowMerge.appending(secondary, to: primary, id: { $0.id })
    }

    // MARK: Edges

    @Test("Two empty lists give an empty list")
    func bothEmpty() {
        #expect(Self.merge([], to: []).isEmpty)
    }

    @Test("An empty secondary list gives the primary list as is")
    func emptySecondary() {
        let primary = [RowMergeRow("b"), RowMergeRow("a"), RowMergeRow("b")]
        #expect(Self.merge([], to: primary) == primary)
    }

    @Test("An empty primary list gives the secondary list as is, repeats included")
    func emptyPrimary() {
        let secondary = [RowMergeRow("b", tag: 1), RowMergeRow("a", tag: 1), RowMergeRow("b", tag: 2)]
        #expect(Self.merge(secondary, to: []) == secondary)
    }

    @Test("Primary rows come first; both lists keep their order")
    func order() {
        let primary = [RowMergeRow("m"), RowMergeRow("c")]
        let secondary = [RowMergeRow("z", tag: 1), RowMergeRow("a", tag: 1), RowMergeRow("k", tag: 1)]
        #expect(Self.merge(secondary, to: primary).map(\.word) == ["m", "c", "z", "a", "k"])
    }

    @Test("A secondary row whose id is in the primary list is dropped; the others stay in place")
    func dropsShown() {
        let primary = [RowMergeRow("run"), RowMergeRow("ran")]
        let secondary = [RowMergeRow("go", tag: 1), RowMergeRow("run", tag: 1), RowMergeRow("gone", tag: 1)]
        #expect(Self.merge(secondary, to: primary).map(\.word) == ["run", "ran", "go", "gone"])
    }

    @Test("A row is dropped on its id alone: the primary row stays, with its own title and tag")
    func dropsOnIdNotOnEquality() {
        let shown = RowMergeRow("run", "a", title: "A", tag: nil)
        let other = RowMergeRow("run", "a", title: "Renamed", tag: 2)
        #expect(shown != other)
        #expect(shown.id == other.id)
        #expect(Self.merge([other], to: [shown]) == [shown])
    }

    @Test("Every secondary row with a shown id is dropped, not only the first")
    func dropsEveryRepeat() {
        let primary = [RowMergeRow("run")]
        let secondary = [RowMergeRow("run", tag: 1), RowMergeRow("go", tag: 1), RowMergeRow("run", tag: 2)]
        #expect(Self.merge(secondary, to: primary).map(\.word) == ["run", "go"])
    }

    @Test("Rows that repeat an id inside the primary list are all kept")
    func keepsPrimaryRepeats() {
        let primary = [RowMergeRow("run", tag: 1), RowMergeRow("go"), RowMergeRow("run", tag: 2), RowMergeRow("run", tag: 1)]
        #expect(Self.merge([RowMergeRow("run")], to: primary) == primary)
    }

    @Test("Secondary rows are not compared with each other: a repeated id the primary list lacks survives every time")
    func keepsSecondaryRepeats() {
        let primary = [RowMergeRow("go")]
        let secondary = [RowMergeRow("run", tag: 1), RowMergeRow("run", tag: 1), RowMergeRow("run", tag: 2)]
        #expect(Self.merge(secondary, to: primary) == primary + secondary)
    }

    @Test("Ids that differ only in letter case are different rows")
    func caseIsNotFolded() {
        let primary = [RowMergeRow("run")]
        let secondary = [RowMergeRow("Run", tag: 1), RowMergeRow("RUN", tag: 1)]
        #expect(Self.merge(secondary, to: primary).map(\.word) == ["run", "Run", "RUN"])
    }

    @Test("The same word in another source is a different row")
    func sameWordOtherSource() {
        let primary = [RowMergeRow("run", "a")]
        let secondary = [RowMergeRow("run", "b", tag: 1), RowMergeRow("run", "a", tag: 1)]
        #expect(Self.merge(secondary, to: primary) == [RowMergeRow("run", "a"), RowMergeRow("run", "b", tag: 1)])
    }

    @Test("The id is the caller's: a coarser key merges more, a finer key merges less")
    func callerChoosesTheKey() {
        let primary = [RowMergeRow("run", "a")]
        let secondary = [RowMergeRow("Run", "a", tag: 1), RowMergeRow("run", "b", tag: 1), RowMergeRow("run", "a", tag: 1)]

        let byId = RowMerge.appending(secondary, to: primary, id: { $0.id })
        #expect(byId.map(\.id) == ["a:run", "a:Run", "b:run"])

        let byFoldedWord = RowMerge.appending(secondary, to: primary, id: { $0.word.lowercased() })
        #expect(byFoldedWord == primary)

        let byWholeRow = RowMerge.appending(secondary, to: primary, id: { $0 })
        #expect(byWholeRow == primary + secondary)
    }

    @Test("The row and id types are free, and a key path serves as the id")
    func genericTypes() {
        #expect(RowMerge.appending([3, 1, 4, 1, 5], to: [1, 2], id: { $0 }) == [1, 2, 3, 4, 5])
        #expect(RowMerge.appending(["bb", "c", "dddd"], to: ["a", "zz"], id: \.count) == ["a", "zz", "dddd"])

        let primary = [RowMergeRow("run")]
        let secondary = [RowMergeRow("run", tag: 1), RowMergeRow("go", tag: 1)]
        #expect(RowMerge.appending(secondary, to: primary, id: \.id) == Self.merge(secondary, to: primary))
    }

    @Test("The inputs are not changed, and merging again adds nothing")
    func repeatable() {
        let primary = [RowMergeRow("run"), RowMergeRow("go")]
        let secondary = [RowMergeRow("go", tag: 1), RowMergeRow("ran", tag: 1), RowMergeRow("ran", tag: 2)]
        let once = Self.merge(secondary, to: primary)
        #expect(once == Self.merge(secondary, to: primary))
        // Every secondary id is now shown, so a second pass appends nothing.
        #expect(Self.merge(secondary, to: once) == once)
    }

    // MARK: Sensitivity

    @Test("The reference tells the id rule apart from its near misses on a fixed fixture")
    func sensitivity() {
        let primary = [RowMergeRow("run", "a"), RowMergeRow("go", "a")]
        let secondary = [
            RowMergeRow("Run", "a", tag: 1),               // case-only difference: kept
            RowMergeRow("run", "b", tag: 1),               // other source: kept
            RowMergeRow("go", "a", title: "A2", tag: 2),   // same id, other fields: dropped
            RowMergeRow("ran", "a", tag: 1),               // new: kept
            RowMergeRow("ran", "a", tag: 1),               // repeat of a new id: kept
        ]
        let expected = RowMergeReference.rows(primary: primary, secondary: secondary)
        #expect(expected.map(\.description) == [
            "a:run[A]", "a:go[A]", "a:Run[A,1]", "b:run[A,1]", "a:ran[A,1]", "a:ran[A,1]",
        ])
        #expect(Self.merge(secondary, to: primary) == expected)

        // Keyed on the lowercased word: loses the case-only and the
        // other-source row.
        let shownFolded = Set(primary.map { $0.word.lowercased() })
        let folded = primary + secondary.filter { !shownFolded.contains($0.word.lowercased()) }
        #expect(folded != expected)
        #expect(folded.count == 4)

        // Keyed on the whole row: keeps the row that only shares its id.
        let shownRows = Set(primary)
        let byEquality = primary + secondary.filter { !shownRows.contains($0) }
        #expect(byEquality != expected)
        #expect(byEquality.count == 7)

        // Secondary also made unique in itself: loses the repeat.
        var seen = Set(primary.map(\.id))
        var unique = primary
        for row in secondary where !seen.contains(row.id) {
            seen.insert(row.id)
            unique.append(row)
        }
        #expect(unique != expected)
        #expect(unique.count == 5)
    }

    // MARK: Differential

    @Test("Matches a transcription of the original merge on generated lists")
    func differential() {
        var generator = RowMergeGenerator(seed: 0x5EED_0A0E)

        var secondaryDropped = 0
        var droppedWithOtherFields = 0
        var primaryRepeatKept = 0
        var secondaryRepeatKept = 0
        var caseOnlyKept = 0
        var otherSourceKept = 0
        var emptyPrimary = 0
        var emptySecondary = 0
        var bothEmpty = 0
        var nothingDropped = 0

        for round in 0..<500 {
            let primary = generator.rows()
            let secondary = generator.rows()

            let expected = RowMergeReference.rows(primary: primary, secondary: secondary)
            let actual = RowMerge.appending(secondary, to: primary, id: { $0.id })
            #expect(actual == expected, "round \(round): primary \(primary), secondary \(secondary)")

            // Coverage, measured on the reference's answer.
            let kept = Array(expected.dropFirst(primary.count))
            let primaryIds = Set(primary.map(\.id))
            if kept.count < secondary.count { secondaryDropped += 1 } else { nothingDropped += 1 }
            if secondary.contains(where: { row in
                primaryIds.contains(row.id) && !primary.contains(row)
            }) { droppedWithOtherFields += 1 }
            if primaryIds.count < primary.count { primaryRepeatKept += 1 }
            if Set(kept.map(\.id)).count < kept.count { secondaryRepeatKept += 1 }
            let foldedPrimaryIds = Set(primary.map { $0.id.lowercased() })
            if kept.contains(where: { foldedPrimaryIds.contains($0.id.lowercased()) }) { caseOnlyKept += 1 }
            let primaryWords = Set(primary.map(\.word))
            if kept.contains(where: { primaryWords.contains($0.word) }) { otherSourceKept += 1 }
            if primary.isEmpty && !secondary.isEmpty { emptyPrimary += 1 }
            if secondary.isEmpty && !primary.isEmpty { emptySecondary += 1 }
            if primary.isEmpty && secondary.isEmpty { bothEmpty += 1 }
        }

        #expect(secondaryDropped > 0)
        #expect(droppedWithOtherFields > 0)
        #expect(primaryRepeatKept > 0)
        #expect(secondaryRepeatKept > 0)
        #expect(caseOnlyKept > 0)
        #expect(otherSourceKept > 0)
        #expect(emptyPrimary > 0)
        #expect(emptySecondary > 0)
        #expect(bothEmpty > 0)
        #expect(nothingDropped > 0)
    }

    @Test("Behind the caller's change guard, publishes the same values the same number of times as the original")
    func differentialWithChangeGuard() {
        var generator = RowMergeGenerator(seed: 0x5EED_60A2)
        var reference = RowMergeReference()
        var rewired = RowMergeRewired()

        var published = 0
        var suppressedUnchangedInputs = 0
        var suppressedChangedInputs = 0

        for step in 0..<600 {
            let oldPrimary = reference.relatedForms
            let oldSecondary = reference.fallbackResults
            var primary = oldPrimary
            var secondary = oldSecondary

            switch generator.below(6) {
            case 0:
                primary = generator.rows()
            case 1:
                secondary = generator.rows()
            case 2:
                primary = generator.rows()
                secondary = generator.rows()
            case 3:
                // A secondary row that is already shown: the inputs change,
                // the merged rows do not.
                if !primary.isEmpty {
                    var copy = generator.pick(primary)
                    copy.tag = 2
                    secondary.insert(copy, at: generator.below(secondary.count + 1))
                }
            case 4:
                // A row moves from the secondary list's head to the primary
                // list's tail.
                if !secondary.isEmpty {
                    primary.append(secondary.removeFirst())
                }
            default:
                break   // Published again with nothing changed.
            }

            let before = reference.emissions

            reference.relatedForms = primary
            reference.fallbackResults = secondary
            reference.publishRelatedRows()

            rewired.relatedForms = primary
            rewired.fallbackResults = secondary
            rewired.publishRelatedRows()

            #expect(rewired.lemmaResults == reference.lemmaResults,
                    "step \(step): primary \(primary), secondary \(secondary)")
            #expect(rewired.emissions == reference.emissions, "step \(step)")

            let inputsChanged = primary != oldPrimary || secondary != oldSecondary
            if reference.emissions > before {
                published += 1
            } else if inputsChanged {
                suppressedChangedInputs += 1
            } else {
                suppressedUnchangedInputs += 1
            }
        }

        #expect(published > 0)
        #expect(suppressedUnchangedInputs > 0)
        #expect(suppressedChangedInputs > 0)
        #expect(published + suppressedUnchangedInputs + suppressedChangedInputs == 600)
        #expect(rewired.emissions == published)
    }
}
