//
//  QuerySessionBase.swift
//  PadReaderUI
//
//  What every search behind a query field shares: holding the query and
//  what is searched, deciding when to search, and saying whether the
//  search has finished.
//
//  Why: a search runs some time after the user stops typing, never twice
//  for the same input, and replaces the one before it. Its "settled" flag
//  drives a progress indicator, so setting the query to the text it holds
//  must not clear the flag, or the indicator would spin for ever. Those
//  rules are easy to get subtly wrong and have nothing to do with what is
//  searched.
//
//  How the search is done stays with the subclass: how many stages it has,
//  what it publishes after each, and which rows it finds. The base holds
//  no rows and assumes nothing about them.
//

import Combine
import Foundation
import PadReaderCore

/// One search behind a query field. An app subclasses it and overrides
/// `search(query:context:)`.
///
/// `Context` says what is searched, in the app's own terms: a scope of ids
/// or live objects. Its `==` decides whether setting a context searches
/// again. Setting one equal to the last changes `currentContext` only: the
/// following searches still get the first of the equal values.
@MainActor
open class QuerySessionBase<Context: Equatable> {

    /// Whether the search has finished; a list shows progress while it is
    /// `false` and nothing was found yet.
    ///
    /// The base clears it when the query changes to a text that is not
    /// empty, and sets it in `clearSearch()`. A different context and
    /// `searchAgain()` leave it alone. The subclass sets it on every way a
    /// search can end, except by being cancelled. A running search goes on
    /// until the next one starts, so it may still settle the session after
    /// the query has changed. Only the session writes the flag. Each write
    /// is published, also one that changes nothing.
    @Published public var isSettled = true

    /// `isSettled` on subscription and each time it is set.
    public var isSettledPublisher: AnyPublisher<Bool, Never> { $isSettled.eraseToAnyPublisher() }

    /// What the running search is doing, for a list to show while nothing
    /// is found yet. Nil, as it is at the start, says nothing. Only the
    /// session writes it; the base leaves it alone.
    @Published public var statusMessage: String?

    /// `statusMessage` on subscription and each time it is set.
    public var statusMessagePublisher: AnyPublisher<String?, Never> { $statusMessage.eraseToAnyPublisher() }

    private let querySubject = CurrentValueSubject<String, Never>("")
    private let contextSubject: CurrentValueSubject<Context, Never>
    /// Sends to search again with the same query and context.
    private let repeatSubject = CurrentValueSubject<Void, Never>(())

    private var inputs: AnyCancellable?
    /// What the latest `search(query:context:)` returned.
    private var searchTask: Task<Void, Never>?

    /// The first search runs once `queryDebounceMilliseconds` have passed,
    /// with the query and context set by then, the empty query included.
    ///
    /// - Parameters:
    ///   - context: What is searched until `setContext(_:)` is called.
    ///   - queryDebounceMilliseconds: How long the query must stay
    ///     unchanged before it is searched. The wait runs on the main run
    ///     loop's default mode, so it does not end while a list scrolls.
    public init(context: Context, queryDebounceMilliseconds: Int) {
        contextSubject = CurrentValueSubject(context)
        inputs = Publishers.CombineLatest3(
            querySubject
                .debounce(for: .milliseconds(queryDebounceMilliseconds), scheduler: RunLoop.main)
                .removeDuplicates(),
            contextSubject
                .removeDuplicates(),
            repeatSubject
        )
        .sink { [weak self] query, context, _ in
            guard let self else { return }
            searchTask?.cancel()
            searchTask = search(query: query, context: context)
        }
    }

    // MARK: - Input

    /// The query as last set, which a search may not have started for yet.
    public var currentQuery: String { querySubject.value }

    /// The context as last set.
    public var currentContext: Context { contextSubject.value }

    /// Sets the query. The text it already holds is ignored, so a caller
    /// can mirror a text field into the session at any time.
    ///
    /// A text that returns to the one last searched before the wait is over
    /// starts no search. The flag then stays cleared until a search sets it:
    /// one still running, or one that something else starts.
    public func updateQuery(_ query: String) {
        switch QueryChange.decide(new: query, current: querySubject.value) {
        case .ignore:
            return
        case .send(let unsettles):
            if unsettles {
                isSettled = false
            }
            querySubject.send(query)
            queryDidChange()
        }
    }

    /// Sets what is searched. A context that differs from the last searches
    /// again at once, for the query last searched; before the first search
    /// it only takes the place of the last.
    public func setContext(_ context: Context) {
        contextSubject.send(context)
    }

    /// Empties the query, cancels the task of the running search and
    /// settles. A subclass that also drops what it found overrides this: it
    /// drops that first and calls `super` last, so the flag is published
    /// after the rows are gone. Until it calls `super`, the session holds
    /// the old query.
    ///
    /// The empty query is searched after the usual wait, unless it is also
    /// the one last searched. Until then a different context and
    /// `searchAgain()` still search the text last searched, and setting
    /// that text again starts no search and leaves the flag cleared, as in
    /// `updateQuery(_:)`.
    open func clearSearch() {
        searchTask?.cancel()
        let hadQuery = !querySubject.value.isEmpty
        querySubject.send("")
        if hadQuery {
            queryDidChange()
        }
        isSettled = true
    }

    // MARK: - For subclasses

    /// Searches. Called on the main actor when the query has stopped
    /// changing, when a different context is set and after `searchAgain()`;
    /// never with the input of the call before, except by `searchAgain()`.
    ///
    /// An override clears `isSettled` if the search takes time and the list
    /// is to show progress, publishes what it finds, and sets `isSettled`
    /// when it is done, also when there is nothing to search for:
    /// `QueryChange.searchTerm(for:)` says when that is.
    ///
    /// - Parameters:
    ///   - query: The query as typed, possibly empty.
    ///   - context: What to search.
    /// - Returns: The task doing the rest of the search, which the base
    ///   cancels before the next call and in `clearSearch()`; `nil` when
    ///   there is none. The task checks for cancellation before it
    ///   publishes.
    open func search(query: String, context: Context) -> Task<Void, Never>? {
        preconditionFailure("A query session overrides search(query:context:)")
    }

    /// Called each time the query has changed, before the wait for further
    /// typing. An override drops what must not outlive the query it was
    /// found for. The base does nothing.
    open func queryDidChange() {}

    /// Searches again at once for the query last searched, for a subclass
    /// whose own settings decide what a search finds. Does nothing before
    /// the first search.
    public func searchAgain() {
        repeatSubject.send(())
    }
}
