//
//  LookupSessionProtocol.swift
//  OpenMDict-iOS
//
//  Abstracts the SpellingLookupSession interface so WordListViewController can be
//  driven by a mock session in tutorial mode.
//

import Foundation
import Combine
import OpenMDictKit
import PadReaderUI

/// Protocol for the lookup session consumed by WordListViewController.
///
/// The concrete `SpellingLookupSession` class conforms to this protocol. A mock
/// implementation can be created for tutorials with pre-populated data.
@MainActor
protocol LookupSessionProtocol: AnyObject {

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

    /// Whether the search pipeline has settled. Observe via `isSearchSettledPublisher`.
    var isSearchSettled: Bool { get }
    var isSearchSettledPublisher: AnyPublisher<Bool, Never> { get }

    /// Optional one-line "what phase is the pipeline in" message, shown by the
    /// VC beneath the title in the searching empty state. Sessions that don't
    /// have meaningful phase granularity (e.g. SpellingLookupSession, whose
    /// pipeline is fast enough that phase detail isn't useful) leave it nil
    /// via the default extension below.
    var statusMessage: String? { get }
    var statusMessagePublisher: AnyPublisher<String?, Never> { get }

    // MARK: - Inputs

    func updateQuery(_ query: String)
    func setContext(_ context: SearchContext)
    func setContext(group: MDicts)
    func setContext(dict: MDict)
    func clearSearch()

    // MARK: - State

    var currentQuery: String { get }
    var currentContext: SearchContext { get }
}

extension LookupSessionProtocol {
    /// Default: sessions without phase-granular reporting (i.e. the existing
    /// SpellingLookupSession and the tutorial mock) get a nil-only status
    /// stream. Concrete sessions that DO have phases override both members.
    var statusMessage: String? { nil }
    var statusMessagePublisher: AnyPublisher<String?, Never> {
        Just<String?>(nil).eraseToAnyPublisher()
    }
}

/// What the protocol asks for that PadReaderUI's query session base holds
/// under its own names, for the sessions built on it.
extension LookupSessionProtocol where Self: QuerySessionBase<SearchContext> {
    var isSearchSettled: Bool { isSettled }
    var isSearchSettledPublisher: AnyPublisher<Bool, Never> { $isSettled.eraseToAnyPublisher() }

    func setContext(group: MDicts) {
        setContext(.group(group))
    }

    func setContext(dict: MDict) {
        setContext(.dictionary(dict))
    }
}
