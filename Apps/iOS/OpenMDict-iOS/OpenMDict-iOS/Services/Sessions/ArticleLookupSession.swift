//
//  ArticleLookupSession.swift
//  OpenMDict-iOS
//
//  M15 — drives the search bar's `词条内容` (article-content) scope.
//  Conforms to LookupSessionProtocol so WordListViewController swaps it in
//  exactly like SemanticLookupSession, by switching `searchSession`.
//
//  Structure mirrors SemanticLookupSession (a QuerySessionBase whose
//  search is one cancel-previous async task), with two differences:
//
//    - The compute backend is ArticleSearchService (CoreML query encode +
//      per-dict sidecar cosine scan) instead of NLEmbedding neighbors.
//    - Only dicts that are BOTH enabled (not userExcluded) AND finished
//      indexing (state == .indexed) are searched — they're the only ones
//      with a queryable `.semantic.idx` sidecar. This matches
//      WordListViewController.articleScopeFullyIndexed()'s filter, so the
//      scope only ever offers real search once those dicts are ready.
//
//  `lemmaResults` and `suggestions` are always empty: article search is a
//  semantic full-text match, so there's no morphological "related forms"
//  section and a Levenshtein spelling fallback would be off-register.
//  `statusMessage` uses the protocol's nil default — the searching spinner
//  (driven by isSettled) is enough feedback, including for the slow
//  first-query encoder build.
//

import Foundation
import PadReaderCore
import Combine
import OpenMDict
import OpenMDictKit
import PadReaderUI

@MainActor
final class ArticleLookupSession: QuerySessionBase<SearchContext>, LookupSessionProtocol {

    // MARK: - Outputs

    @Published private(set) var results: [WordDisplayItem] = []
    /// Always empty — article search has no morphological related-forms section.
    @Published private(set) var lemmaResults: [WordDisplayItem] = []
    /// Always empty — no spelling fallback for semantic full-text search.
    @Published private(set) var suggestions: [String] = []

    // MARK: - Protocol Publisher Accessors

    var resultsPublisher: AnyPublisher<[WordDisplayItem], Never> { $results.eraseToAnyPublisher() }
    var lemmaResultsPublisher: AnyPublisher<[WordDisplayItem], Never> { $lemmaResults.eraseToAnyPublisher() }
    var suggestionsPublisher: AnyPublisher<[String], Never> { $suggestions.eraseToAnyPublisher() }
    // statusMessage / statusMessagePublisher use the protocol's nil default.

    // MARK: - Init

    init() {
        super.init(context: .none, queryDebounceMilliseconds: LookupPipelineConfig.queryDebounceMs)
    }

    // MARK: - Search

    override func search(query: String, context: SearchContext) -> Task<Void, Never>? {
        guard let trimmed = QueryChange.searchTerm(for: query) else {
            results = []
            isSettled = true
            return nil
        }

        let infos = Self.dictInfos(from: context)
        guard !infos.isEmpty else {
            // No enabled+indexed dict in this context — nothing to search.
            results = []
            isSettled = true
            return nil
        }

        // Drop prior-query rows immediately so WordListVC flips to the
        // searching spinner during the compute window (the first query also
        // pays the one-time CoreML encoder build).
        results = []
        isSettled = false

        let refs = infos.map { $0.ref }
        let nameById = Dictionary(uniqueKeysWithValues: infos.map { ($0.ref.dictId, $0.dictName) })

        return Task { [refs, nameById, trimmed] in
            do {
                // Read the tier knob fresh each search so a change in the
                // overview's Results-per-dictionary setting takes effect on
                // the next query without any cross-screen plumbing.
                let matches = try await ArticleSearchService.shared.search(
                    query: trimmed, in: refs, topK: ArticleResultsTier.current.k
                )
                guard !Task.isCancelled else { return }
                let items: [WordDisplayItem] = matches.map { m in
                    WordDisplayItem(word: m.key, dictId: m.dictId, dictName: nameById[m.dictId] ?? "")
                }
                await MainActor.run { [weak self] in
                    guard let self, !Task.isCancelled else { return }
                    self.results = items
                    self.isSettled = true
                }
            } catch {
                print("❌ ArticleLookupSession: search '\(trimmed)' failed: \(error)")
                await MainActor.run { [weak self] in
                    guard let self, !Task.isCancelled else { return }
                    self.results = []
                    self.isSettled = true
                }
            }
        }
    }

    // MARK: - Context → searchable dict refs

    /// Sendable ref + display name, snapshotted on main. Only enabled
    /// (`!userExcluded`) AND fully-indexed (`state == .indexed`) dicts are
    /// included — they're the ones with a queryable sidecar.
    private struct DictInfo {
        let ref: ArticleDictRef
        let dictName: String
    }

    @MainActor
    private static func dictInfos(from context: SearchContext) -> [DictInfo] {
        let service = ArticleIndexService.shared

        func makeInfo(_ dict: MDict) -> DictInfo? {
            let snap = service.snapshot(for: dict.id)
            guard !snap.userExcluded, snap.state == .indexed else { return nil }
            guard let reader = dict.reader else { return nil }
            let sidecarURL = AppGroupPaths.articleSidecarCacheURL
                .appendingPathComponent("\(dict.id).semantic.idx", isDirectory: false)
            return DictInfo(
                ref: ArticleDictRef(dictId: dict.id, reader: reader, sidecarURL: sidecarURL),
                dictName: dict.preferredTitle
            )
        }

        switch context {
        case .dictionary(let dict):
            return makeInfo(dict).map { [$0] } ?? []
        case .group(let group):
            return group.active.compactMap(makeInfo)
        case .none:
            return []
        }
    }

    // MARK: - Clearing

    override func clearSearch() {
        results = []
        super.clearSearch()
    }
}
