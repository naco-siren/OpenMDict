import Combine
import Testing
import PadReaderCore
@testable import PadReaderUI

/// Pins the pages a content provider's answers build: a page shows the
/// title the source gives, a loose match opens the entry found under a
/// label, every answer without content leaves the page waiting under the
/// key asked for, only a direct `.pending` answer titles it, and a
/// selection leads to the entry it names or to no page at all.
@MainActor
@Suite
struct PageContentProviderTests {

    // MARK: - Helpers

    private static let harbour = EntryReference(sourceID: "box-letters", key: "1923/07/12-harbour.txt")
    private static let alias = EntryReference(sourceID: "box-letters", key: "1923/07/12-harbour")

    /// Whether a page still waits for its content.
    nonisolated static func waits(_ page: PageItem) -> Bool {
        page.content == .pending
    }

    /// Opens `entry`'s page from `provider` into a fresh list.
    private static func openList(_ entry: EntryReference,
                                 from provider: FakePageContentProvider) -> OpenPages<PageItem> {
        var pages = OpenPages<PageItem>(limit: 5)
        _ = pages.push(provider.page(for: entry, sourceTitle: "Letters"), id: { $0.id },
                       phase: { Self.waits($0) ? .waiting : .shown }, resetsCurrent: true)
        return pages
    }

    /// One resolve pass over `pages`, asking `provider` again for every
    /// waiting page and filling it with the answer.
    private static func resolve(_ pages: inout OpenPages<PageItem>,
                                with provider: FakePageContentProvider) -> Bool {
        pages.resolvePending(
            id: { $0.id },
            isPending: { Self.waits($0) },
            resolve: { page in
                guard let answer = provider.pageContent(for: page.entry), answer.content != .pending else {
                    return nil
                }
                let filled = page.filled(with: answer)
                return answer.content.html != nil ? .found(filled) : .missing(filled)
            },
            onStep: { _ in }
        )
    }

    /// A provider that returns the answers it is given.
    @MainActor
    final class ScriptedProvider: PageContentProvider {
        var listing: ListedSource?
        var expectedSource = false
        var content: PageLookupResult?
        var selection: PageLookupResult?

        func listedSource(_ sourceID: String) -> ListedSource? { listing }
        func isSourceExpected(_ sourceID: String) -> Bool { expectedSource }
        func pageContent(for entry: EntryReference) -> PageLookupResult? { content }
        func resolveSelection(_ text: String, inSource sourceID: String) -> PageLookupResult? { selection }
        var libraryChanges: AnyPublisher<Void, Never> { Empty().eraseToAnyPublisher() }
        func sourceChanges(of sourceID: String) -> AnyPublisher<Void, Never> { Empty().eraseToAnyPublisher() }
    }

    // MARK: - Pages for an entry

    @Test("A page shows the paper's title, not its path")
    func pageShowsTitle() {
        let provider = FakePageContentProvider()

        let page = provider.page(for: Self.harbour, sourceTitle: "Letters")

        #expect(page.content.html?.contains("From the Harbour Office") == true)
        #expect(page.displayTitle == "From the Harbour Office")
        #expect(page.id == "box-letters:1923/07/12-harbour.txt")
        #expect(page.resolvedFrom == nil)
        #expect(page.sourceTitle == "Letters")
        #expect(page.origin == .opened)
    }

    @Test("A loose match opens the paper found, labelled with the path asked for")
    func looseMatchOpensPaperFound() {
        let provider = FakePageContentProvider()

        let page = provider.page(for: Self.alias, sourceTitle: "Letters")

        #expect(page.entry.key == "1923/07/12-harbour.txt")
        #expect(page.id == "box-letters:1923/07/12-harbour.txt")
        #expect(page.resolvedFrom == "1923/07/12-harbour")
        #expect(page.displayTitle == "1923/07/12-harbour → From the Harbour Office")
        #expect(page.content.html != nil)
        #expect(page.sourceTitle == "Letters")
        #expect(page.origin == .opened)
    }

    @Test("An unlisted box leaves the page waiting")
    func unlistedBoxLeavesPageWaiting() {
        let provider = FakePageContentProvider()
        provider.listed = [:]

        let page = provider.page(for: Self.harbour, sourceTitle: "Letters")

        #expect(page.content == .pending)
        #expect(page.title == nil)
        #expect(page.id == "box-letters:1923/07/12-harbour.txt")
        #expect(page.sourceTitle == "Letters")
        #expect(page.origin == .opened)
        #expect(provider.requests == [.content(Self.harbour)])
    }

    @Test("A closed box leaves the page waiting")
    func closedBoxLeavesPageWaiting() {
        let provider = FakePageContentProvider()
        provider.closed = ["box-letters"]

        let page = provider.page(for: Self.harbour, sourceTitle: "Letters")

        #expect(provider.pageContent(for: Self.harbour) == nil)
        #expect(page.content == .pending)
        #expect(page.title == nil)
        #expect(page.id == "box-letters:1923/07/12-harbour.txt")
        #expect(page.sourceTitle == "Letters")
    }

    @Test("A key the box lacks leaves the page waiting for its resolver")
    func missingKeyLeavesPageWaiting() {
        let provider = FakePageContentProvider()
        let missing = EntryReference(sourceID: "box-letters", key: "1999/no-such.txt")

        let page = provider.page(for: missing, sourceTitle: "Letters")

        #expect(provider.pageContent(for: missing)?.content == .notFound)
        #expect(page.content == .pending)
        #expect(page.title == nil)
        #expect(page.id == "box-letters:1999/no-such.txt")
        #expect(page.resolvedFrom == nil)
    }

    @Test("A deferred answer leaves the page waiting; asked again after the fetch, it fills with its title")
    func deferredAnswerFillsLater() {
        let provider = FakePageContentProvider()
        provider.defersContent = true
        var pages = Self.openList(Self.harbour, from: provider)
        #expect(pages.pages.map(\.id) == ["box-letters:1923/07/12-harbour.txt"])
        #expect(Self.waits(pages.pages[0]))

        #expect(Self.resolve(&pages, with: provider) == false)
        #expect(Self.waits(pages.pages[0]))

        provider.completeFetches()

        #expect(Self.resolve(&pages, with: provider) == true)
        #expect(pages.pages.count == 1)
        #expect(pages.pages[0].content.html != nil)
        #expect(pages.pages[0].displayTitle == "From the Harbour Office")
        #expect(pages.pages[0].id == "box-letters:1923/07/12-harbour.txt")

        let looseProvider = FakePageContentProvider()
        looseProvider.defersContent = true
        var loosePages = Self.openList(Self.alias, from: looseProvider)
        #expect(loosePages.pages.map(\.id) == ["box-letters:1923/07/12-harbour"])
        #expect(Self.resolve(&loosePages, with: looseProvider) == false)

        looseProvider.completeFetches()

        #expect(Self.resolve(&loosePages, with: looseProvider) == true)
        #expect(loosePages.pages.map(\.id) == ["box-letters:1923/07/12-harbour.txt"])
        #expect(loosePages.pages[0].content.html != nil)
        #expect(loosePages.pages[0].resolvedFrom == "1923/07/12-harbour")
        #expect(loosePages.pages[0].displayTitle == "1923/07/12-harbour → From the Harbour Office")
    }

    @Test("A deferred page shows its title while it waits")
    func deferredPageShowsTitle() {
        let provider = FakePageContentProvider()
        provider.defersContent = true

        let page = provider.page(for: Self.harbour, sourceTitle: "Letters")
        #expect(page.content == .pending)
        #expect(page.id == "box-letters:1923/07/12-harbour.txt")
        #expect(page.displayTitle == "From the Harbour Office")

        let alias = provider.page(for: Self.alias, sourceTitle: "Letters")
        #expect(alias.content == .pending)
        #expect(alias.title == nil)
        #expect(alias.id == "box-letters:1923/07/12-harbour")
        #expect(alias.resolvedFrom == nil)
    }

    @Test("A direct answer under another entry opens that entry's page without a label")
    func directAnswerUnderAnotherEntry() {
        let provider = ScriptedProvider()
        let guide = EntryReference(sourceID: "src", key: "guide/")
        let guideIndex = EntryReference(sourceID: "src", key: "guide/index.html")
        provider.content = PageLookupResult(entry: guideIndex, title: "Guide",
                                            content: .loaded(html: "<p>Guide</p>", css: nil))

        let page = provider.page(for: guide, sourceTitle: "S")
        #expect(page.id == "src:guide/index.html")
        #expect(page.resolvedFrom == nil)
        #expect(page.displayTitle == "Guide")
        #expect(page.sourceTitle == "S")
        #expect(page.content.html == "<p>Guide</p>")

        provider.content = PageLookupResult(entry: guideIndex, title: "Guide", content: .pending)

        let waiting = provider.page(for: guide, sourceTitle: "S")
        #expect(waiting.id == "src:guide/")
        #expect(waiting.content == .pending)
        #expect(waiting.title == nil)
        #expect(waiting.resolvedFrom == nil)
    }

    @Test("Only an unlabelled .pending answer for the entry asked for titles the waiting page")
    func onlyDirectPendingAnswerTitles() {
        let provider = ScriptedProvider()
        let notes = EntryReference(sourceID: "src", key: "notes/a.txt")

        provider.content = PageLookupResult(entry: notes, title: "T", content: .pending)
        let titled = provider.page(for: notes, sourceTitle: "S")
        #expect(titled.id == "src:notes/a.txt")
        #expect(titled.content == .pending)
        #expect(titled.title == "T")
        #expect(titled.resolvedFrom == nil)

        provider.content = PageLookupResult(entry: notes, title: "T", content: .notFound)
        let missing = provider.page(for: notes, sourceTitle: "S")
        #expect(missing.id == "src:notes/a.txt")
        #expect(missing.content == .pending)
        #expect(missing.title == nil)
        #expect(missing.resolvedFrom == nil)

        provider.content = PageLookupResult(entry: notes, title: "T", content: .pending,
                                            resolvedFrom: notes.key)
        let labelled = provider.page(for: notes, sourceTitle: "S")
        #expect(labelled.id == "src:notes/a.txt")
        #expect(labelled.content == .pending)
        #expect(labelled.title == nil)
        #expect(labelled.resolvedFrom == nil)
    }

    // MARK: - Pages for a selection

    @Test("A selection leads to the paper it names, titled with its box")
    func selectionLeadsToPaper() {
        let provider = FakePageContentProvider()

        let exact = provider.page(forSelection: "A Reply in Winter", inSource: "box-letters")
        #expect(exact?.entry.key == "1931/01/02-reply.txt")
        #expect(exact?.sourceTitle == "Letters, 1920–1931")
        #expect(exact?.resolvedFrom == nil)
        #expect(exact?.displayTitle == "A Reply in Winter")
        #expect(exact?.content.html != nil)
        #expect(exact?.origin == .opened)

        let loose = provider.page(forSelection: "a reply in winter", inSource: "box-letters")
        #expect(loose?.entry.key == "1931/01/02-reply.txt")
        #expect(loose?.resolvedFrom == "a reply in winter")
        #expect(loose?.displayTitle == "a reply in winter → A Reply in Winter")
    }

    @Test("A selection that names nothing gives nil; an unlisted box is not asked")
    func selectionThatNamesNothing() {
        let provider = FakePageContentProvider()
        #expect(provider.page(forSelection: "Minutes of a Meeting", inSource: "box-letters") == nil)

        let unlisted = FakePageContentProvider()
        unlisted.listed = [:]
        #expect(unlisted.page(forSelection: "A Reply in Winter", inSource: "box-letters") == nil)
        #expect(unlisted.requests == [.listed("box-letters")])
    }

    @Test("A selection answered .notFound gives nil")
    func selectionAnsweredNotFound() {
        let provider = ScriptedProvider()
        let entry = EntryReference(sourceID: "src", key: "notes/a.txt")
        provider.listing = ListedSource(title: "S", instance: 1, readiness: .ready)
        provider.selection = PageLookupResult(entry: entry, content: .notFound)

        #expect(provider.page(forSelection: "Notes", inSource: "src") == nil)

        provider.selection = PageLookupResult(entry: entry, title: "Notes", content: .loaded(html: "<p>n</p>", css: nil))

        let page = provider.page(forSelection: "Notes", inSource: "src")
        #expect(page?.id == "src:notes/a.txt")
        #expect(page?.sourceTitle == "S")
        #expect(page?.displayTitle == "Notes")
        #expect(page?.content.html == "<p>n</p>")
    }

    // MARK: - Listed sources

    @Test("A listed source carries the instance and readiness the provider reports")
    func listedSourceCarriesInstanceAndReadiness() {
        let provider = FakePageContentProvider()
        let letters = provider.listedSource("box-letters")
        #expect(letters?.title == FakeReferenceDomain.letters.title)
        #expect(letters?.instance == 1)
        #expect(letters?.readiness == .ready)

        provider.replace("box-letters")
        #expect(provider.listedSource("box-letters")?.instance == 2)
        #expect(provider.listedSource("box-ledgers")?.instance == 1)

        provider.closed = ["box-letters"]
        #expect(provider.listedSource("box-letters")?.readiness == .opening)

        provider.closed = []
        provider.failed = ["box-letters"]
        #expect(provider.listedSource("box-letters")?.readiness == .failed)
        #expect(provider.listedSource("box-ledgers")?.readiness == .ready)

        provider.listed["box-letters"] = nil
        #expect(provider.listedSource("box-letters") == nil)
    }

    @Test("Repeated listings of the same instance give one value")
    func repeatedListingsGiveOneInstance() {
        let provider = FakePageContentProvider()
        let instances = (0..<3).compactMap { _ in provider.listedSource("box-letters")?.instance }
        #expect(instances.count == 3)
        #expect(Set(instances).count == 1)
        #expect(provider.requests == Array(repeating: .listed("box-letters"), count: 3))
    }
}
