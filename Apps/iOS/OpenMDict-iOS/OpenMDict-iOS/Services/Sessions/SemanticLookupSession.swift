//
//  SemanticLookupSession.swift
//  OpenMDict-iOS
//
//  M15 Phase 1, Step 1.3 — drop-in alternate session driving the search
//  bar's `语义` scope. Conforms to LookupSessionProtocol so
//  WordListViewController can swap between this and the spelling-scope
//  SpellingLookupSession by switching `searchSession`.
//
//  Behavioral differences vs. SpellingLookupSession:
//
//    - `results` is populated by SemanticSearchService.relatedKeywords,
//      not by MDict prefix lookup.
//    - `lemmaResults` is always empty — semantic neighbors already collapse
//      morphological variants via the service's lemma dedup, no separate
//      "related forms" section to surface.
//    - `suggestions` is populated only when the semantic compute returns
//      weak results (few matches). The Levenshtein fuzzy logic from the
//      spelling scope is invoked as a typo fallback — a query that doesn't
//      land near anything semantically is more often a misspelling than an
//      exotic word. WordListVC then renders these under the same
//      `.spellingSuggestions` section the user already sees in the spelling
//      scope.
//    - Phase 2 (Option C, post-`neighbors-bench`) replaced the per-dict
//      vector cache with on-demand `NLEmbedding.neighbors` + dict.lookup
//      filter. Per-query cost is now ~10–50 ms (vs 100–500 ms in Phase 1)
//      so the previous per-phase status copy ("Loading X…", "Computing
//      matches…") was retired — the only step slow enough to still warrant
//      a status line is the Levenshtein spelling fallback, which is set
//      explicitly below.
//

import Foundation
import PadReaderCore
import Combine
import OpenMDict
import OpenMDictKit
import PadReaderUI

/// Lookup session for the `语义` scope. Drives the same publisher surface as
/// SpellingLookupSession but powered by NLEmbedding cosine similarity rather than
/// MDict prefix/lemma/fuzzy matching.
@MainActor
final class SemanticLookupSession: QuerySessionBase<SearchContext>, LookupSessionProtocol {

    // MARK: - Inputs

    private var tier: RelatedWordsTier

    // MARK: - Outputs

    @Published private(set) var results: [WordDisplayItem] = []
    /// Always empty for semantic — included to satisfy LookupSessionProtocol.
    @Published private(set) var lemmaResults: [WordDisplayItem] = []
    /// Populated only when the semantic compute returns weak results
    /// (see `spellingFallbackCountThreshold` / `spellingFallbackSimThreshold`
    /// below) — typo-shaped queries get Levenshtein-distance fuzzy
    /// suggestions surfaced alongside whatever weak semantic matches
    /// we did find.
    @Published private(set) var suggestions: [String] = []

    /// Status copy ("Checking spelling…") surfaced by WordListVC in the
    /// searching empty state. Only the spelling-fallback branch sets it now
    /// — the main NLEmbedding compute is fast enough (sub-50ms typical) that
    /// no per-phase narration is useful. Cleared to nil when the pipeline
    /// settles.
    @Published private(set) var statusMessage: String? = nil

    // MARK: - Protocol Publisher Accessors

    var resultsPublisher: AnyPublisher<[WordDisplayItem], Never> { $results.eraseToAnyPublisher() }
    var lemmaResultsPublisher: AnyPublisher<[WordDisplayItem], Never> { $lemmaResults.eraseToAnyPublisher() }
    var suggestionsPublisher: AnyPublisher<[String], Never> { $suggestions.eraseToAnyPublisher() }
    var statusMessagePublisher: AnyPublisher<String?, Never> { $statusMessage.eraseToAnyPublisher() }

    // MARK: - State

    private var cancellables = Set<AnyCancellable>()

    // MARK: - Init

    init() {
        self.tier = RelatedWordsTier.current
        super.init(context: .none, queryDebounceMilliseconds: LookupPipelineConfig.queryDebounceMs)
        subscribeToSettingsChanges()
    }

    // MARK: - Search

    /// Trigger a single semantic search. The base has cancelled the in-flight
    /// previous one — semantic compute is too expensive to run multiple
    /// overlapping queries.
    ///
    /// Important: this method is entered AFTER the debounce gate, so by the
    /// time we're here the user has paused typing and a new query is about
    /// to be submitted to the heavy semantic pipeline. We aggressively clear
    /// prior `results` / `suggestions` right at the top so WordListVC's
    /// empty-state logic flips to the loading spinner immediately, instead
    /// of leaving the stale previous-query rows on screen for the multi-
    /// hundred-millisecond (or multi-second on first preload) compute window.
    /// The spelling pipeline is fast enough that this aggressive clear isn't
    /// needed there — only semantic.
    override func search(query: String, context: SearchContext) -> Task<Void, Never>? {
        let tier = tier

        guard let trimmed = QueryChange.searchTerm(for: query) else {
            results = []
            suggestions = []
            isSettled = true
            return nil
        }

        // Resolve readers + display metadata on MainActor. Captured as
        // a Sendable tuple struct so the detached search can build display items.
        let dictInfos: [DictInfo] = Self.dictInfos(from: context)
        guard !dictInfos.isEmpty else {
            results = []
            suggestions = []
            isSettled = true
            return nil
        }

        let contextLabel: String
        switch context {
        case .group(let g):      contextLabel = "group '\(g.name)'"
        case .dictionary(let d): contextLabel = "dict '\(d.loggingTitle)'"
        case .none:              contextLabel = "none"
        }
        print("🧠 Semantic '\(trimmed)' in \(contextLabel) (K=\(tier.k), floor=\(tier.floor))")

        // Drop prior-query state on the floor before the compute begins.
        // updateEmptyState() will then see empty results + empty suggestions +
        // isSettled=false and render the spinner overlay until the task
        // below assigns new values.
        results = []
        suggestions = []
        isSettled = false
        // No phase narration to start — the spelling-fallback branch is the
        // only step that sets a non-nil status now.
        statusMessage = nil

        return Task { [dictInfos] in
            // Build a id→display-name lookup once so the background mapping
            // doesn't need to touch MainActor MDict objects.
            let nameById = Dictionary(uniqueKeysWithValues: dictInfos.map { ($0.dictId, $0.dictName) })
            // Pass our app-level dict ids to the service so result.dictId
            // round-trips back to the same key we use for WordDisplayItem.
            // Don't let the service rederive ids from headerSHA256, because
            // not all MDicts in this app use SHA256-based ids (some bundled /
            // preset paths use the filename-derived MDict.id).
            let dictRefs = dictInfos.map {
                SemanticDictRef(id: $0.dictId, reader: $0.reader)
            }

            let matches = await SemanticSearchService.shared.relatedKeywords(
                query: trimmed, in: dictRefs, tier: tier
            )

            guard !Task.isCancelled else { return }

            let items: [WordDisplayItem] = matches.map { m in
                WordDisplayItem(
                    word: m.key,
                    dictId: m.dictId,
                    dictName: nameById[m.dictId] ?? ""
                )
            }

            // Spelling-fallback evaluation. When the semantic compute returns
            // fewer than `spellingFallbackThreshold` matches, the query is
            // most likely a typo or extremely niche — NLEmbedding's neighborhood
            // is thin. Borrow the spelling scope's Levenshtein-distance suggestion
            // logic and surface typo fixes in the same `spellingSuggestions`
            // section the user already understands.
            //
            // Top cosine similarity is logged for diagnostics but no longer
            // gates the fallback — the per-match count is a cleaner signal
            // and avoids triggering fuzzy fallback for legitimate "common
            // word with sprawling-but-shallow neighborhood" queries.
            let topSim = matches.first?.similarity ?? 0
            let needsSpellingFallback = LookupStageGate(threshold: Self.spellingFallbackThreshold)
                .isBelowThreshold(matches.count)

            var spellingSuggestions: [String] = []
            if needsSpellingFallback {
                await MainActor.run { [weak self] in
                    self?.statusMessage = L10n.WordList.statusCheckingSpelling
                }
                let readers = dictInfos.map { $0.reader }
                // Filter out the query itself + every word already shown as a
                // semantic match — those would be confusing duplicates.
                var existingWords = Set(items.map { $0.word.lowercased() })
                existingWords.insert(trimmed.lowercased())
                spellingSuggestions = await computeSuggestionsInBackground(
                    readers: readers,
                    query: trimmed,
                    existingWords: existingWords
                )
            }

            guard !Task.isCancelled else { return }

            await MainActor.run { [weak self] in
                guard let self, !Task.isCancelled else { return }
                self.results = items
                self.suggestions = spellingSuggestions
                self.isSettled = true
                self.statusMessage = nil   // clear phase line — spinner is going away
                let suggestionSuffix = spellingSuggestions.isEmpty
                    ? ""
                    : " + \(spellingSuggestions.count) spelling fallback"
                if items.isEmpty {
                    print("🧠 Semantic: no matches (OOV or all below floor)\(suggestionSuffix) → settled")
                } else {
                    print("🧠 Semantic: \(items.count) matches (top sim \(String(format: "%.2f", topSim)))\(suggestionSuffix) → settled")
                }
            }
        }
    }

    /// Semantic-match count below which we additionally run the spelling-style
    /// fuzzy fallback. With the user-facing default tier at K=24, getting fewer
    /// than 8 matches means the NLEmbedding neighborhood is thin (typo, OOV,
    /// or extremely niche term) and the user is likely better helped by typo
    /// fixes than by squeezing more borderline semantic matches out.
    private static let spellingFallbackThreshold: Int = 8

    /// Listen for Settings.bundle changes to `semanticResultsCount`.
    private func subscribeToSettingsChanges() {
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: DispatchQueue.main)
            .compactMap { _ in RelatedWordsTier.current }
            .sink { [weak self] newTier in
                guard let self, newTier != tier else { return }
                tier = newTier
                searchAgain()
            }
            .store(in: &cancellables)
    }

    // MARK: - Context → reader tuples

    /// Sendable reader+name tuple snapshotted on MainActor so the background
    /// search task can build WordDisplayItems without re-entering MainActor.
    private struct DictInfo: Sendable {
        let reader: MDictReader
        let dictId: String
        let dictName: String
    }

    @MainActor
    private static func dictInfos(from context: SearchContext) -> [DictInfo] {
        switch context {
        case .dictionary(let dict):
            guard let reader = dict.reader else { return [] }
            return [DictInfo(reader: reader, dictId: dict.id, dictName: dict.preferredTitle)]
        case .group(let group):
            return group.active.compactMap { dict in
                guard let reader = dict.reader else { return nil }
                return DictInfo(reader: reader, dictId: dict.id, dictName: dict.preferredTitle)
            }
        case .none:
            return []
        }
    }

    // MARK: - Clearing

    /// Drops the results at once. The suggestions go with the search for the
    /// empty query, after the debounce; the status line stays until the next
    /// search that has something to look for.
    override func clearSearch() {
        results = []
        super.clearSearch()
    }
}
