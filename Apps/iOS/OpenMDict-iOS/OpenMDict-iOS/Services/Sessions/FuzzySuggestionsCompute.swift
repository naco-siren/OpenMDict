//
//  FuzzySuggestionsCompute.swift
//  OpenMDict-iOS
//
//  Shared Levenshtein-distance-based suggestion computation used by both
//  SpellingLookupSession (its terminal fuzzy-fallback stage) and
//  SemanticLookupSession (when the semantic compute returns weak results
//  — too few matches, or top cosine similarity below a threshold —
//  suggesting the query itself is misspelled).
//
//  Lives at file scope so both sessions can call it. Free function rather
//  than a static helper because there's nothing to hold; it's pure on
//  its inputs.
//

import Foundation
import OpenMDict
import OpenMDictKit
import PadReaderCore

/// Compute distance-ranked suggestions on a background thread.
///
/// `MDictReader` is `@unchecked Sendable` with thread safety guaranteed by
/// internal NSLock guards (BinaryReader.atomicRead, ResourceProvider.cacheLock).
/// `suggestions()` operates on immutable in-memory keyword data — no I/O, no
/// locks needed.
///
/// Each reader returns `[ScoredSuggestion]` (word + distance). This function
/// merges across readers, deduplicates case-insensitively keeping the min
/// distance per word, and returns globally distance-ranked results capped at
/// `LookupPipelineConfig.maxSuggestions`.
///
/// `existingWords` are lowercased forms that should be filtered out — typically
/// the caller's already-resolved results (direct matches, lemma forms, semantic
/// matches) that shouldn't reappear as fuzzy fallback rows.
@concurrent
nonisolated func computeSuggestionsInBackground(
    readers: [MDictReader],
    query: String,
    existingWords: Set<String>
) async -> [String] {
    // Collect from all readers, dedup case-insensitively keeping best (min) distance.
    var merge = RankedCandidateMerge(excluding: existingWords)

    for reader in readers {
        guard !Task.isCancelled else { return [] }
        for s in reader.suggestions(for: query, limit: LookupPipelineConfig.suggestionsPerReader) {
            merge.add(text: s.word, score: s.distance)
        }
    }

    guard !Task.isCancelled, !merge.isEmpty else { return [] }

    // Global rank: distance ascending, alphabetical for ties.
    return merge.ranked(limit: LookupPipelineConfig.maxSuggestions)
}
