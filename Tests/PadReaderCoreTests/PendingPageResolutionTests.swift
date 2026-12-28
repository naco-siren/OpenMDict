import Testing
import Foundation
@testable import PadReaderCore

// MARK: - Test page

/// Original: `ArticleContentState`,
/// `Apps/iOS/OpenMDict-iOS/OpenMDict-iOS/Data/ViewModels/ArticleDisplayItem.swift`
/// lines 16-20.
private enum ContentState: Equatable, Hashable {
    case pending                              // 17
    case loaded(html: String, css: String?)   // 18
    case notFound                             // 19
}

/// What a source's lookup returns (original: `MDictWordEntry`), reduced to
/// the three things the transcribed code reads: `key`, `article.html`
/// (here `html`) and `fallback` (non-nil when the match was a loose one).
private struct Entry: Equatable {
    var key: String
    var html: String
    var fallback: String?

    /// An exact hit. The key is normally the word asked for; the code under
    /// test never reads it for an exact hit.
    static func direct(_ key: String, in source: String = "s0") -> Entry {
        Entry(key: key, html: "\(source)/\(key)", fallback: nil)
    }

    /// A loose hit, found under `key`.
    static func loose(_ key: String, in source: String = "s0") -> Entry {
        Entry(key: key, html: "\(source)/\(key)", fallback: "loose")
    }
}

/// A transcription of the page model (original: `ArticleDisplayItem`, same
/// file, lines 36-76), without `displayWord`.
private struct Page: Identifiable, Hashable, CustomStringConvertible {
    let id: String                                                     // 37
    let word: String                                                   // 40
    let dictId: String                                                 // 41
    let dictName: String                                               // 42
    var contentState: ContentState                                     // 43
    let resolvedFrom: String?                                          // 47

    // Lines 49-57.
    init(word: String, dictId: String, dictName: String, contentState: ContentState = .pending,
         resolvedFrom: String? = nil) {
        self.id = "\(dictId):\(word)"                                  // 51
        self.word = word
        self.dictId = dictId
        self.dictName = dictName
        self.contentState = contentState
        self.resolvedFrom = resolvedFrom
    }

    // Lines 67-76.
    func filled(with entry: Entry) -> Page {
        let content = ContentState.loaded(html: entry.html, css: nil)  // 68
        guard entry.fallback == nil else {                             // 69
            return Page(word: entry.key, dictId: dictId, dictName: dictName,
                        contentState: content, resolvedFrom: word)     // 70-71
        }
        var filled = self                                              // 73
        filled.contentState = content                                  // 74
        return filled                                                  // 75
    }

    // Test conveniences (not in the original).

    static func pending(_ word: String, _ source: String = "s0") -> Page {
        Page(word: word, dictId: source, dictName: source.uppercased())
    }

    static func loaded(_ word: String, _ source: String = "s0", from query: String? = nil) -> Page {
        Page(word: word, dictId: source, dictName: source.uppercased(),
             contentState: .loaded(html: "old \(source)/\(word)", css: nil), resolvedFrom: query)
    }

    static func notFound(_ word: String, _ source: String = "s0") -> Page {
        Page(word: word, dictId: source, dictName: source.uppercased(), contentState: .notFound)
    }

    var isPending: Bool {
        if case .pending = contentState { return true }
        return false
    }

    var description: String {
        let state: String
        switch contentState {
        case .pending: state = "?"
        case .loaded(let html, _): state = "=\(html)"
        case .notFound: state = "!"
        }
        return "\(id)\(state)" + (resolvedFrom.map { "<\($0)" } ?? "")
    }
}

// MARK: - Shared stand-ins

/// One ordered record of everything observable: which page a source was
/// asked for, which word was looked up, and every log line.
private final class Recorder {
    var events: [String] = []
}

/// A ready source (original: a loaded `MDict`), reduced to `id` and
/// `lookup`.
private struct Source {
    let id: String
    let table: [String: Entry]
    let recorder: Recorder

    func lookup(_ word: String) -> Entry? {
        recorder.events.append("lookup \(id) \(word)")
        return table[word]
    }
}

/// One input: the open pages, the current index, what each source holds and
/// which sources are ready.
private struct Scenario: CustomStringConvertible {
    var pages: [Page]
    var currentIndex: Int
    var tables: [String: [String: Entry]] = [:]
    var ready: Set<String> = ["s0", "s1"]

    /// The closure both callers of the original pass in (lines 437 and
    /// 448-452): the page's source when it is ready, else nil. Every call
    /// is recorded.
    func sourceProvider(_ recorder: Recorder) -> (Page) -> Source? {
        { page in
            recorder.events.append("ask \(page.id)")
            guard ready.contains(page.dictId) else { return nil }
            return Source(id: page.dictId, table: tables[page.dictId] ?? [:], recorder: recorder)
        }
    }

    var description: String {
        let entries = tables.keys.sorted().map { source -> String in
            let table = tables[source] ?? [:]
            let rows = table.keys.sorted().map { word -> String in
                let entry = table[word]!
                return "\(word)\(entry.fallback == nil ? "=" : "~")\(entry.key)"
            }
            return "\(source)[\(rows.joined(separator: " "))]"
        }
        return "pages \(pages), current \(currentIndex), ready \(ready.sorted()), \(entries.joined(separator: " "))"
    }
}

// MARK: - Reference implementation

/// A transcription of the app code this type replaces:
/// `Apps/iOS/OpenMDict-iOS/OpenMDict-iOS/Screens/Detail/DetailContainerViewController.swift`
/// lines 464-497 (`fillPendingArticles`), with the view controller's two
/// stored properties (lines 20-21) as plain values and `debugLog` recording
/// its message instead of printing it.
private struct Reference {
    var articles: [Page]
    var currentCompactIndex: Int
    let recorder: Recorder

    func debugLog(_ message: @autoclosure () -> String) {
        recorder.events.append("log " + message())
    }

    // Lines 464-497.
    mutating func fillPendingArticles(from dictionary: (Page) -> Source?) -> Bool {       // 464
        var didUpdate = false                                                              // 465
        var duplicates: [Int] = []                                                         // 466
        for (index, article) in articles.enumerated() {                                    // 467
            guard case .pending = article.contentState, let dict = dictionary(article) else { continue } // 468

            if let entry = dict.lookup(article.word) {                                     // 470
                let filled = article.filled(with: entry)                                   // 471
                if filled.id != article.id,                                                // 472
                   articles.enumerated().contains(where: { $0.offset != index && $0.element.id == filled.id }) { // 473
                    duplicates.append(index)                                               // 474
                    debugLog("📖 Pending article \(article.word) found \(entry.key), already shown; dropped") // 475
                } else {                                                                   // 476
                    articles[index] = filled                                               // 477
                    debugLog("📖 Loaded pending article: \(article.word) from \(dict.id)") // 478
                }
            } else {                                                                       // 480
                articles[index].contentState = .notFound                                   // 481
                debugLog("⚠️ Word not found: \(article.word) in \(dict.id)")               // 482
            }
            didUpdate = true                                                               // 484
        }

        for index in duplicates.reversed() {                                               // 487
            articles.remove(at: index)                                                     // 488
            if index < currentCompactIndex {                                               // 489
                currentCompactIndex -= 1                                                   // 490
            }
        }
        if !duplicates.isEmpty {                                                           // 493
            currentCompactIndex = articles.isEmpty ? 0 : min(currentCompactIndex, articles.count - 1) // 494
        }
        return didUpdate                                                                   // 496
    }
}

// MARK: - The same method on top of the framework type

/// `fillPendingArticles` as the app is wired: same signature, same
/// stored properties, same log lines, the decisions taken by
/// `PendingPageResolution`.
private struct Rewired {
    var articles: [Page]
    var currentCompactIndex: Int
    let recorder: Recorder
    /// Every step of the last pass, for the coverage counters only.
    var steps: [PendingPageResolution.Step<Page>] = []

    func debugLog(_ message: @autoclosure () -> String) {
        recorder.events.append("log " + message())
    }

    mutating func fillPendingArticles(from dictionary: (Page) -> Source?) -> Bool {
        var sourceID = ""
        var seen: [PendingPageResolution.Step<Page>] = []
        let result = PendingPageResolution.resolve(
            articles,
            currentIndex: currentCompactIndex,
            id: { $0.id },
            isPending: { if case .pending = $0.contentState { return true }; return false },
            resolve: { article -> PendingPageResolution.Outcome<Page>? in
                guard let dict = dictionary(article) else { return nil }
                sourceID = dict.id
                if let entry = dict.lookup(article.word) {
                    return .found(article.filled(with: entry))
                }
                var missing = article
                missing.contentState = .notFound
                return .missing(missing)
            },
            onStep: { step in
                seen.append(step)
                switch step {
                case .dropped(_, let pending, let resolved):
                    debugLog("📖 Pending article \(pending.word) found \(resolved.word), already shown; dropped")
                case .filled(_, let pending, _):
                    debugLog("📖 Loaded pending article: \(pending.word) from \(sourceID)")
                case .markedMissing(_, let pending):
                    debugLog("⚠️ Word not found: \(pending.word) in \(sourceID)")
                }
            }
        )
        steps = seen
        if result.didChange {
            articles = result.pages
            currentCompactIndex = result.currentIndex
        }
        return result.didChange
    }
}

// MARK: - A deliberately wrong variant

/// The framework algorithm with one change: the search for a page that
/// already has the new id reads the list as it was on entry instead of as
/// the pass has changed it. Used to show the tests can tell the two apart.
private func resolveCheckingSnapshot(
    _ pages: [Page],
    currentIndex: Int,
    resolve: (Page) -> PendingPageResolution.Outcome<Page>?
) -> PendingPageResolution.Result<Page> {
    var live = pages
    var drops: [Int] = []
    var didChange = false
    for (index, page) in pages.enumerated() {
        guard page.isPending, let outcome = resolve(page) else { continue }
        switch outcome {
        case .found(let found):
            if found.id != page.id,
               pages.enumerated().contains(where: { $0.offset != index && $0.element.id == found.id }) {
                drops.append(index)
            } else {
                live[index] = found
            }
        case .missing(let missing):
            live[index] = missing
        }
        didChange = true
    }
    var current = currentIndex
    for index in drops.reversed() {
        live.remove(at: index)
        if index < current { current -= 1 }
    }
    if !drops.isEmpty {
        current = live.isEmpty ? 0 : min(current, live.count - 1)
    }
    return PendingPageResolution.Result(pages: live, currentIndex: current, didChange: didChange)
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

    /// One generated input. One round in eight is two pending pages that
    /// each resolve loosely to the other's id; the rest are free-form.
    mutating func scenario() -> Scenario {
        let words = ["a", "b", "c", "d", "e"]
        let sources = ["s0", "s1"]

        if below(8) == 0 {
            let source = pick(sources)
            let first = below(words.count)
            let second = (first + 1 + below(words.count - 1)) % words.count
            return Scenario(
                pages: [.pending(words[first], source), .pending(words[second], source)],
                currentIndex: below(5) - 1,
                tables: [source: [words[first]: .loose(words[second], in: source),
                                  words[second]: .loose(words[first], in: source)]],
                ready: [source]
            )
        }

        // Ids are drawn with replacement from ten, so same-id pages occur.
        let count = below(9)
        var pages: [Page] = []
        for _ in 0..<count {
            let word = pick(words)
            let source = below(4) == 0 ? "s1" : "s0"
            switch below(10) {
            case 0...5: pages.append(.pending(word, source))
            case 6: pages.append(.loaded(word, source))
            case 7: pages.append(.loaded(word, source, from: pick(words)))
            default: pages.append(.notFound(word, source))
            }
        }

        // Per source and word: nothing, an exact hit, or a loose hit under
        // any word (several words can lead to one key, and a loose hit can
        // lead back to the word asked for).
        var tables: [String: [String: Entry]] = [:]
        for source in sources {
            var table: [String: Entry] = [:]
            for word in words {
                switch below(8) {
                case 0, 1: break
                case 2: table[word] = .direct(word, in: source)
                case 3: table[word] = .direct(word.uppercased(), in: source)
                default: table[word] = .loose(pick(words), in: source)
                }
            }
            tables[source] = table
        }

        var ready: Set<String> = []
        for source in sources where below(3) != 0 { ready.insert(source) }

        return Scenario(pages: pages, currentIndex: below(count + 3) - 1, tables: tables, ready: ready)
    }
}

// MARK: - Coverage

/// Counts how often each branch of the rule was taken by generated inputs.
private struct Coverage {
    var droppedBelowCurrent = 0
    var droppedAtCurrent = 0
    var droppedAboveCurrent = 0
    /// A page dropped because a page filled earlier in the same pass took
    /// the id first.
    var droppedAfterEarlierFill = 0
    /// A page dropped onto a page that is itself still pending.
    var droppedOntoStillPending = 0
    /// A page dropped onto a page already marked as having no content.
    var droppedOntoNotFound = 0
    /// A page dropped onto a page that already had its content on entry.
    var droppedOntoLoaded = 0
    /// A page filled under a new id.
    var filledRenamed = 0
    /// A page filled under its own id while another page shares that id.
    var filledSharingID = 0
    /// A loose hit that led back to the word asked for: filled, id kept.
    var filledLooseSameKey = 0
    var markedMissing = 0
    var sourceNotReady = 0
    var nothingPending = 0
    var pendingButNothingHandled = 0
    /// The index had to be limited to the last remaining position.
    var clampedAfterDrops = 0
    var emptiedByDrops = 0
    var negativeIndexAfterDrop = 0
    var outOfRangeIndexUntouched = 0

    mutating func record(_ scenario: Scenario, steps: [PendingPageResolution.Step<Page>],
                         pages: [Page], currentIndex: Int) {
        let pending = scenario.pages.filter(\.isPending)
        if pending.isEmpty { nothingPending += 1 }
        if pending.contains(where: { !scenario.ready.contains($0.dictId) }) { sourceNotReady += 1 }
        if !pending.isEmpty && steps.isEmpty { pendingButNothingHandled += 1 }

        var liveIDs = scenario.pages.map(\.id)
        var written: Set<Int> = []
        var dropped: [Int] = []
        for step in steps {
            switch step {
            case .dropped(let index, _, let resolved):
                dropped.append(index)
                if index < scenario.currentIndex { droppedBelowCurrent += 1 }
                if index == scenario.currentIndex { droppedAtCurrent += 1 }
                if index > scenario.currentIndex { droppedAboveCurrent += 1 }
                for other in liveIDs.indices where other != index && liveIDs[other] == resolved.id {
                    let before = scenario.pages[other]
                    if before.id != resolved.id {
                        droppedAfterEarlierFill += 1
                    } else if before.contentState == .notFound {
                        droppedOntoNotFound += 1
                    } else if before.isPending {
                        if !written.contains(other) { droppedOntoStillPending += 1 }
                    } else {
                        droppedOntoLoaded += 1
                    }
                }
            case .filled(let index, let before, let page):
                if page.id != before.id {
                    filledRenamed += 1
                } else {
                    if page.resolvedFrom != nil { filledLooseSameKey += 1 }
                    if liveIDs.indices.contains(where: { $0 != index && liveIDs[$0] == page.id }) {
                        filledSharingID += 1
                    }
                }
                liveIDs[index] = page.id
                written.insert(index)
            case .markedMissing(let index, _):
                markedMissing += 1
                written.insert(index)
            }
        }

        if dropped.isEmpty {
            if currentIndex < 0 || currentIndex >= pages.count { outOfRangeIndexUntouched += 1 }
        } else {
            let lowered = scenario.currentIndex - dropped.filter { $0 < scenario.currentIndex }.count
            if pages.isEmpty {
                emptiedByDrops += 1
            } else if currentIndex != lowered {
                clampedAfterDrops += 1
            }
            if currentIndex < 0 { negativeIndexAfterDrop += 1 }
        }
    }

    var counters: [(name: String, count: Int)] {
        [
            ("droppedBelowCurrent", droppedBelowCurrent),
            ("droppedAtCurrent", droppedAtCurrent),
            ("droppedAboveCurrent", droppedAboveCurrent),
            ("droppedAfterEarlierFill", droppedAfterEarlierFill),
            ("droppedOntoStillPending", droppedOntoStillPending),
            ("droppedOntoNotFound", droppedOntoNotFound),
            ("droppedOntoLoaded", droppedOntoLoaded),
            ("filledRenamed", filledRenamed),
            ("filledSharingID", filledSharingID),
            ("filledLooseSameKey", filledLooseSameKey),
            ("markedMissing", markedMissing),
            ("sourceNotReady", sourceNotReady),
            ("nothingPending", nothingPending),
            ("pendingButNothingHandled", pendingButNothingHandled),
            ("clampedAfterDrops", clampedAfterDrops),
            ("emptiedByDrops", emptiedByDrops),
            ("negativeIndexAfterDrop", negativeIndexAfterDrop),
            ("outOfRangeIndexUntouched", outOfRangeIndexUntouched),
        ]
    }
}

// MARK: - Tests

@Suite
struct PendingPageResolutionTests {

    private typealias Step = PendingPageResolution.Step<Page>
    private typealias Outcome = PendingPageResolution.Outcome<Page>

    /// Runs the framework type on a scenario and returns the result, every
    /// step, and the words the resolver was asked for, in order.
    private static func run(
        _ scenario: Scenario
    ) -> (result: PendingPageResolution.Result<Page>, steps: [Step], asked: [String]) {
        var steps: [Step] = []
        var asked: [String] = []
        let result = PendingPageResolution.resolve(
            scenario.pages,
            currentIndex: scenario.currentIndex,
            id: \.id,
            isPending: \.isPending,
            resolve: { page in
                asked.append(page.id)
                return resolver(scenario)(page)
            },
            onStep: { steps.append($0) }
        )
        return (result, steps, asked)
    }

    /// The resolver the app builds from its lookup, without any recording.
    private static func resolver(_ scenario: Scenario) -> (Page) -> Outcome? {
        { page in
            guard scenario.ready.contains(page.dictId) else { return nil }
            if let entry = scenario.tables[page.dictId]?[page.word] {
                return .found(page.filled(with: entry))
            }
            var missing = page
            missing.contentState = .notFound
            return .missing(missing)
        }
    }

    // MARK: Filling

    @Test("An exact hit fills the page in place and keeps its id")
    func exactHit() {
        let scenario = Scenario(pages: [.loaded("x"), .pending("a")], currentIndex: 0,
                                tables: ["s0": ["a": .direct("a")]])
        let (result, steps, asked) = Self.run(scenario)
        let filled = Page(word: "a", dictId: "s0", dictName: "S0",
                          contentState: .loaded(html: "s0/a", css: nil))
        #expect(result.pages == [.loaded("x"), filled])
        #expect(result.currentIndex == 0)
        #expect(result.didChange)
        #expect(steps == [.filled(index: 1, pending: .pending("a"), page: filled)])
        #expect(asked == ["s0:a"])
    }

    @Test("A loose hit under a new id renames the page when no page has that id")
    func looseHitRenames() {
        let scenario = Scenario(pages: [.pending("ran"), .loaded("x")], currentIndex: 1,
                                tables: ["s0": ["ran": .loose("run")]])
        let (result, steps, _) = Self.run(scenario)
        let filled = Page(word: "run", dictId: "s0", dictName: "S0",
                          contentState: .loaded(html: "s0/run", css: nil), resolvedFrom: "ran")
        #expect(result.pages == [filled, .loaded("x")])
        #expect(result.pages.first?.id == "s0:run")
        #expect(result.currentIndex == 1)
        #expect(steps == [.filled(index: 0, pending: .pending("ran"), page: filled)])
    }

    @Test("A loose hit that leads back to the word asked for is filled, never dropped")
    func looseHitSameKey() {
        // Another page shares the id; the id did not change, so no drop.
        let scenario = Scenario(pages: [.loaded("a"), .pending("a")], currentIndex: 1,
                                tables: ["s0": ["a": .loose("a")]])
        let (result, steps, _) = Self.run(scenario)
        let filled = Page(word: "a", dictId: "s0", dictName: "S0",
                          contentState: .loaded(html: "s0/a", css: nil), resolvedFrom: "a")
        #expect(result.pages == [.loaded("a"), filled])
        #expect(result.currentIndex == 1)
        #expect(steps == [.filled(index: 1, pending: .pending("a"), page: filled)])
    }

    @Test("An exact hit is never dropped, even when another page shares its id")
    func exactHitSharingID() {
        let scenario = Scenario(pages: [.pending("a"), .loaded("a"), .pending("a")], currentIndex: 2,
                                tables: ["s0": ["a": .direct("a")]])
        let (result, steps, _) = Self.run(scenario)
        #expect(result.pages.count == 3)
        #expect(result.pages.allSatisfy { $0.id == "s0:a" && !$0.isPending })
        #expect(result.currentIndex == 2)
        #expect(steps.count == 2)
    }

    @Test("A page with no content in a ready source is marked, and that is a change")
    func missing() {
        let scenario = Scenario(pages: [.pending("zz")], currentIndex: 0, tables: ["s0": [:]])
        let (result, steps, _) = Self.run(scenario)
        #expect(result.pages == [.notFound("zz")])
        #expect(result.currentIndex == 0)
        #expect(result.didChange)
        #expect(steps == [.markedMissing(index: 0, pending: .pending("zz"))])
    }

    // MARK: Leaving pages alone

    @Test("A page whose source is not ready is asked for once and left alone")
    func sourceNotReady() {
        let scenario = Scenario(pages: [.pending("a"), .pending("b", "s1")], currentIndex: 7,
                                tables: ["s0": ["a": .direct("a")], "s1": ["b": .direct("b", in: "s1")]],
                                ready: [])
        let (result, steps, asked) = Self.run(scenario)
        #expect(result.pages == scenario.pages)
        #expect(result.currentIndex == 7)
        #expect(!result.didChange)
        #expect(steps.isEmpty)
        #expect(asked == ["s0:a", "s1:b"])
    }

    @Test("Pages that are not pending are never handed to the resolver")
    func nothingPending() {
        let scenario = Scenario(pages: [.loaded("a"), .notFound("b"), .loaded("c", from: "q")],
                                currentIndex: 1, tables: ["s0": ["a": .loose("b"), "b": .direct("b")]])
        let (result, steps, asked) = Self.run(scenario)
        #expect(result.pages == scenario.pages)
        #expect(result.currentIndex == 1)
        #expect(!result.didChange)
        #expect(steps.isEmpty)
        #expect(asked.isEmpty)
    }

    @Test("An empty list gives an empty list and the index as given")
    func empty() {
        let (result, steps, asked) = Self.run(Scenario(pages: [], currentIndex: 3))
        #expect(result == PendingPageResolution.Result(pages: [], currentIndex: 3, didChange: false))
        #expect(steps.isEmpty)
        #expect(asked.isEmpty)
    }

    @Test("Only the pages of the ready source are handled")
    func oneSourceReady() {
        let scenario = Scenario(pages: [.pending("a", "s1"), .pending("a")], currentIndex: 0,
                                tables: ["s0": ["a": .direct("a")], "s1": ["a": .direct("a", in: "s1")]],
                                ready: ["s0"])
        let (result, steps, asked) = Self.run(scenario)
        #expect(result.pages.map(\.isPending) == [true, false])
        #expect(result.didChange)
        #expect(steps.count == 1)
        #expect(asked == ["s1:a", "s0:a"])
    }

    // MARK: Dropping

    @Test("A loose hit on an id that is already shown drops the pending page",
          arguments: [(0, 0), (1, 1), (2, 2), (3, 2), (4, 2), (9, 2), (-1, -1), (-4, -4)])
    func dropAdjustsIndex(start: Int, expected: Int) {
        // The pending page sits at index 2 of four; it resolves to "run",
        // which index 0 already shows. An index on the dropped page itself
        // is not lowered: it then points at the page that followed.
        let scenario = Scenario(pages: [.loaded("run"), .loaded("x"), .pending("ran"), .loaded("y")],
                                currentIndex: start, tables: ["s0": ["ran": .loose("run")]])
        let (result, steps, _) = Self.run(scenario)
        #expect(result.pages == [.loaded("run"), .loaded("x"), .loaded("y")])
        #expect(result.currentIndex == expected)
        #expect(result.didChange)
        let resolved = Page.pending("ran").filled(with: .loose("run"))
        #expect(steps == [.dropped(index: 2, pending: .pending("ran"), resolved: resolved)])
    }

    @Test("A negative index stays negative when a page is dropped")
    func negativeIndexWithDrop() {
        let scenario = Scenario(pages: [.pending("a"), .loaded("b"), .loaded("c")], currentIndex: -1,
                                tables: ["s0": ["a": .loose("b")]])
        let (result, _, _) = Self.run(scenario)
        #expect(result.pages == [.loaded("b"), .loaded("c")])
        #expect(result.currentIndex == -1)
    }

    @Test("With no drops an out-of-range index is returned untouched", arguments: [99, 2, -5])
    func noDropsLeaveIndexAlone(start: Int) {
        let scenario = Scenario(pages: [.pending("a"), .pending("zz")], currentIndex: start,
                                tables: ["s0": ["a": .direct("a")]])
        let (result, steps, _) = Self.run(scenario)
        #expect(result.didChange)
        #expect(steps.count == 2)
        #expect(result.pages.count == 2)
        #expect(result.currentIndex == start)
    }

    @Test("Dropping the last page moves the index to the new last page")
    func dropLastPage() {
        let scenario = Scenario(pages: [.loaded("b"), .pending("a")], currentIndex: 1,
                                tables: ["s0": ["a": .loose("b")]])
        let (result, _, _) = Self.run(scenario)
        #expect(result.pages == [.loaded("b")])
        #expect(result.currentIndex == 0)
    }

    @Test("Several drops in front of the index lower it once each")
    func severalDrops() {
        let scenario = Scenario(
            pages: [.pending("a"), .loaded("k"), .pending("b"), .pending("c"), .loaded("x"), .pending("d")],
            currentIndex: 4,
            tables: ["s0": ["a": .loose("k"), "b": .loose("k"), "c": .direct("c"), "d": .loose("k")]]
        )
        let (result, steps, _) = Self.run(scenario)
        #expect(result.pages.map(\.id) == ["s0:k", "s0:c", "s0:x"])
        #expect(result.currentIndex == 2)
        #expect(steps.map(Self.kind) == ["dropped 0", "dropped 2", "filled 3", "dropped 5"])
    }

    @Test("Pending pages are matched too: a loose hit on a still-pending page's id is dropped")
    func dropOntoPending() {
        // "b" waits on a source that is not ready; "a" resolves to its id.
        let scenario = Scenario(pages: [.pending("a"), .pending("b", "s1")], currentIndex: 1,
                                tables: ["s0": ["a": .loose("b")]], ready: ["s0"])
        // Different sources give different ids, so nothing is dropped here.
        let (apart, _, _) = Self.run(scenario)
        #expect(apart.pages.map(\.id) == ["s0:b", "s1:b"])

        let together = Scenario(pages: [.pending("a"), .notFound("b"), .pending("c"), .pending("d")],
                                currentIndex: 3,
                                tables: ["s0": ["a": .loose("b"), "c": .loose("d")]])
        let (result, steps, _) = Self.run(together)
        // "a" lands on the no-content page "b"; "c" lands on "d", which is
        // still pending when "c" is visited and is marked missing after.
        #expect(result.pages == [.notFound("b"), .notFound("d")])
        #expect(result.currentIndex == 1)
        #expect(steps.map(Self.kind) == ["dropped 0", "dropped 2", "markedMissing 3"])
    }

    @Test("Two pending pages that resolve to one new id: the first is filled, the second dropped")
    func twoToOne() {
        let scenario = Scenario(pages: [.pending("ran"), .pending("running")], currentIndex: 1,
                                tables: ["s0": ["ran": .loose("run"), "running": .loose("run")]])
        let (result, steps, _) = Self.run(scenario)
        #expect(result.pages == [Page.pending("ran").filled(with: .loose("run"))])
        #expect(result.currentIndex == 0)
        #expect(steps.map(Self.kind) == ["filled 0", "dropped 1"])
    }

    @Test("A dropped page still counts under its old id until the pass ends")
    func droppedPageKeepsOldID() {
        // "a" is dropped onto "b". "c" then resolves to "a", and the
        // dropped "a" is still in place, so "c" is dropped as well.
        let scenario = Scenario(pages: [.loaded("b"), .pending("a"), .pending("c")], currentIndex: 2,
                                tables: ["s0": ["a": .loose("b"), "c": .loose("a")]])
        let (result, steps, _) = Self.run(scenario)
        #expect(result.pages == [.loaded("b")])
        #expect(result.currentIndex == 0)
        #expect(steps.map(Self.kind) == ["dropped 1", "dropped 2"])
    }

    @Test("Two pending pages that each resolve to the other's id are both dropped",
          arguments: [-3, -1, 0, 1, 2, 5])
    func mutualResolutionEmptiesTheList(start: Int) {
        let scenario = Scenario(pages: [.pending("a"), .pending("b")], currentIndex: start,
                                tables: ["s0": ["a": .loose("b"), "b": .loose("a")]])
        let (result, steps, asked) = Self.run(scenario)
        #expect(result.pages.isEmpty)
        #expect(result.currentIndex == 0)
        #expect(result.didChange)
        #expect(steps.map(Self.kind) == ["dropped 0", "dropped 1"])
        #expect(asked == ["s0:a", "s0:b"])

        // The transcription of the original agrees.
        let recorder = Recorder()
        var reference = Reference(articles: scenario.pages, currentCompactIndex: start, recorder: recorder)
        let changed = reference.fillPendingArticles(from: scenario.sourceProvider(recorder))
        #expect(changed)
        #expect(reference.articles.isEmpty)
        #expect(reference.currentCompactIndex == 0)
    }

    // MARK: Contract details

    @Test("Each step is reported before the resolver is asked for the next page")
    func stepsInterleaveWithResolverCalls() {
        let scenario = Scenario(
            pages: [.pending("a"), .loaded("k"), .pending("b", "s1"), .pending("c"), .pending("d")],
            currentIndex: 0,
            tables: ["s0": ["a": .direct("a"), "d": .loose("k")], "s1": ["b": .direct("b", in: "s1")]],
            ready: ["s0"]
        )
        let recorder = Recorder()
        var rewired = Rewired(articles: scenario.pages, currentCompactIndex: 0, recorder: recorder)
        let changed = rewired.fillPendingArticles(from: scenario.sourceProvider(recorder))
        #expect(changed)
        #expect(recorder.events == [
            "ask s0:a", "lookup s0 a", "log 📖 Loaded pending article: a from s0",
            "ask s1:b",
            "ask s0:c", "lookup s0 c", "log ⚠️ Word not found: c in s0",
            "ask s0:d", "lookup s0 d", "log 📖 Pending article d found k, already shown; dropped",
        ])
    }

    @Test("The page type is free: plain values work")
    func genericPage() {
        // Negative numbers are pending; resolving gives the absolute value,
        // and -9 has no content (it becomes 0).
        var steps: [PendingPageResolution.Step<Int>] = []
        let result = PendingPageResolution.resolve(
            [-1, 1, -2, -9, -1], currentIndex: 4,
            id: { $0 },
            isPending: { $0 < 0 },
            resolve: { $0 == -9 ? .missing(0) : .found(-$0) },
            onStep: { steps.append($0) }
        )
        #expect(result == PendingPageResolution.Result(pages: [1, 2, 0], currentIndex: 2, didChange: true))
        #expect(steps == [
            .dropped(index: 0, pending: -1, resolved: 1),
            .filled(index: 2, pending: -2, page: 2),
            .markedMissing(index: 3, pending: -9),
            .dropped(index: 4, pending: -1, resolved: 1),
        ])
    }

    @Test("A variant that searches the list as it was on entry gives a different answer")
    func sensitivityToSnapshotCheck() {
        let scenario = Scenario(pages: [.pending("ran"), .pending("running"), .loaded("x")], currentIndex: 2,
                                tables: ["s0": ["ran": .loose("run"), "running": .loose("run")]])

        let recorder = Recorder()
        var reference = Reference(articles: scenario.pages, currentCompactIndex: 2, recorder: recorder)
        let changed = reference.fillPendingArticles(from: scenario.sourceProvider(recorder))
        #expect(changed)

        let (actual, _, _) = Self.run(scenario)
        #expect(actual.pages == reference.articles)
        #expect(actual.currentIndex == reference.currentCompactIndex)
        #expect(actual.pages.map(\.id) == ["s0:run", "s0:x"])
        #expect(actual.currentIndex == 1)

        let wrong = resolveCheckingSnapshot(scenario.pages, currentIndex: 2, resolve: Self.resolver(scenario))
        #expect(wrong.pages != reference.articles)
        #expect(wrong.pages.map(\.id) == ["s0:run", "s0:run", "s0:x"])
        #expect(wrong.currentIndex == 2)
    }

    private static func kind(_ step: Step) -> String {
        switch step {
        case .filled(let index, _, _): return "filled \(index)"
        case .dropped(let index, _, _): return "dropped \(index)"
        case .markedMissing(let index, _): return "markedMissing \(index)"
        }
    }

    // MARK: Differential

    @Test("Matches a transcription of the original pending-page code on generated inputs")
    func differential() {
        var generator = Generator(seed: 0x5EED_9A6E)
        var coverage = Coverage()
        var compared = 0
        var wrongVariantDiffered = 0

        for round in 0..<600 {
            let scenario = generator.scenario()

            let expectedRecorder = Recorder()
            var reference = Reference(articles: scenario.pages, currentCompactIndex: scenario.currentIndex,
                                      recorder: expectedRecorder)
            let expectedReturn = reference.fillPendingArticles(from: scenario.sourceProvider(expectedRecorder))

            let actualRecorder = Recorder()
            var rewired = Rewired(articles: scenario.pages, currentCompactIndex: scenario.currentIndex,
                                  recorder: actualRecorder)
            let actualReturn = rewired.fillPendingArticles(from: scenario.sourceProvider(actualRecorder))

            #expect(rewired.articles == reference.articles, "round \(round): \(scenario)")
            #expect(rewired.currentCompactIndex == reference.currentCompactIndex, "round \(round): \(scenario)")
            #expect(actualReturn == expectedReturn, "round \(round): \(scenario)")
            // Source requests, lookups and log lines, in one interleaved order.
            #expect(actualRecorder.events == expectedRecorder.events, "round \(round): \(scenario)")

            // A pass that handles nothing must leave the inputs as they are.
            if !expectedReturn {
                #expect(reference.articles == scenario.pages, "round \(round)")
                #expect(reference.currentCompactIndex == scenario.currentIndex, "round \(round)")
            }

            let wrong = resolveCheckingSnapshot(scenario.pages, currentIndex: scenario.currentIndex,
                                                resolve: Self.resolver(scenario))
            if wrong.pages != reference.articles || wrong.currentIndex != reference.currentCompactIndex {
                wrongVariantDiffered += 1
            }

            coverage.record(scenario, steps: rewired.steps, pages: rewired.articles,
                            currentIndex: rewired.currentCompactIndex)
            compared += 1
        }

        #expect(compared == 600)
        for counter in coverage.counters {
            #expect(counter.count > 0, "no generated input reached \(counter.name)")
        }
        // The generated inputs alone are enough to tell the wrong variant apart.
        #expect(wrongVariantDiffered > 0)
    }
}
