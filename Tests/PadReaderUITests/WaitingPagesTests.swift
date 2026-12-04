import Foundation
import Testing
import PadReaderCore
@testable import PadReaderUI

/// Pins what becomes of waiting pages: which answer fills a page and under
/// which id, which pages are asked about and in what order, how a pass
/// fills, drops and marks them, and the text each fill step is logged
/// with.
@MainActor
@Suite
struct WaitingPagesTests {

    // MARK: - Helpers

    private static let letters = FakeReferenceDomain.letters
    private static let ledgers = FakeReferenceDomain.ledgers
    private static let reply = EntryReference(sourceID: "box-letters", key: "1931/01/02-reply.txt")
    private static let replyAlias = EntryReference(sourceID: "box-letters", key: "1931/01/02-reply")
    private static let harbour = EntryReference(sourceID: "box-letters", key: "1923/07/12-harbour.txt")
    private static let lost = EntryReference(sourceID: "box-letters", key: "1902/lost.txt")
    private static let folio = EntryReference(sourceID: "box-ledgers", key: "ledger-a/folio-003.txt")

    private static func waiting(_ entry: EntryReference, origin: PageOrigin = .opened) -> PageItem {
        PageItem(entry: entry, sourceTitle: "Shelf", origin: origin)
    }

    private static func loaded(_ entry: EntryReference) -> PageItem {
        PageItem(entry: entry, sourceTitle: "Shelf", content: .loaded(html: "<p>open</p>", css: nil))
    }

    private static func list(_ pages: [PageItem], currentIndex: Int = 0) -> OpenPages<PageItem> {
        var list = OpenPages<PageItem>(limit: 10)
        list.restore(pages, currentIndex: currentIndex)
        return list
    }

    /// The page an outcome carries and whether it was found.
    nonisolated static func unpack(_ outcome: WaitingPages.Outcome?) -> (page: PageItem, found: Bool)? {
        switch outcome {
        case .found(let page)?: return (page, true)
        case .missing(let page)?: return (page, false)
        case nil: return nil
        }
    }

    private static let body = PageContent.loaded(html: "<p>body</p>", css: nil)

    // MARK: - One answer

    @Test("A direct loaded answer fills the page in place, with the title it gives")
    func directAnswerFillsInPlace() throws {
        let page = Self.waiting(Self.reply, origin: .restored)
        let answer = PageLookupResult(entry: Self.reply, title: "A Reply in Winter", content: Self.body)

        let result = try #require(Self.unpack(WaitingPages.outcome(for: page, answer: answer)))
        #expect(result.found)
        #expect(result.page.id == page.id)
        #expect(result.page.content == Self.body)
        #expect(result.page.title == "A Reply in Winter")
        #expect(result.page.origin == .restored)
        #expect(result.page.resolvedFrom == nil)
    }

    @Test("A loose loaded answer gives the page found, labelled with what was asked")
    func looseAnswerOpensFoundPage() throws {
        let page = Self.waiting(Self.replyAlias, origin: .restored)
        let answer = PageLookupResult(entry: Self.reply, title: "A Reply in Winter", content: Self.body,
                                      resolvedFrom: Self.replyAlias.key)

        let result = try #require(Self.unpack(WaitingPages.outcome(for: page, answer: answer)))
        #expect(result.found)
        #expect(result.page.id == PageItem.pageID(sourceID: Self.reply.sourceID, key: Self.reply.key))
        #expect(result.page.entry == Self.reply)
        #expect(result.page.resolvedFrom == Self.replyAlias.key)
        #expect(result.page.sourceTitle == "Shelf")
        #expect(result.page.origin == .restored)
    }

    @Test("A not-found answer marks the page under the id it waited under")
    func notFoundKeepsTheAskedID() throws {
        let page = Self.waiting(Self.replyAlias)
        let direct = PageLookupResult(entry: Self.replyAlias, content: .notFound)
        let elsewhere = PageLookupResult(entry: Self.reply, content: .notFound,
                                         resolvedFrom: Self.replyAlias.key)

        for answer in [direct, elsewhere] {
            let result = try #require(Self.unpack(WaitingPages.outcome(for: page, answer: answer)))
            #expect(!result.found)
            #expect(result.page.id == page.id)
            #expect(result.page.entry == Self.replyAlias)
            #expect(result.page.content == .notFound)
            #expect(result.page.resolvedFrom == nil)
        }
    }

    @Test("Any other answer, or none, leaves the page waiting",
          arguments: [PageContent.pending, .unavailable, .loadFailed])
    func otherAnswersLeaveThePage(content: PageContent) {
        let page = Self.waiting(Self.reply)
        let answer = PageLookupResult(entry: Self.reply, title: "A Reply in Winter", content: content)
        #expect(WaitingPages.outcome(for: page, answer: answer) == nil)
        #expect(WaitingPages.outcome(for: page, answer: nil) == nil)
    }

    @Test("Only a pending page waits")
    func onlyPendingWaits() {
        let contents: [PageContent] = [.pending, Self.body, .notFound, .unavailable, .loadFailed]
        let waits = contents.map { WaitingPages.isWaiting(PageItem(entry: Self.reply, sourceTitle: "S", content: $0)) }
        #expect(waits == [true, false, false, false, false])
    }

    // MARK: - Reading the answers

    @Test("Answers are read for the waiting, eligible pages only, front to back")
    func answersReadInOrder() throws {
        let provider = FakePageContentProvider()
        var notFound = Self.waiting(Self.lost)
        notFound.content = .notFound
        let pages = [Self.loaded(Self.harbour), Self.waiting(Self.reply), Self.waiting(Self.folio),
                     notFound, Self.waiting(Self.lost), Self.waiting(Self.harbour)]

        let answers = WaitingPages.answers(for: pages, where: { $0.entry.sourceID == Self.letters.id },
                                           provider: provider)

        #expect(provider.requests == [.content(Self.reply), .content(Self.lost), .content(Self.harbour)])
        #expect(answers.count == 4)
        let unpacked = answers.map { Self.unpack($0) }
        #expect(unpacked[0]?.found == true)
        #expect(unpacked[0]?.page.entry == Self.reply)
        #expect(unpacked[1] == nil)
        #expect(unpacked[2]?.found == false)
        #expect(unpacked[2]?.page.content == .notFound)
        #expect(unpacked[3]?.page.entry == Self.harbour)
    }

    // MARK: - The fill

    @Test("A fill replaces, drops a page found under an open id, and moves the index")
    func fillReplacesAndDrops() {
        let provider = FakePageContentProvider()
        let pages = [Self.waiting(Self.replyAlias), Self.loaded(Self.reply), Self.waiting(Self.folio),
                     Self.waiting(Self.lost)]
        var list = Self.list(pages, currentIndex: 2)
        var expected = list

        let answers = WaitingPages.answers(for: list.pages, where: { _ in true }, provider: provider)
        var steps: [WaitingPages.Step] = []
        let changed = WaitingPages.fill(&list, with: answers, onStep: { steps.append($0) })

        #expect(changed)
        #expect(list.pages.map(\.entry) == [Self.reply, Self.folio, Self.lost])
        #expect(list.pages.map(\.content) == [.loaded(html: "<p>open</p>", css: nil),
                                              .loaded(html: "<p>Accounts for March</p>", css: nil),
                                              .notFound])
        #expect(list.currentIndex == 1)
        #expect(steps.map { WaitingPages.describe($0) } == [
            "Waiting page 1931/01/02-reply found 1931/01/02-reply.txt, already shown; dropped",
            "Loaded waiting page: ledger-a/folio-003.txt from box-ledgers",
            "Key not found: 1902/lost.txt in box-letters",
        ])

        // The same as one pass that asks inside the resolver.
        var direct: [WaitingPages.Step] = []
        let directChanged = expected.resolvePending(
            id: { $0.id },
            isPending: WaitingPages.isWaiting,
            resolve: { WaitingPages.outcome(for: $0, answer: provider.pageContent(for: $0.entry)) },
            onStep: { direct.append($0) })
        #expect(directChanged == changed)
        #expect(expected == list)
        #expect(direct == steps)
    }

    @Test("A fill with no answer changes nothing")
    func fillWithoutAnswers() {
        let pages = [Self.waiting(Self.reply), Self.loaded(Self.harbour)]
        var list = Self.list(pages, currentIndex: 1)
        var steps = 0

        #expect(!WaitingPages.fill(&list, with: [nil], onStep: { _ in steps += 1 }))
        #expect(!WaitingPages.fill(&list, with: [], onStep: { _ in steps += 1 }))
        #expect(list == Self.list(pages, currentIndex: 1))
        #expect(steps == 0)
    }

    @Test("Content still on its way leaves its page waiting until it arrives, fetched once")
    func deferredContent() {
        let provider = FakePageContentProvider()
        provider.defersContent = true
        var list = Self.list([Self.waiting(Self.reply)])

        for _ in 0..<2 {
            let answers = WaitingPages.answers(for: list.pages, where: { _ in true }, provider: provider)
            #expect(answers.count == 1)
            #expect(answers[0] == nil)
            #expect(!WaitingPages.fill(&list, with: answers, onStep: { _ in }))
            #expect(list.pages[0].content == .pending)
        }

        provider.completeFetches()
        let answers = WaitingPages.answers(for: list.pages, where: { _ in true }, provider: provider)
        #expect(WaitingPages.fill(&list, with: answers, onStep: { _ in }))
        #expect(list.pages[0].content == .loaded(html: "<p>A Reply in Winter</p>", css: nil))
        #expect(provider.requests == Array(repeating: .content(Self.reply), count: 3))

        // Nothing was still being fetched: the next answer comes at once.
        let again = WaitingPages.answers(for: [Self.waiting(Self.reply)], where: { _ in true },
                                         provider: provider)
        #expect(Self.unpack(again[0])?.found == true)
    }

    // MARK: - Ending a wait without content

    private static func mixedList(currentIndex: Int = 0) -> OpenPages<PageItem> {
        list([waiting(reply), loaded(harbour), waiting(folio), waiting(lost, origin: .restored)],
             currentIndex: currentIndex)
    }

    @Test("A failed source marks every page waiting on it, whatever its origin, in order")
    func markLoadFailed() {
        var list = Self.mixedList(currentIndex: 3)
        var marked: [PageItem] = []

        let changed = WaitingPages.markLoadFailed(&list, sourceID: Self.letters.id) { marked.append($0) }

        #expect(changed)
        #expect(marked.map(\.entry) == [Self.reply, Self.lost])
        #expect(marked.map(\.content) == [.pending, .pending])
        #expect(list.pages.map(\.content) == [.loadFailed, .loaded(html: "<p>open</p>", css: nil),
                                              .pending, .loadFailed])
        #expect(list.pages.map(\.origin) == [.opened, .opened, .opened, .restored])
        #expect(list.currentIndex == 3)

        marked = []
        #expect(!WaitingPages.markLoadFailed(&list, sourceID: Self.letters.id) { marked.append($0) })
        #expect(marked.isEmpty)
    }

    @Test("A gone source marks the opened pages waiting on it, and only those")
    func markSourceGone() {
        var list = Self.mixedList(currentIndex: 3)
        var marked: [PageItem] = []

        let changed = WaitingPages.markSourceGone(&list, sourceID: Self.letters.id) { marked.append($0) }

        #expect(changed)
        #expect(marked.map(\.entry) == [Self.reply])
        #expect(list.pages.map(\.content) == [.unavailable, .loaded(html: "<p>open</p>", css: nil),
                                              .pending, .pending])
        #expect(list.currentIndex == 3)

        var restoredOnly = Self.list([Self.waiting(Self.lost, origin: .restored)])
        #expect(!WaitingPages.markSourceGone(&restoredOnly, sourceID: Self.letters.id) { marked.append($0) })
        #expect(marked.count == 1)
    }

    @Test("Orphans are the pages still waiting on the source, and the index is limited")
    func removeOrphans() {
        var list = Self.mixedList(currentIndex: 3)
        _ = WaitingPages.markSourceGone(&list, sourceID: Self.letters.id) { _ in }

        let removed = WaitingPages.removeOrphans(&list, sourceID: Self.letters.id)

        #expect(removed.map(\.entry) == [Self.lost])
        #expect(list.pages.map(\.entry) == [Self.reply, Self.harbour, Self.folio])
        #expect(list.currentIndex == 2)

        #expect(WaitingPages.removeOrphans(&list, sourceID: Self.letters.id).isEmpty)
        #expect(list.currentIndex == 2)

        var two = Self.list([Self.waiting(Self.reply, origin: .restored), Self.waiting(Self.lost, origin: .restored)],
                            currentIndex: 1)
        #expect(WaitingPages.removeOrphans(&two, sourceID: Self.letters.id).map(\.entry) == [Self.reply, Self.lost])
        #expect(two.pages.isEmpty)
        #expect(two.currentIndex == 0)
    }

    // MARK: - Steps

    @Test("Each fill step has its log text, and only a missing step has a marked page")
    func stepTexts() {
        let pending = Self.waiting(Self.replyAlias)
        let found = Self.loaded(Self.reply)
        let dropped = WaitingPages.Step.dropped(index: 0, pending: pending, resolved: found)
        let filled = WaitingPages.Step.filled(index: 1, pending: pending, page: found)
        let missing = WaitingPages.Step.markedMissing(index: 2, pending: pending)

        #expect(WaitingPages.describe(dropped)
                == "Waiting page 1931/01/02-reply found 1931/01/02-reply.txt, already shown; dropped")
        #expect(WaitingPages.describe(filled) == "Loaded waiting page: 1931/01/02-reply from box-letters")
        #expect(WaitingPages.describe(missing) == "Key not found: 1931/01/02-reply in box-letters")

        #expect(WaitingPages.markedPage(dropped) == nil)
        #expect(WaitingPages.markedPage(filled) == nil)
        #expect(WaitingPages.markedPage(missing) == pending)
    }
}
