import Combine
import Foundation
import PadReaderCore
import PadReaderUI

// The fake domain's search: one stage over the papers' titles, told where
// to search by scope ids only. What it finds are the domain's own values;
// the base of a session never looks at them, and a list sees them as rows.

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

extension FakeReferenceDomain {

    /// A found row that opens `paper` at its fragment.
    static func queryRow(_ paper: Paper, in box: Box) -> QueryRow {
        QueryRow(title: paper.title, sourceTitle: box.title, symbol: "doc.text",
                 action: .open(EntryReference(sourceID: box.id, key: paper.key), fragment: paper.fragment))
    }
}

/// A search with a single stage.
@MainActor
final class FakeQuerySession: QuerySessionBase<LookupScope?>, QuerySession {

    @Published private(set) var found: [FakeReferenceDomain.Paper] = []

    var sections: [QuerySection] { [Self.section(found)] }

    var sectionUpdates: AnyPublisher<QuerySection, Never> {
        $found.map { Self.section($0) }.eraseToAnyPublisher()
    }

    /// The papers as a list shows them, each with its place in the box.
    private static func section(_ papers: [FakeReferenceDomain.Paper]) -> QuerySection {
        QuerySection(id: "papers", title: "Papers", rows: papers.map { paper in
            let box = FakeReferenceDomain.boxes.first { $0.papers.contains(paper) }!
            return FakeReferenceDomain.queryRow(paper, in: box)
        })
    }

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

/// A session that finds what a test tells it to, in two stages: papers, and
/// terms to search for instead. Notes what a list asks of it.
@MainActor
final class ScriptedQuerySession: QuerySession {

    @Published var papers = QuerySection(id: "papers", title: "Papers", rows: [])
    @Published var terms = QuerySection(id: "terms", title: "Try instead", rows: [])
    @Published var isSettled = true
    @Published var statusMessage: String?

    private(set) var currentQuery = ""
    private(set) var queries: [String] = []
    private(set) var clearCount = 0

    init(query: String = "", papers rows: [QueryRow] = []) {
        currentQuery = query
        papers.rows = rows
    }

    func updateQuery(_ query: String) {
        guard query != currentQuery else { return }
        currentQuery = query
        queries.append(query)
    }

    func clearSearch() {
        currentQuery = ""
        clearCount += 1
    }

    var sections: [QuerySection] { [papers, terms] }
    var sectionUpdates: AnyPublisher<QuerySection, Never> { $papers.merge(with: $terms).eraseToAnyPublisher() }
    var isSettledPublisher: AnyPublisher<Bool, Never> { $isSettled.eraseToAnyPublisher() }
    var statusMessagePublisher: AnyPublisher<String?, Never> { $statusMessage.eraseToAnyPublisher() }
}
