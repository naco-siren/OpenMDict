import Foundation
import PadReaderCore
import PadReaderUI

/// The archive as the paths that open pages ask for it. Its keys are paths
/// and its titles differ from them; a path asked for without its ".txt"
/// extension stands in for a loose match. It notes every question, in
/// order, and it can hold content back so that answers come in two steps.
@MainActor
final class FakePageContentProvider: PageContentProvider {

    enum Request: Equatable {
        case listed(String)
        case expected(String)
        case content(EntryReference)
        case selection(String, String)
    }

    /// Every question asked, in order.
    private(set) var requests: [Request] = []
    /// The boxes listed now, by id.
    var listed: [String: FakeReferenceDomain.Box] = [:]
    /// Listed boxes that cannot answer for content yet.
    var closed: Set<String> = []
    /// Unlisted boxes that may still join the archive.
    var expected: Set<String> = []
    /// Whether content is held back: the first answer for a paper is
    /// `.pending`, and its content comes once `completeFetches()` has run.
    var defersContent = false
    private var fetching: Set<String> = []
    private var fetched: Set<String> = []

    init(listing boxes: [FakeReferenceDomain.Box] = FakeReferenceDomain.boxes) {
        for box in boxes { listed[box.id] = box }
    }

    /// Every paper asked for while content was held back now has it.
    func completeFetches() {
        fetched.formUnion(fetching)
        fetching.removeAll()
    }

    func listedSource(_ sourceID: String) -> ListedSource? {
        requests.append(.listed(sourceID))
        return listed[sourceID].map { ListedSource(title: $0.title) }
    }

    func isSourceExpected(_ sourceID: String) -> Bool {
        requests.append(.expected(sourceID))
        return expected.contains(sourceID)
    }

    func pageContent(for entry: EntryReference) -> PageLookupResult? {
        requests.append(.content(entry))
        guard let box = listed[entry.sourceID], !closed.contains(box.id) else { return nil }
        if let paper = box.papers.first(where: { $0.key == entry.key }) {
            return PageLookupResult(entry: entry, title: paper.title, content: content(of: paper, in: box))
        }
        if let paper = box.papers.first(where: { $0.key == entry.key + ".txt" }) {
            return PageLookupResult(entry: EntryReference(sourceID: box.id, key: paper.key),
                                    title: paper.title, content: content(of: paper, in: box),
                                    resolvedFrom: entry.key)
        }
        return PageLookupResult(entry: entry, content: .notFound)
    }

    /// Selections name titles: an exact title leads to its paper, one that
    /// differs only in letter case is a loose match.
    func resolveSelection(_ text: String, inSource sourceID: String) -> PageLookupResult? {
        requests.append(.selection(text, sourceID))
        guard let box = listed[sourceID] else { return nil }
        if let paper = box.papers.first(where: { $0.title == text }) {
            return PageLookupResult(entry: EntryReference(sourceID: box.id, key: paper.key),
                                    title: paper.title, content: Self.loaded(paper))
        }
        if let paper = box.papers.first(where: { $0.title.lowercased() == text.lowercased() }) {
            return PageLookupResult(entry: EntryReference(sourceID: box.id, key: paper.key),
                                    title: paper.title, content: Self.loaded(paper), resolvedFrom: text)
        }
        return nil
    }

    private func content(of paper: FakeReferenceDomain.Paper, in box: FakeReferenceDomain.Box) -> PageContent {
        let id = PageItem.pageID(sourceID: box.id, key: paper.key)
        if defersContent, !fetched.contains(id) {
            fetching.insert(id)
            return .pending
        }
        return Self.loaded(paper)
    }

    private static func loaded(_ paper: FakeReferenceDomain.Paper) -> PageContent {
        .loaded(html: "<p>\(paper.title)</p>", css: nil)
    }
}
