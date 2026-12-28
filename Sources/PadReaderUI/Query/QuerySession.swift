//
//  QuerySession.swift
//  PadReaderUI
//
//  What a query list needs from the search behind its field: the query,
//  the sections of rows found for it, whether the search has finished, and
//  a line saying what it is doing.
//
//  Why: the list draws the same way whatever is searched and however many
//  stages the search has. It knows a session only through this protocol,
//  so it can show the session of each scope in turn, and tests and
//  demonstrations can drive it with rows of their own. What is searched is
//  not part of it: an app sets that on its own sessions.
//

import Combine
import Foundation

/// The search behind a query field, as the list that shows it sees it.
///
/// `QuerySessionBase` gives a conforming subclass everything but the
/// sections. No member has a default: one that is written with the wrong
/// type would then compile and be ignored.
@MainActor
public protocol QuerySession: AnyObject {

    /// The query as last set.
    var currentQuery: String { get }

    /// Sets the query. The text it already holds changes nothing, so a list
    /// can mirror its field into the session at any time.
    func updateQuery(_ query: String)

    /// Empties the query and stops searching.
    func clearSearch()

    /// Every section the session can fill, in the order the list shows
    /// them, also those without rows now. Their ids and order never change.
    var sections: [QuerySection] { get }

    /// On subscription each of `sections`, in their order; then a section,
    /// with the rows it has from then on, each time its rows are set, also
    /// to equal ones. Emits on the main queue. The list draws each a
    /// main-queue turn later, so rows that are set in several steps are
    /// drawn in as many.
    var sectionUpdates: AnyPublisher<QuerySection, Never> { get }

    /// Whether the search for the query has finished.
    var isSettled: Bool { get }

    /// `isSettled` on subscription and each time it is set.
    var isSettledPublisher: AnyPublisher<Bool, Never> { get }

    /// What the running search is doing, for the list to show while nothing
    /// is found yet; nil when there is nothing to say.
    var statusMessage: String? { get }

    /// `statusMessage` on subscription and each time it is set.
    var statusMessagePublisher: AnyPublisher<String?, Never> { get }
}
