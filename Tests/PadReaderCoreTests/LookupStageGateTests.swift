import Testing
import Foundation
@testable import PadReaderCore

// MARK: - The original, transcribed

/// The four threshold conditions of the first app's lookup sessions, copied
/// with their line numbers from
/// `Apps/iOS/OpenMDict-iOS/OpenMDict-iOS/Services/Sessions/`.
///
/// What differs from the app, none of it in the conditions themselves:
///
/// - The arrays the app counts (`direct`, `results`, `relatedForms`,
///   `matches`) are `[Void]` here, since only their `count` is read.
/// - `LookupPipelineConfig.resultThreshold` (`LookupPipelineConfig.swift`
///   lines 41-47: 5, 3 or 2 by device tier) and
///   `SemanticLookupSession.spellingFallbackThreshold` (line 254: 8) are
///   stored values, so that other thresholds can be compared too.
/// - `querySubject.value` is the stored `query`.
/// - The bodies behind each condition are reduced to the answer the
///   condition gives; only line 126-128 keeps its body, because the write
///   to `isSearchSettled` is what the condition guards.
///
/// Not transcribed: `SpellingLookupSession.swift` line 422 reads
/// `LookupPipelineConfig.resultThreshold` a fourth time, inside the
/// `@concurrent nonisolated` background function that resolves related
/// forms, to stop its search early. That read is not one of the gate's
/// predicates and is not replaced by the gate.
private struct Reference {
    /// Original: `LookupPipelineConfig.resultThreshold`.
    var resultThreshold: Int
    /// Original: `Self.spellingFallbackThreshold`.
    var spellingFallbackThreshold: Int
    /// Original: `querySubject.value`.
    var query: String
    /// Original: the session's `@Published var isSearchSettled`.
    var isSearchSettled: Bool

    // SpellingLookupSession.swift lines 126-128, inside the sink that
    // receives the rows of the direct search.
    mutating func receiveDirect(_ direct: [Void]) {
        if direct.count >= resultThreshold, self.isSearchSettled == false {   // 126
            self.isSearchSettled = true                                        // 127
        }                                                                      // 128
    }

    // SpellingLookupSession.swift lines 184-185, the head of
    // `evaluateLemmaResolution(for:)`. `true` when the guard passes and the
    // related-form stage runs.
    func evaluateLemmaResolution(for results: [Void]) -> Bool {
        let query = self.query                                                 // 184
        guard results.count < resultThreshold, !query.isEmpty else {           // 185
            return false
        }
        return true
    }

    // SpellingLookupSession.swift lines 282-284, the head of
    // `evaluateSuggestions(for:relatedForms:)`. `true` when the guard
    // passes and suggestions are computed.
    func evaluateSuggestions(for results: [Void], relatedForms: [Void]) -> Bool {
        let query = self.query                                                 // 282
        let totalResults = results.count + relatedForms.count                  // 283
        guard totalResults < resultThreshold, !query.isEmpty else {            // 284
            return false
        }
        return true
    }

    // SemanticLookupSession.swift line 210.
    func needsSpellingFallback(_ matches: [Void]) -> Bool {
        let needsSpellingFallback = matches.count < spellingFallbackThreshold  // 210
        return needsSpellingFallback
    }

    /// The same four conditions on a bare count. An array cannot have a
    /// negative count or one near `Int.max`; these let the comparison reach
    /// such values. Each line is the condition of the line it cites with
    /// `<array>.count` replaced by `count`.
    enum Bare {
        static func line126(count: Int, resultThreshold: Int, isSearchSettled: Bool) -> Bool {
            if count >= resultThreshold, isSearchSettled == false { return true }
            return false
        }
        static func line185(count: Int, resultThreshold: Int, query: String) -> Bool {
            guard count < resultThreshold, !query.isEmpty else { return false }
            return true
        }
        static func line284(totalResults: Int, resultThreshold: Int, query: String) -> Bool {
            guard totalResults < resultThreshold, !query.isEmpty else { return false }
            return true
        }
        static func line210(count: Int, spellingFallbackThreshold: Int) -> Bool {
            count < spellingFallbackThreshold
        }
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
}

// MARK: - Tests

@Suite
struct LookupStageGateTests {

    /// The thresholds the app uses today (2, 3, 5 by device tier and 8),
    /// plus the degenerate ones.
    private static let thresholds = [-1, 0, 1, 2, 3, 5, 8]

    /// Empty, whitespace only, and ordinary. Only the first is `isEmpty`.
    private static let queries = ["", " ", "a"]

    private static func rows(_ count: Int) -> [Void] {
        Array(repeating: (), count: count)
    }

    // MARK: Hand-written

    @Test("The gate holds its threshold and nothing else")
    func value() {
        #expect(LookupStageGate(threshold: 3).threshold == 3)
        #expect(LookupStageGate(threshold: 3) == LookupStageGate(threshold: 3))
        #expect(LookupStageGate(threshold: 3) != LookupStageGate(threshold: 5))
    }

    @Test("Below the threshold is strict",
          arguments: [
            (3, 0, true), (3, 2, true), (3, 3, false), (3, 4, false),
            (8, 7, true), (8, 8, false),
            (1, 0, true), (1, 1, false),
            (0, 0, false), (0, -1, true),
            (-1, 0, false), (-1, -1, false), (-1, -2, true),
          ])
    func belowThreshold(threshold: Int, rowCount: Int, expected: Bool) {
        #expect(LookupStageGate(threshold: threshold).isBelowThreshold(rowCount) == expected)
    }

    @Test("A count equal to the threshold wants no further stage and settles early")
    func boundary() {
        for threshold in Self.thresholds {
            let gate = LookupStageGate(threshold: threshold)
            #expect(!gate.isBelowThreshold(threshold))
            #expect(!gate.wantsFurtherStage(rowCount: threshold, queryIsEmpty: false))
            #expect(gate.settlesEarly(rowCount: threshold, isSettled: false))

            #expect(gate.isBelowThreshold(threshold - 1))
            #expect(gate.wantsFurtherStage(rowCount: threshold - 1, queryIsEmpty: false))
            #expect(!gate.settlesEarly(rowCount: threshold - 1, isSettled: false))
        }
    }

    @Test("An empty query never wants a further stage")
    func emptyQuery() {
        for threshold in Self.thresholds {
            let gate = LookupStageGate(threshold: threshold)
            for rowCount in -1...12 {
                #expect(!gate.wantsFurtherStage(rowCount: rowCount, queryIsEmpty: true))
            }
        }
    }

    @Test("A whitespace-only query is not empty: the caller passes its raw isEmpty")
    func whitespaceQuery() {
        let gate = LookupStageGate(threshold: 3)
        for query in [" ", "  ", "\t", "\n"] {
            #expect(!query.isEmpty)
            #expect(gate.wantsFurtherStage(rowCount: 0, queryIsEmpty: query.isEmpty))
            #expect(!gate.wantsFurtherStage(rowCount: 3, queryIsEmpty: query.isEmpty))
        }
        #expect(!gate.wantsFurtherStage(rowCount: 0, queryIsEmpty: "".isEmpty))
    }

    @Test("An already settled lookup never settles early")
    func alreadySettled() {
        for threshold in Self.thresholds {
            let gate = LookupStageGate(threshold: threshold)
            for rowCount in -1...12 {
                #expect(!gate.settlesEarly(rowCount: rowCount, isSettled: true))
            }
        }
    }

    @Test("Settling early is the opposite of being below the threshold while unsettled")
    func settlesEarlyComplementsBelow() {
        for threshold in Self.thresholds {
            let gate = LookupStageGate(threshold: threshold)
            for rowCount in -1...12 {
                let below = gate.isBelowThreshold(rowCount)
                #expect(gate.settlesEarly(rowCount: rowCount, isSettled: false) == !below)
                #expect(gate.wantsFurtherStage(rowCount: rowCount, queryIsEmpty: false) == below)
            }
        }
    }

    @Test("With a threshold of zero or less, no real count wants a further stage and all settle early")
    func degenerateThreshold() {
        for threshold in [0, -1, Int.min] {
            let gate = LookupStageGate(threshold: threshold)
            for rowCount in [0, 1, 7, Int.max] {
                #expect(!gate.isBelowThreshold(rowCount))
                #expect(!gate.wantsFurtherStage(rowCount: rowCount, queryIsEmpty: false))
                #expect(gate.settlesEarly(rowCount: rowCount, isSettled: false))
            }
        }
    }

    @Test("Extreme values compare without trapping")
    func extremes() {
        let highest = LookupStageGate(threshold: Int.max)
        #expect(highest.isBelowThreshold(Int.max - 1))
        #expect(!highest.isBelowThreshold(Int.max))
        #expect(highest.settlesEarly(rowCount: Int.max, isSettled: false))
        #expect(highest.wantsFurtherStage(rowCount: Int.min, queryIsEmpty: false))

        let lowest = LookupStageGate(threshold: Int.min)
        #expect(!lowest.isBelowThreshold(Int.min))
        #expect(lowest.settlesEarly(rowCount: Int.min, isSettled: false))
        #expect(!lowest.wantsFurtherStage(rowCount: Int.min, queryIsEmpty: false))
    }

    @Test("The gate never sums: the caller's total decides")
    func callerSums() {
        // Two stages of two rows each against a threshold of three: either
        // stage alone is too few, the two together are enough.
        let gate = LookupStageGate(threshold: 3)
        let first = 2, second = 2
        #expect(gate.wantsFurtherStage(rowCount: first, queryIsEmpty: false))
        #expect(gate.wantsFurtherStage(rowCount: second, queryIsEmpty: false))
        #expect(!gate.wantsFurtherStage(rowCount: first + second, queryIsEmpty: false))
    }

    // MARK: Differential, exhaustive

    @Test("Early settle matches lines 126-128 of the original, including the state it leaves")
    func differentialSettlesEarly() {
        var compared = 0
        var wrote = 0, belowThreshold = 0, alreadySettled = 0

        for threshold in Self.thresholds {
            let gate = LookupStageGate(threshold: threshold)
            for count in 0...12 {
                for settledBefore in [false, true] {
                    var reference = Reference(
                        resultThreshold: threshold, spellingFallbackThreshold: 8,
                        query: "a", isSearchSettled: settledBefore
                    )
                    reference.receiveDirect(Self.rows(count))

                    // The wiring: the write happens only on `true`.
                    var isSettled = settledBefore
                    let settles = gate.settlesEarly(rowCount: count, isSettled: isSettled)
                    if settles { isSettled = true }

                    #expect(isSettled == reference.isSearchSettled,
                            "threshold \(threshold), count \(count), settled \(settledBefore)")
                    // The original writes exactly when the state changes.
                    #expect(settles == (reference.isSearchSettled != settledBefore),
                            "threshold \(threshold), count \(count), settled \(settledBefore)")

                    if settles { wrote += 1 }
                    else if settledBefore { alreadySettled += 1 }
                    else { belowThreshold += 1 }
                    compared += 1
                }
            }
        }

        #expect(compared == Self.thresholds.count * 13 * 2)
        #expect(wrote > 0)
        #expect(belowThreshold > 0)
        #expect(alreadySettled > 0)
    }

    @Test("Further stage after the direct rows matches lines 184-185 of the original")
    func differentialFurtherStageDirect() {
        var compared = 0
        var runs = 0, enoughRows = 0, emptyQuery = 0, enoughAndEmpty = 0

        for threshold in Self.thresholds {
            let gate = LookupStageGate(threshold: threshold)
            for count in 0...12 {
                for query in Self.queries {
                    let reference = Reference(
                        resultThreshold: threshold, spellingFallbackThreshold: 8,
                        query: query, isSearchSettled: false
                    )
                    let expected = reference.evaluateLemmaResolution(for: Self.rows(count))
                    let actual = gate.wantsFurtherStage(rowCount: count, queryIsEmpty: query.isEmpty)
                    #expect(actual == expected,
                            "threshold \(threshold), count \(count), query '\(query)'")

                    let enough = count >= threshold
                    switch (enough, query.isEmpty) {
                    case (false, false): runs += 1
                    case (true, false): enoughRows += 1
                    case (false, true): emptyQuery += 1
                    case (true, true): enoughAndEmpty += 1
                    }
                    compared += 1
                }
            }
        }

        #expect(compared == Self.thresholds.count * 13 * Self.queries.count)
        #expect(runs > 0)
        #expect(enoughRows > 0)
        #expect(emptyQuery > 0)
        #expect(enoughAndEmpty > 0)
    }

    @Test("Further stage after direct plus related rows matches lines 282-284 of the original")
    func differentialFurtherStageTotal() {
        var compared = 0
        var runs = 0, enoughRows = 0, emptyQuery = 0, enoughAndEmpty = 0
        // Cases where neither stage alone is enough but the two together are:
        // passing only one of the counts would give a different answer.
        var onlyTheSumIsEnough = 0

        for threshold in Self.thresholds {
            let gate = LookupStageGate(threshold: threshold)
            for direct in 0...7 {
                for related in 0...7 {
                    for query in Self.queries {
                        let reference = Reference(
                            resultThreshold: threshold, spellingFallbackThreshold: 8,
                            query: query, isSearchSettled: false
                        )
                        let expected = reference.evaluateSuggestions(
                            for: Self.rows(direct), relatedForms: Self.rows(related)
                        )
                        // The wiring keeps the caller's own sum.
                        let totalResults = direct + related
                        let actual = gate.wantsFurtherStage(
                            rowCount: totalResults, queryIsEmpty: query.isEmpty
                        )
                        #expect(actual == expected,
                                "threshold \(threshold), direct \(direct), related \(related), query '\(query)'")

                        let enough = totalResults >= threshold
                        switch (enough, query.isEmpty) {
                        case (false, false): runs += 1
                        case (true, false): enoughRows += 1
                        case (false, true): emptyQuery += 1
                        case (true, true): enoughAndEmpty += 1
                        }
                        if enough, direct < threshold, related < threshold { onlyTheSumIsEnough += 1 }
                        compared += 1
                    }
                }
            }
        }

        #expect(compared == Self.thresholds.count * 8 * 8 * Self.queries.count)
        #expect(runs > 0)
        #expect(enoughRows > 0)
        #expect(emptyQuery > 0)
        #expect(enoughAndEmpty > 0)
        #expect(onlyTheSumIsEnough > 0)
    }

    @Test("Below threshold matches line 210 of the original")
    func differentialBelowThreshold() {
        var compared = 0
        var below = 0, notBelow = 0

        for threshold in Self.thresholds {
            let gate = LookupStageGate(threshold: threshold)
            for count in 0...12 {
                let reference = Reference(
                    resultThreshold: 3, spellingFallbackThreshold: threshold,
                    query: "a", isSearchSettled: false
                )
                let expected = reference.needsSpellingFallback(Self.rows(count))
                let actual = gate.isBelowThreshold(count)
                #expect(actual == expected, "threshold \(threshold), count \(count)")

                if actual { below += 1 } else { notBelow += 1 }
                compared += 1
            }
        }

        #expect(compared == Self.thresholds.count * 13)
        #expect(below > 0)
        #expect(notBelow > 0)
    }

    @Test("The bare-count form of each condition agrees with the array form")
    func bareFormMatchesArrayForm() {
        // Ties the `Reference.Bare` helpers, used below for counts no array
        // can have, to the transcribed conditions above.
        var compared = 0
        for threshold in Self.thresholds {
            for count in 0...12 {
                for query in Self.queries {
                    for settled in [false, true] {
                        var reference = Reference(
                            resultThreshold: threshold, spellingFallbackThreshold: threshold,
                            query: query, isSearchSettled: settled
                        )
                        #expect(Reference.Bare.line185(count: count, resultThreshold: threshold, query: query)
                                == reference.evaluateLemmaResolution(for: Self.rows(count)))
                        #expect(Reference.Bare.line284(totalResults: count, resultThreshold: threshold, query: query)
                                == reference.evaluateSuggestions(for: Self.rows(count), relatedForms: []))
                        #expect(Reference.Bare.line210(count: count, spellingFallbackThreshold: threshold)
                                == reference.needsSpellingFallback(Self.rows(count)))

                        reference.receiveDirect(Self.rows(count))
                        let wrote = reference.isSearchSettled != settled
                        #expect(Reference.Bare.line126(count: count, resultThreshold: threshold, isSearchSettled: settled)
                                == wrote)
                        compared += 1
                    }
                }
            }
        }
        #expect(compared == Self.thresholds.count * 13 * Self.queries.count * 2)
    }

    @Test("All four conditions match on every small count, negative ones included")
    func differentialExhaustiveBare() {
        var compared = 0
        for threshold in Self.thresholds {
            let gate = LookupStageGate(threshold: threshold)
            for count in -1...12 {
                for flag in [false, true] {
                    let query = flag ? "" : "a"
                    #expect(gate.settlesEarly(rowCount: count, isSettled: flag)
                            == Reference.Bare.line126(count: count, resultThreshold: threshold, isSearchSettled: flag),
                            "126: threshold \(threshold), count \(count), settled \(flag)")
                    #expect(gate.wantsFurtherStage(rowCount: count, queryIsEmpty: query.isEmpty)
                            == Reference.Bare.line185(count: count, resultThreshold: threshold, query: query),
                            "185: threshold \(threshold), count \(count), empty \(flag)")
                    #expect(gate.wantsFurtherStage(rowCount: count, queryIsEmpty: query.isEmpty)
                            == Reference.Bare.line284(totalResults: count, resultThreshold: threshold, query: query),
                            "284: threshold \(threshold), count \(count), empty \(flag)")
                    #expect(gate.isBelowThreshold(count)
                            == Reference.Bare.line210(count: count, spellingFallbackThreshold: threshold),
                            "210: threshold \(threshold), count \(count)")
                    compared += 1
                }
            }
        }
        #expect(compared == Self.thresholds.count * 14 * 2)
    }

    // MARK: Differential, generated

    @Test("All four conditions match on generated thresholds and counts, extremes included")
    func differentialGenerated() {
        var generator = Generator(seed: 0x5EED_6A7E)
        let extremes = [Int.min, Int.min + 1, -1, 0, 1, Int.max - 1, Int.max]
        let queries = ["", " ", "a", "ab c", "\n"]
        let rounds = 2000

        func value(_ generator: inout Generator) -> Int {
            switch generator.below(4) {
            case 0: return generator.pick(extremes)
            case 1: return generator.below(2_000_001) - 1_000_000
            default: return generator.below(21) - 4
            }
        }

        var compared = 0
        var settles = 0, staysUnsettled = 0, staysSettled = 0
        var runs = 0, enoughRows = 0, emptyQuery = 0, enoughAndEmpty = 0
        var below = 0, notBelow = 0, equal = 0

        for round in 0..<rounds {
            let threshold = value(&generator)
            // One round in five sits on the boundary or right next to it.
            let count: Int
            switch generator.below(10) {
            case 0: count = threshold
            case 1: count = threshold == Int.min ? threshold : threshold - 1
            default: count = value(&generator)
            }
            let query = generator.pick(queries)
            let settled = generator.below(2) == 0
            let gate = LookupStageGate(threshold: threshold)
            let context = "round \(round): threshold \(threshold), count \(count), query '\(query)', settled \(settled)"

            let early = gate.settlesEarly(rowCount: count, isSettled: settled)
            #expect(early == Reference.Bare.line126(count: count, resultThreshold: threshold, isSearchSettled: settled),
                    "126, \(context)")

            let further = gate.wantsFurtherStage(rowCount: count, queryIsEmpty: query.isEmpty)
            #expect(further == Reference.Bare.line185(count: count, resultThreshold: threshold, query: query),
                    "185, \(context)")
            #expect(further == Reference.Bare.line284(totalResults: count, resultThreshold: threshold, query: query),
                    "284, \(context)")

            let isBelow = gate.isBelowThreshold(count)
            #expect(isBelow == Reference.Bare.line210(count: count, spellingFallbackThreshold: threshold),
                    "210, \(context)")

            if early { settles += 1 } else if settled { staysSettled += 1 } else { staysUnsettled += 1 }
            switch (!isBelow, query.isEmpty) {
            case (false, false): runs += 1
            case (true, false): enoughRows += 1
            case (false, true): emptyQuery += 1
            case (true, true): enoughAndEmpty += 1
            }
            if isBelow { below += 1 } else { notBelow += 1 }
            if count == threshold { equal += 1 }
            compared += 1
        }

        #expect(compared == rounds)
        #expect(settles > 0)
        #expect(staysUnsettled > 0)
        #expect(staysSettled > 0)
        #expect(runs > 0)
        #expect(enoughRows > 0)
        #expect(emptyQuery > 0)
        #expect(enoughAndEmpty > 0)
        #expect(below > 0)
        #expect(notBelow > 0)
        #expect(equal > 0)
    }
}
