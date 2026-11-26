import Testing
import Foundation
@testable import PadReaderCore

// MARK: - The original, transcribed

/// The state of one search session that `updateQuery` reads and writes,
/// with the Combine subject replaced by plain values: `current` stands for
/// `querySubject.value`, `isSettled` for `isSearchSettled`, and `sent`
/// records every `querySubject.send(_:)`. Sending also replaces `current`,
/// as a `CurrentValueSubject` does.
private struct SessionState: Equatable {
    var current: String = ""
    var isSettled: Bool = true
    var sent: [String] = []

    mutating func send(_ query: String) {
        sent.append(query)
        current = query
    }
}

/// Transcriptions of the app code `QueryChange` replaces, one per session,
/// from `Apps/iOS/OpenMDict-iOS/OpenMDict-iOS/Services/Sessions/`. The
/// three `updateQuery` bodies are identical in the app; they are kept
/// apart here so that a later edit to one of them shows up as a difference.
private enum Reference {

    // SpellingLookupSession.swift, lines 358-362 (body of `updateQuery`).
    static func spellingUpdateQuery(_ query: String, _ state: inout SessionState) {
        guard query != state.current else { return }               // 358
        if !query.isEmpty {                                        // 359
            state.isSettled = false                                // 360
        }                                                          // 361
        state.send(query)                                          // 362
    }

    // SemanticLookupSession.swift, lines 300-304 (body of `updateQuery`).
    static func semanticUpdateQuery(_ query: String, _ state: inout SessionState) {
        guard query != state.current else { return }               // 300
        if !query.isEmpty {                                        // 301
            state.isSettled = false                                // 302
        }                                                          // 303
        state.send(query)                                          // 304
    }

    // ArticleLookupSession.swift, lines 182-186 (body of `updateQuery`).
    static func articleUpdateQuery(_ query: String, _ state: inout SessionState) {
        guard query != state.current else { return }               // 182
        if !query.isEmpty {                                        // 183
            state.isSettled = false                                // 184
        }                                                          // 185
        state.send(query)                                          // 186
    }

    // SpellingLookupSession.swift, lines 87-88, inside the pipeline's
    // `map` closure. The guard on line 88 continues on line 89 with
    // `let lookupable = context.lookupable`, which is not part of the
    // term decision; its `else` returns an empty result publisher, here
    // `nil`.
    static func spellingSearchTerm(_ query: String) -> String? {
        let searchQuery = query.trimmingCharacters(in: .whitespaces)   // 87
        guard !searchQuery.isEmpty else {                              // 88
            return nil
        }
        return searchQuery
    }

    // SemanticLookupSession.swift, lines 134-135, in `runSearch`. The
    // guard's `else` (136-140) clears the results and suggestions, marks
    // the search settled and returns; here `nil`.
    static func semanticSearchTerm(_ query: String) -> String? {
        let trimmed = query.trimmingCharacters(in: .whitespaces)       // 134
        guard !trimmed.isEmpty else {                                  // 135
            return nil
        }
        return trimmed
    }

    // ArticleLookupSession.swift, lines 91-92, in `runSearch`. The
    // guard's `else` (93-95) clears the results, marks the search settled
    // and returns; here `nil`.
    static func articleSearchTerm(_ query: String) -> String? {
        let trimmed = query.trimmingCharacters(in: .whitespaces)       // 91
        guard !trimmed.isEmpty else {                                  // 92
            return nil
        }
        return trimmed
    }
}

// MARK: - Rewired

/// `updateQuery` as the sessions read now that they use `QueryChange`:
/// one read of the current value, the flag written before the send.
private func rewiredUpdateQuery(_ query: String, _ state: inout SessionState) {
    switch QueryChange.decide(new: query, current: state.current) {
    case .ignore:
        return
    case .send(let unsettles):
        if unsettles { state.isSettled = false }
        state.send(query)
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

/// The exact scalars of a string, so that two canonically equivalent
/// strings (equal under `==`) can still be told apart.
private func scalars(_ text: String?) -> [UInt32]? {
    text.map { $0.unicodeScalars.map(\.value) }
}

// MARK: - Tests

@Suite
struct QueryChangeTests {

    // MARK: decide

    @Test("A query set to the text it already holds is ignored",
          arguments: ["", " ", "a", "a ", "\n", "look up"])
    func equalIsIgnored(text: String) {
        #expect(QueryChange.decide(new: text, current: text) == .ignore)
    }

    @Test("A changed, non-empty query is sent on and unsettles")
    func changedUnsettles() {
        #expect(QueryChange.decide(new: "a", current: "") == .send(unsettles: true))
        #expect(QueryChange.decide(new: "ab", current: "a") == .send(unsettles: true))
        #expect(QueryChange.decide(new: "a", current: "ab") == .send(unsettles: true))
    }

    @Test("A query cleared to empty is sent on without unsettling")
    func clearedDoesNotUnsettle() {
        #expect(QueryChange.decide(new: "", current: "a") == .send(unsettles: false))
        #expect(QueryChange.decide(new: "", current: " ") == .send(unsettles: false))
    }

    @Test("Emptiness is judged on the raw text: a whitespace-only new query unsettles",
          arguments: [" ", "   ", "\t", "\n", "\u{00A0}", "\u{3000}"])
    func whitespaceOnlyUnsettles(text: String) {
        #expect(QueryChange.decide(new: text, current: "") == .send(unsettles: true))
        #expect(QueryChange.decide(new: text, current: "a") == .send(unsettles: true))
        // … although there is nothing to search for unless it is a line break.
        #expect((QueryChange.searchTerm(for: text) == nil) == (text != "\n"))
    }

    @Test("Nothing is trimmed before the comparison")
    func noTrimmingBeforeComparison() {
        #expect(QueryChange.decide(new: "a ", current: "a") == .send(unsettles: true))
        #expect(QueryChange.decide(new: "a", current: "a ") == .send(unsettles: true))
        #expect(QueryChange.decide(new: " a", current: "a") == .send(unsettles: true))
        #expect(QueryChange.decide(new: " ", current: "") == .send(unsettles: true))
        #expect(QueryChange.decide(new: "", current: " ") == .send(unsettles: false))
    }

    @Test("The comparison is case-sensitive")
    func caseSensitive() {
        #expect(QueryChange.decide(new: "A", current: "a") == .send(unsettles: true))
    }

    @Test("Canonically equivalent texts are the same query")
    func canonicalEquivalence() {
        let composed = "\u{00E9}"
        let decomposed = "e\u{0301}"
        #expect(scalars(composed) != scalars(decomposed))
        #expect(QueryChange.decide(new: composed, current: decomposed) == .ignore)
        #expect(QueryChange.decide(new: decomposed, current: composed) == .ignore)
        #expect(QueryChange.decide(new: "e", current: composed) == .send(unsettles: true))
    }

    @Test("An equal query is ignored even when the search is not settled")
    func equalIgnoredWhileUnsettled() {
        var state = SessionState()
        rewiredUpdateQuery("look", &state)
        #expect(state == SessionState(current: "look", isSettled: false, sent: ["look"]))

        rewiredUpdateQuery("look", &state)
        #expect(state == SessionState(current: "look", isSettled: false, sent: ["look"]))

        // … and it leaves a settled search settled.
        state.isSettled = true
        rewiredUpdateQuery("look", &state)
        #expect(state == SessionState(current: "look", isSettled: true, sent: ["look"]))
    }

    @Test("Clearing leaves the settled flag exactly as it was")
    func clearingKeepsFlag() {
        var unsettled = SessionState(current: "look", isSettled: false, sent: ["look"])
        rewiredUpdateQuery("", &unsettled)
        #expect(unsettled == SessionState(current: "", isSettled: false, sent: ["look", ""]))

        var settled = SessionState(current: "look", isSettled: true, sent: ["look"])
        rewiredUpdateQuery("", &settled)
        #expect(settled == SessionState(current: "", isSettled: true, sent: ["look", ""]))
    }

    @Test("Editing away and back sends both texts and unsettles each time")
    func editAndReturn() {
        var state = SessionState(current: "look", isSettled: true, sent: ["look"])
        rewiredUpdateQuery("looks", &state)
        rewiredUpdateQuery("look", &state)
        #expect(state == SessionState(current: "look", isSettled: false, sent: ["look", "looks", "look"]))
    }

    // MARK: searchTerm

    @Test("Nothing to search for", arguments: ["", " ", "    ", "\t", " \t", "\u{00A0}", "\u{3000}", " \u{00A0}\t\u{3000} "])
    func noTerm(raw: String) {
        #expect(QueryChange.searchTerm(for: raw) == nil)
    }

    @Test("Horizontal whitespace is removed from both ends only",
          arguments: [
            ("look", "look"),
            ("look ", "look"),
            (" look", "look"),
            ("\tlook\t", "look"),
            ("\u{3000}look\u{00A0}", "look"),
            ("  look up  ", "look up"),
            ("a\tb", "a\tb"),
          ])
    func trimmed(raw: String, expected: String) {
        #expect(QueryChange.searchTerm(for: raw) == expected)
    }

    @Test("Line breaks are not trimmed",
          arguments: [
            ("\n", "\n"),
            ("\r\n", "\r\n"),
            (" \n ", "\n"),
            ("look\n", "look\n"),
            ("\nlook", "\nlook"),
            (" look \n", "look \n"),
            ("\u{2028}", "\u{2028}"),
          ])
    func lineBreaksKept(raw: String, expected: String) {
        #expect(scalars(QueryChange.searchTerm(for: raw)) == scalars(expected))
    }

    @Test("The term keeps the exact scalars of the query")
    func termKeepsScalars() {
        let decomposed = " e\u{0301} "
        #expect(scalars(QueryChange.searchTerm(for: decomposed)) == [0x65, 0x301])
        #expect(scalars(QueryChange.searchTerm(for: "\u{00E9}")) == [0xE9])
    }

    // MARK: Differential

    @Test("decide matches the three transcribed query setters on generated call sequences")
    func differentialDecide() {
        var generator = Generator(seed: 0x5EED_0C4A)
        let pool = ["", " ", "\n", "\t", "a", "a ", " a", "A", "\u{00E9}", "e\u{0301}", "ab", "  "]

        var ignored = 0
        var ignoredWhileUnsettled = 0
        var sentUnsettling = 0
        var sentEmpty = 0
        var equivalentIgnored = 0
        var whitespaceOnlyUnsettled = 0
        var steps = 0

        for round in 0..<300 {
            var spelling = SessionState()
            var semantic = SessionState()
            var article = SessionState()
            var rewired = SessionState()

            let length = 1 + generator.below(40)
            for step in 0..<length {
                // A finished run settles the search between two calls.
                if generator.below(3) == 0 {
                    spelling.isSettled = true
                    semantic.isSettled = true
                    article.isSettled = true
                    rewired.isSettled = true
                }

                // One call in four repeats the current value exactly.
                let query = generator.below(4) == 0 ? rewired.current : generator.pick(pool)

                let before = rewired
                let decision = QueryChange.decide(new: query, current: before.current)
                switch decision {
                case .ignore:
                    ignored += 1
                    if !before.isSettled { ignoredWhileUnsettled += 1 }
                    if scalars(query) != scalars(before.current) { equivalentIgnored += 1 }
                case .send(unsettles: true):
                    sentUnsettling += 1
                    if QueryChange.searchTerm(for: query) == nil { whitespaceOnlyUnsettled += 1 }
                case .send(unsettles: false):
                    sentEmpty += 1
                }

                Reference.spellingUpdateQuery(query, &spelling)
                Reference.semanticUpdateQuery(query, &semantic)
                Reference.articleUpdateQuery(query, &article)
                rewiredUpdateQuery(query, &rewired)
                steps += 1

                let context = "round \(round), step \(step), query \(String(reflecting: query)), before \(before)"
                #expect(rewired == spelling, "spelling: \(context)")
                #expect(rewired == semantic, "semantic: \(context)")
                #expect(rewired == article, "article: \(context)")
                // `==` on strings hides a canonically equivalent swap; the
                // texts sent on must be the very same scalars.
                #expect(rewired.sent.map { scalars($0) } == spelling.sent.map { scalars($0) }, "scalars: \(context)")
                #expect(scalars(rewired.current) == scalars(spelling.current), "scalars: \(context)")
            }
        }

        #expect(steps > 0)
        #expect(ignored > 0)
        #expect(ignoredWhileUnsettled > 0)
        #expect(sentUnsettling > 0)
        #expect(sentEmpty > 0)
        #expect(equivalentIgnored > 0)
        #expect(whitespaceOnlyUnsettled > 0)
    }

    @Test("searchTerm matches the three transcribed trims on generated texts")
    func differentialSearchTerm() {
        var generator = Generator(seed: 0x5EED_7E21)
        let pieces = [" ", " ", "\t", "\u{00A0}", "\u{3000}", "\n", "\r\n", "a", "b", "A", "\u{00E9}", "e\u{0301}"]

        var noTerm = 0
        var emptyRaw = 0
        var trimmedShorter = 0
        var unchanged = 0
        var lineBreakAtEdge = 0

        for round in 0..<3000 {
            let length = generator.below(7)
            var raw = ""
            for _ in 0..<length { raw += generator.pick(pieces) }

            let actual = QueryChange.searchTerm(for: raw)
            let context = "round \(round), raw \(String(reflecting: raw))"
            #expect(scalars(actual) == scalars(Reference.spellingSearchTerm(raw)), "spelling: \(context)")
            #expect(scalars(actual) == scalars(Reference.semanticSearchTerm(raw)), "semantic: \(context)")
            #expect(scalars(actual) == scalars(Reference.articleSearchTerm(raw)), "article: \(context)")

            if let actual {
                if scalars(actual) == scalars(raw) { unchanged += 1 } else { trimmedShorter += 1 }
                if let first = actual.unicodeScalars.first, let last = actual.unicodeScalars.last,
                   first == "\n" || first == "\r" || last == "\n" || last == "\r" {
                    lineBreakAtEdge += 1
                }
            } else {
                noTerm += 1
                if raw.isEmpty { emptyRaw += 1 }
            }
        }

        #expect(noTerm > emptyRaw)
        #expect(emptyRaw > 0)
        #expect(trimmedShorter > 0)
        #expect(unchanged > 0)
        #expect(lineBreakAtEdge > 0)
    }
}
