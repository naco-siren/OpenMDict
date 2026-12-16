//
//  LookupSessionProtocol.swift
//  OpenMDict-iOS
//
//  What OpenMDict's lookup sessions have in common beyond PadReaderUI's
//  QuerySession: three stages of words, published one by one, and the group
//  or dictionary they search. The word list is shown over it, so that the
//  tutorial can drive the list with a mock session.
//

import Foundation
import Combine
import PadReaderUI

/// A lookup session as the word list and the shells use it. Its three
/// published stages are the sections the list shows.
@MainActor
protocol LookupSessionProtocol: QuerySession {

    // MARK: - Observable Outputs

    /// Current search results. Observe via `resultsPublisher`.
    var results: [WordDisplayItem] { get }
    var resultsPublisher: AnyPublisher<[WordDisplayItem], Never> { get }

    /// Lemma-resolved related forms. Observe via `lemmaResultsPublisher`.
    var lemmaResults: [WordDisplayItem] { get }
    var lemmaResultsPublisher: AnyPublisher<[WordDisplayItem], Never> { get }

    /// Suggested words (fuzzy match). Observe via `suggestionsPublisher`.
    var suggestions: [String] { get }
    var suggestionsPublisher: AnyPublisher<[String], Never> { get }

    /// The section `results` is shown as.
    static func resultsSection(_ results: [WordDisplayItem]) -> QuerySection

    // MARK: - Context

    func setContext(_ context: SearchContext)
    var currentContext: SearchContext { get }
}

extension LookupSessionProtocol {
    static func resultsSection(_ results: [WordDisplayItem]) -> QuerySection {
        .searchResults(results)
    }

    var sections: [QuerySection] {
        [Self.resultsSection(results), .relatedForms(lemmaResults), .spellingSuggestions(suggestions)]
    }

    /// The three stages merged: each publishes at the moment and in the
    /// order the session sets it.
    var sectionUpdates: AnyPublisher<QuerySection, Never> {
        Publishers.Merge3(
            resultsPublisher.map { Self.resultsSection($0) },
            lemmaResultsPublisher.map { .relatedForms($0) },
            suggestionsPublisher.map { .spellingSuggestions($0) }
        )
        .eraseToAnyPublisher()
    }
}
