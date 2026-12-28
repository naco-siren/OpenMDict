import Testing
import Foundation
@testable import PadReaderCore

// MARK: - The original, transcribed

/// Stand-in for the app's `ScoredSuggestion`
/// (`Sources/OpenMDict/Utils/Levenshtein.swift` lines 10-18): a word and
/// its edit distance to the query.
private struct ScoredSuggestion: Equatable, Sendable {
    let word: String
    let distance: Int
}

/// A transcription of the app code this type replaces:
/// `Apps/iOS/OpenMDict-iOS/OpenMDict-iOS/Services/Sessions/FuzzySuggestionsCompute.swift`
/// lines 42-63 (the body of `computeSuggestionsInBackground`, called from
/// `SpellingLookupSession.swift` line 317 and `SemanticLookupSession.swift`
/// line 222).
///
/// Three things differ, none in the logic:
/// - `readers` is what each reader returned from
///   `reader.suggestions(for: query, limit: LookupPipelineConfig.suggestionsPerReader)`
///   (line 46) rather than the readers themselves;
/// - `maxSuggestions` stands for `LookupPipelineConfig.maxSuggestions`
///   (line 62);
/// - the two `Task.isCancelled` checks (lines 45 and 57) are left out. They
///   stay in the app unchanged and are not part of what moved.
private func referenceSuggestions(
    readers: [[ScoredSuggestion]],
    existingWords: Set<String>,
    maxSuggestions: Int
) -> [String] {
    var best: [String: ScoredSuggestion] = [:]                         // 42

    for reader in readers {                                            // 44
        for s in reader {                                              // 46
            let key = s.word.lowercased()                              // 47
            guard !existingWords.contains(key) else { continue }       // 48
            if let existing = best[key] {                              // 49
                if s.distance < existing.distance { best[key] = s }    // 50
            } else {                                                   // 51
                best[key] = s                                          // 52
            }                                                          // 53
        }
    }

    guard !best.isEmpty else { return [] }                             // 57

    return best.values                                                 // 60
        .sorted { $0.distance != $1.distance ? $0.distance < $1.distance : $0.word < $1.word } // 61
        .prefix(maxSuggestions)                                        // 62
        .map(\.word)                                                   // 63
}

/// The same function as the app has it now that it uses the framework
/// type: the reader loop and the empty check stay, the table and the
/// ranking are the type's.
private func rewiredSuggestions(
    readers: [[ScoredSuggestion]],
    existingWords: Set<String>,
    maxSuggestions: Int
) -> [String] {
    var merge = RankedCandidateMerge(excluding: existingWords)

    for reader in readers {
        for s in reader {
            merge.add(text: s.word, score: s.distance)
        }
    }

    guard !merge.isEmpty else { return [] }

    return merge.ranked(limit: maxSuggestions)
}

/// The reference with one character changed: `<=` where line 50 has `<`,
/// so the last spelling wins a tie instead of the first. Used only to show
/// that the differential fixture can tell the two apart.
private func lastSeenWinsSuggestions(
    readers: [[ScoredSuggestion]],
    existingWords: Set<String>,
    maxSuggestions: Int
) -> [String] {
    var best: [String: ScoredSuggestion] = [:]
    for reader in readers {
        for s in reader {
            let key = s.word.lowercased()
            guard !existingWords.contains(key) else { continue }
            if let existing = best[key] {
                if s.distance <= existing.distance { best[key] = s }
            } else {
                best[key] = s
            }
        }
    }
    guard !best.isEmpty else { return [] }
    return best.values
        .sorted { $0.distance != $1.distance ? $0.distance < $1.distance : $0.word < $1.word }
        .prefix(maxSuggestions)
        .map(\.word)
}

// MARK: - Deterministic generator

/// Linear congruential generator (Knuth's MMIX constants), fixed seed.
private struct RankedMergeGenerator {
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
struct RankedCandidateMergeTests {

    /// Feeds `offers` in order and returns the ranking.
    private static func ranked(
        _ offers: [(String, Int)],
        excluding excluded: Set<String> = [],
        limit: Int = 1000
    ) -> [String] {
        var merge = RankedCandidateMerge(excluding: excluded)
        for (text, score) in offers {
            merge.add(text: text, score: score)
        }
        return merge.ranked(limit: limit)
    }

    // MARK: Empty

    @Test("A new merge is empty and ranks nothing")
    func startsEmpty() {
        let merge = RankedCandidateMerge(excluding: ["a"])
        #expect(merge.isEmpty)
        #expect(merge.ranked(limit: 10) == [])
        #expect(merge.ranked(limit: 0) == [])
    }

    @Test("One kept offer makes it non-empty")
    func nonEmptyAfterAdd() {
        var merge = RankedCandidateMerge(excluding: [])
        merge.add(text: "one", score: 2)
        #expect(!merge.isEmpty)
        #expect(merge.ranked(limit: 10) == ["one"])
    }

    @Test("A merge that only saw excluded offers is still empty")
    func emptyWhenAllExcluded() {
        var merge = RankedCandidateMerge(excluding: ["one", "two"])
        merge.add(text: "One", score: 0)
        merge.add(text: "TWO", score: 1)
        #expect(merge.isEmpty)
        #expect(merge.ranked(limit: 10) == [])
    }

    // MARK: One per case-folded text

    @Test("Offers that differ only in case are one candidate; the lowest score is kept with its own spelling")
    func lowestScoreWins() {
        #expect(Self.ranked([("Cat", 3), ("cat", 1), ("CAT", 2)]) == ["cat"])
        #expect(Self.ranked([("cat", 1), ("Cat", 3), ("CAT", 2)]) == ["cat"])
        #expect(Self.ranked([("CAT", 2), ("Cat", 3), ("cat", 1)]) == ["cat"])
    }

    @Test("On an equal score the first spelling offered stays")
    func firstSeenWinsTies() {
        #expect(Self.ranked([("Cat", 1), ("cat", 1), ("CAT", 1)]) == ["Cat"])
        #expect(Self.ranked([("CAT", 1), ("cat", 1), ("Cat", 1)]) == ["CAT"])
        // A later tie does not displace an earlier strict improvement either.
        #expect(Self.ranked([("Cat", 2), ("cat", 1), ("CAT", 1)]) == ["cat"])
    }

    @Test("A higher score later changes nothing")
    func worseOfferIgnored() {
        var merge = RankedCandidateMerge(excluding: [])
        merge.add(text: "cat", score: 1)
        let before = merge
        merge.add(text: "CAT", score: 2)
        #expect(merge == before)
        merge.add(text: "Cat", score: 1)
        #expect(merge == before)
    }

    @Test("Case folding is the plain lowercased form, beyond ASCII too")
    func nonASCIIFolding() {
        #expect(Self.ranked([("ÉCOLE", 2), ("école", 1)]) == ["école"])
        #expect(Self.ranked([("ÉCOLE", 1), ("école", 1)]) == ["ÉCOLE"])
        // Folding does not strip accents: these are two candidates.
        #expect(Self.ranked([("ecole", 1), ("école", 1)]) == ["ecole", "école"])
    }

    @Test("Texts are kept exactly as offered: no trimming, and the empty text is a candidate")
    func textsKeptVerbatim() {
        #expect(Self.ranked([(" cat", 1), ("cat", 1), ("", 0), ("cat ", 1)]) == ["", " cat", "cat", "cat "])
    }

    // MARK: Exclusion

    @Test("An excluded text is dropped whatever its case")
    func exclusionIgnoresOfferCase() {
        #expect(Self.ranked([("Cat", 0), ("CAT", 0), ("cat", 0), ("dog", 5)], excluding: ["cat"]) == ["dog"])
    }

    @Test("An excluded text stays excluded when it comes back with a lower score")
    func excludedLaterWithLowerScore() {
        var merge = RankedCandidateMerge(excluding: ["cat"])
        merge.add(text: "cat", score: 3)
        merge.add(text: "dog", score: 2)
        merge.add(text: "Cat", score: 0)
        merge.add(text: "cat", score: -5)
        #expect(merge.ranked(limit: 10) == ["dog"])
    }

    @Test("The exclusion set is taken as already lowercased: a member with capitals excludes nothing")
    func exclusionSetIsNotFolded() {
        #expect(Self.ranked([("Cat", 1), ("dog", 2)], excluding: ["Cat"]) == ["Cat", "dog"])
        #expect(Self.ranked([("Cat", 1), ("dog", 2)], excluding: ["Cat", "cat"]) == ["dog"])
    }

    // MARK: Ranking

    @Test("Ranking is by score ascending, negative scores included")
    func rankedByScore() {
        #expect(Self.ranked([("c", 3), ("a", 0), ("d", -1), ("b", 2)]) == ["d", "a", "b", "c"])
    }

    @Test("Equal scores are ordered by the plain case-sensitive comparison: capitals before lowercase")
    func tieBreakIsCaseSensitive() {
        #expect(Self.ranked([("apple", 1), ("Zebra", 1), ("banana", 1), ("Apple pie", 1)])
                == ["Apple pie", "Zebra", "apple", "banana"])
        // A case-insensitive or localised order would put "apple" first.
        #expect("Zebra" < "apple")
    }

    @Test("Score decides before text")
    func scoreBeforeText() {
        #expect(Self.ranked([("aaa", 2), ("zzz", 1)]) == ["zzz", "aaa"])
    }

    @Test("The same candidates offered in two orders rank the same when no tie has to pick a spelling")
    func insertionOrderDoesNotLeak() {
        // Every case-folded text has one strictly lowest score, so which
        // spelling survives does not depend on arrival order; several
        // different texts share a score, so the text tie-break is exercised.
        let offers: [(String, Int)] = [
            ("Cat", 2), ("cat", 1), ("CAT", 3),
            ("dog", 1), ("Dog", 4),
            ("cot", 1), ("Cow", 1), ("cut", 0), ("ant", 2), ("Bee", 2), ("bee", 5),
        ]
        let expected = ["cut", "Cow", "cat", "cot", "dog", "Bee", "ant"]
        #expect(Self.ranked(offers) == expected)
        #expect(Self.ranked(offers.reversed()) == expected)

        // A fixed shuffle: rotate and interleave.
        let rotated = Array(offers[5...] + offers[..<5])
        let interleaved = stride(from: 0, to: rotated.count, by: 2).map { rotated[$0] }
            + stride(from: 1, to: rotated.count, by: 2).map { rotated[$0] }
        #expect(Self.ranked(rotated) == expected)
        #expect(Self.ranked(interleaved) == expected)
    }

    // MARK: Limit

    @Test("Limit 0 gives nothing, even when something is kept")
    func limitZero() {
        var merge = RankedCandidateMerge(excluding: [])
        merge.add(text: "cat", score: 0)
        #expect(!merge.isEmpty)
        #expect(merge.ranked(limit: 0) == [])
    }

    @Test("The limit cuts after ranking, and a limit past the end returns everything")
    func limitCutsTheTail() {
        let offers: [(String, Int)] = [("d", 4), ("a", 1), ("c", 3), ("b", 2)]
        #expect(Self.ranked(offers, limit: 1) == ["a"])
        #expect(Self.ranked(offers, limit: 3) == ["a", "b", "c"])
        #expect(Self.ranked(offers, limit: 4) == ["a", "b", "c", "d"])
        #expect(Self.ranked(offers, limit: 5) == ["a", "b", "c", "d"])
        #expect(Self.ranked(offers, limit: Int.max) == ["a", "b", "c", "d"])
    }

    @Test("There is no cap per source: one source can fill the whole result")
    func noPerSourceCap() {
        let first = (0..<50).map { ScoredSuggestion(word: "w\($0)", distance: 1) }
        let second = [ScoredSuggestion(word: "late", distance: 2)]
        let result = rewiredSuggestions(readers: [first, second], existingWords: [], maxSuggestions: 50)
        #expect(result.count == 50)
        #expect(!result.contains("late"))
    }

    @Test("Ranking does not change the merge; more offers can follow")
    func rankedIsRepeatable() {
        var merge = RankedCandidateMerge(excluding: [])
        merge.add(text: "b", score: 2)
        merge.add(text: "a", score: 2)
        let first = merge.ranked(limit: 1)
        let second = merge.ranked(limit: 10)
        #expect(first == ["a"])
        #expect(second == ["a", "b"])
        merge.add(text: "c", score: 0)
        #expect(merge.ranked(limit: 10) == ["c", "a", "b"])
    }

    // MARK: Value semantics

    @Test("Merges are equal when they exclude and keep the same things, however they got there")
    func equality() {
        var a = RankedCandidateMerge(excluding: ["x"])
        a.add(text: "Cat", score: 2)
        a.add(text: "dog", score: 1)
        a.add(text: "cat", score: 1)
        a.add(text: "X", score: 0)

        var b = RankedCandidateMerge(excluding: ["x"])
        b.add(text: "dog", score: 1)
        b.add(text: "cat", score: 1)
        #expect(a == b)

        // Same ranking, different spelling kept: not equal.
        var c = RankedCandidateMerge(excluding: ["x"])
        c.add(text: "dog", score: 1)
        c.add(text: "CAT", score: 1)
        #expect(a != c)

        // Same kept offers, different exclusions: not equal.
        var d = RankedCandidateMerge(excluding: [])
        d.add(text: "dog", score: 1)
        d.add(text: "cat", score: 1)
        #expect(a != d)
    }

    @Test("A copy is independent of the original")
    func copyIsIndependent() {
        var original = RankedCandidateMerge(excluding: [])
        original.add(text: "a", score: 1)
        var copy = original
        copy.add(text: "b", score: 0)
        #expect(original.ranked(limit: 10) == ["a"])
        #expect(copy.ranked(limit: 10) == ["b", "a"])
    }

    // MARK: Differential

    @Test("The fixture tells first-seen-wins from last-seen-wins")
    func differentialIsSensitiveToTheTieRule() {
        let readers = [
            [ScoredSuggestion(word: "Cat", distance: 1), ScoredSuggestion(word: "dog", distance: 2)],
            [ScoredSuggestion(word: "cat", distance: 1)],
        ]
        let reference = referenceSuggestions(readers: readers, existingWords: [], maxSuggestions: 36)
        let rewired = rewiredSuggestions(readers: readers, existingWords: [], maxSuggestions: 36)
        let variant = lastSeenWinsSuggestions(readers: readers, existingWords: [], maxSuggestions: 36)
        #expect(reference == ["Cat", "dog"])
        #expect(rewired == reference)
        #expect(variant == ["cat", "dog"])
        #expect(variant != reference)
    }

    @Test("Matches a transcription of the original merge-and-rank code on generated inputs")
    func differential() {
        var generator = RankedMergeGenerator(seed: 0x5EED_CA7D)
        // Few distinct case-folded texts, several spellings of each, so the
        // same candidate keeps coming back from different batches.
        let pool = ["Cat", "cat", "CAT", "cot", "Cot", "dog", "Dog", "cut", "Cow", "cow", "ÉCOLE", "école"]
        let excludable = ["cat", "cot", "dog", "cut", "cow", "école", "Cat", "bird"]
        let limits = [0, 1, 3, 36, 1000]
        let rounds = 500

        // What happened along the way, tracked by a model that is neither
        // implementation: text and score kept per case-folded text.
        var inserted = 0
        var tieKeptFirstSeen = 0
        var tieWithOtherSpelling = 0
        var replacedByLower = 0
        var worseIgnored = 0
        var exclusionHit = 0
        var cutByLimit = 0
        var notCut = 0
        var emptyBecauseNothingKept = 0
        var emptyBecauseLimitZero = 0
        var roundsWithoutBatches = 0
        var variantDiffers = 0
        var compared = 0

        for round in 0..<rounds {
            let batchCount = generator.below(5)
            if batchCount == 0 { roundsWithoutBatches += 1 }
            var readers: [[ScoredSuggestion]] = []
            for _ in 0..<batchCount {
                let length = generator.below(7)
                var batch: [ScoredSuggestion] = []
                for _ in 0..<length {
                    let word = generator.pick(pool)
                    let distance = generator.below(4)
                    batch.append(ScoredSuggestion(word: word, distance: distance))
                }
                readers.append(batch)
            }

            var existingWords: Set<String> = []
            if generator.below(3) != 0 {
                let count = generator.below(4)
                for _ in 0..<count {
                    existingWords.insert(generator.pick(excludable))
                }
            }

            var model: [String: ScoredSuggestion] = [:]
            for s in readers.joined() {
                let key = s.word.lowercased()
                if existingWords.contains(key) {
                    exclusionHit += 1
                } else if let existing = model[key] {
                    if s.distance < existing.distance {
                        replacedByLower += 1
                        model[key] = s
                    } else if s.distance == existing.distance {
                        tieKeptFirstSeen += 1
                        if s.word != existing.word { tieWithOtherSpelling += 1 }
                    } else {
                        worseIgnored += 1
                    }
                } else {
                    inserted += 1
                    model[key] = s
                }
            }

            for limit in limits {
                let expected = referenceSuggestions(
                    readers: readers, existingWords: existingWords, maxSuggestions: limit)
                let actual = rewiredSuggestions(
                    readers: readers, existingWords: existingWords, maxSuggestions: limit)
                #expect(actual == expected,
                        "round \(round), limit \(limit): readers \(readers), excluded \(existingWords.sorted())")
                #expect(actual.count == min(limit, model.count), "round \(round), limit \(limit)")

                if model.count > limit { cutByLimit += 1 } else { notCut += 1 }
                if expected.isEmpty {
                    if model.isEmpty { emptyBecauseNothingKept += 1 } else { emptyBecauseLimitZero += 1 }
                }
                let variant = lastSeenWinsSuggestions(
                    readers: readers, existingWords: existingWords, maxSuggestions: limit)
                if variant != expected { variantDiffers += 1 }
                compared += 1
            }
        }

        #expect(compared == rounds * limits.count)
        #expect(inserted > 0)
        #expect(tieKeptFirstSeen > 0)
        #expect(tieWithOtherSpelling > 0)
        #expect(replacedByLower > 0)
        #expect(worseIgnored > 0)
        #expect(exclusionHit > 0)
        #expect(cutByLimit > 0)
        #expect(notCut > 0)
        #expect(emptyBecauseNothingKept > 0)
        #expect(emptyBecauseLimitZero > 0)
        #expect(roundsWithoutBatches > 0)
        // The generated inputs are themselves able to catch the wrong tie rule.
        #expect(variantDiffers > 0)
    }
}
