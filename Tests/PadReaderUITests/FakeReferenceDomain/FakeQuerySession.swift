import Foundation
import PadReaderCore
import PadReaderUI

// The fake domain's search: one stage over the papers' titles, told where
// to search by scope ids only. What it finds are the domain's own values;
// the base of a session never looks at them.

extension FakeReferenceDomain {

    /// The papers in `scope` whose title contains `term`, in any case, in
    /// shelf order.
    static func papers(titled term: String, in scope: LookupScope) -> [Paper] {
        let ids = scope.sourceID.map { [$0] }
            ?? shelves.first { $0.id == scope.collectionID }?.boxIDs
            ?? []
        return ids
            .compactMap { id in boxes.first { $0.id == id } }
            .flatMap(\.papers)
            .filter { $0.title.localizedCaseInsensitiveContains(term) }
    }
}

/// A search with a single stage.
@MainActor
final class FakeQuerySession: QuerySessionBase<LookupScope?> {

    private(set) var found: [FakeReferenceDomain.Paper] = []

    init(queryDebounceMilliseconds: Int) {
        super.init(context: nil, queryDebounceMilliseconds: queryDebounceMilliseconds)
    }

    override func search(query: String, context: LookupScope?) -> Task<Void, Never>? {
        found = []
        guard let term = QueryChange.searchTerm(for: query), let context else {
            isSettled = true
            return nil
        }
        isSettled = false
        return Task { [weak self] in
            let papers = await Task.detached { FakeReferenceDomain.papers(titled: term, in: context) }.value
            guard let self, !Task.isCancelled else { return }
            found = papers
            isSettled = true
        }
    }

    override func clearSearch() {
        found = []
        super.clearSearch()
    }
}
