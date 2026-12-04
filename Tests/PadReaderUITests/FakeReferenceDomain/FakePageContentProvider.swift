import Combine
import Foundation
import PadReaderCore
import PadReaderUI

/// The archive as the paths that open pages ask for it. Its keys are paths
/// and its titles differ from them; a path asked for without its ".txt"
/// extension stands in for a loose match. It notes every question, in
/// order, and it can hold content back so that answers come in two steps.
/// It also models a box that becomes ready later (`closed`, then
/// `sourceChanged`), one that cannot open (`failed`), one that is removed
/// (`listed[id] = nil`, then `libraryChanged()`), one replaced by another
/// instance (`replace`, then `libraryChanged()`), and content that arrives
/// later (`defersContent`, `completeFetches()`, then `sourceChanged`).
/// Asked again for a paper it is still fetching, it answers `.pending`
/// again without fetching twice.
@MainActor
final class FakePageContentProvider: PageContentProvider {

    enum Request: Equatable {
        case listed(String)
        case expected(String)
        case content(EntryReference)
        case selection(String, String)
        case changes(String)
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
    /// Listed boxes that cannot open: their readiness is `.failed`, and
    /// they answer no content.
    var failed: Set<String> = []
    /// The instance listed under each id: 1 until `replace` is called.
    private(set) var instances: [String: Int] = [:]
    private let library = PassthroughSubject<Void, Never>()
    private var changeSubjects: [String: PassthroughSubject<Void, Never>] = [:]

    init(listing boxes: [FakeReferenceDomain.Box] = FakeReferenceDomain.boxes) {
        for box in boxes { listed[box.id] = box }
    }

    /// Every paper asked for while content was held back now has it.
    func completeFetches() {
        fetched.formUnion(fetching)
        fetching.removeAll()
    }

    /// Another instance is listed under `boxID` after this call.
    func replace(_ boxID: String) {
        instances[boxID] = instance(of: boxID) + 1
    }

    /// Sends a library change.
    func libraryChanged() {
        library.send()
    }

    /// Sends a change of the instance listed under `boxID` now.
    func sourceChanged(_ boxID: String) {
        changes(of: boxID, instance: instance(of: boxID)).send()
    }

    /// Sends a change of an earlier instance listed under `boxID`.
    func sourceChanged(_ boxID: String, instance: Int) {
        changes(of: boxID, instance: instance).send()
    }

    func listedSource(_ sourceID: String) -> ListedSource? {
        requests.append(.listed(sourceID))
        return listed[sourceID].map { box in
            ListedSource(title: box.title, instance: instance(of: box.id),
                         readiness: failed.contains(box.id) ? .failed
                             : closed.contains(box.id) ? .opening : .ready)
        }
    }

    func isSourceExpected(_ sourceID: String) -> Bool {
        requests.append(.expected(sourceID))
        return expected.contains(sourceID)
    }

    func pageContent(for entry: EntryReference) -> PageLookupResult? {
        requests.append(.content(entry))
        guard let box = listed[entry.sourceID], !closed.contains(box.id), !failed.contains(box.id) else { return nil }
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

    var libraryChanges: AnyPublisher<Void, Never> {
        library.eraseToAnyPublisher()
    }

    func sourceChanges(of sourceID: String) -> AnyPublisher<Void, Never> {
        requests.append(.changes(sourceID))
        guard listed[sourceID] != nil else { return Empty().eraseToAnyPublisher() }
        return changes(of: sourceID, instance: instance(of: sourceID)).eraseToAnyPublisher()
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

    private func instance(of boxID: String) -> Int {
        instances[boxID] ?? 1
    }

    private func changes(of boxID: String, instance: Int) -> PassthroughSubject<Void, Never> {
        let key = "\(boxID)#\(instance)"
        if let subject = changeSubjects[key] { return subject }
        let subject = PassthroughSubject<Void, Never>()
        changeSubjects[key] = subject
        return subject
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
