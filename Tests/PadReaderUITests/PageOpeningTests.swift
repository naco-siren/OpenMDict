import Testing
@testable import PadReaderCore
@testable import PadReaderUI

/// Pins the two rules that change the list of open pages: `open` weighs a
/// page built afresh against the one open under its id, and `followLink`
/// moves an open page to the front unless asking again can help, builds a
/// page otherwise, and asks the provider every question before the list
/// changes. Titles shown come from the archive; keys stay the page ids.
@MainActor
@Suite
struct PageOpeningTests {

    // MARK: - Helpers

    private static let harbour = EntryReference(sourceID: "box-letters", key: "1923/07/12-harbour.txt")
    private static let alias = EntryReference(sourceID: "box-letters", key: "1923/07/12-harbour")
    private static let reply = EntryReference(sourceID: "box-letters", key: "1931/01/02-reply.txt")
    private static let folioA = EntryReference(sourceID: "box-ledgers", key: "ledger-a/folio-003.txt")
    private static let folioB = EntryReference(sourceID: "box-ledgers", key: "ledger-b/folio-117.txt")

    private static let harbourID = "box-letters:1923/07/12-harbour.txt"
    private static let aliasID = "box-letters:1923/07/12-harbour"
    private static let replyID = "box-letters:1931/01/02-reply.txt"
    private static let folioAID = "box-ledgers:ledger-a/folio-003.txt"
    private static let folioBID = "box-ledgers:ledger-b/folio-117.txt"

    /// The content the fake gives the harbour paper.
    private static let harbourHTML = "<p>From the Harbour Office</p>"

    /// A page as an earlier request left it open.
    private static func page(_ entry: EntryReference, _ content: PageContent,
                             sourceTitle: String = "Letters (open)",
                             origin: PageOrigin = .opened) -> PageItem {
        PageItem(entry: entry, sourceTitle: sourceTitle, content: content, origin: origin)
    }

    private static func loaded(_ html: String) -> PageContent {
        .loaded(html: html, css: nil)
    }

    /// A list holding `pages` as given, with `current` as its index.
    private static func list(_ pages: [PageItem], current: Int = 0, limit: Int = 5) -> OpenPages<PageItem> {
        var list = OpenPages<PageItem>(limit: limit)
        list.restore(pages, currentIndex: current)
        return list
    }

    /// Follows a link to `entry` and stores the changed list back, as a
    /// caller that keeps the list does.
    private static func follow(_ entry: EntryReference, in pages: inout OpenPages<PageItem>,
                               provider: any PageContentProvider,
                               resetsCurrent: Bool = true) -> PageOpening.Outcome {
        let followed = PageOpening.followLink(to: entry, in: pages, provider: provider,
                                              resetsCurrent: resetsCurrent)
        pages = followed.pages
        return followed.outcome
    }

    /// Whether a page still waits for its content.
    nonisolated static func waits(_ page: PageItem) -> Bool {
        page.content == .pending
    }

    /// Whether `requests` asks for any content.
    nonisolated static func asksForContent(_ requests: [FakePageContentProvider.Request]) -> Bool {
        requests.contains { request in
            if case .content = request { return true }
            return false
        }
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

    // MARK: - followLink

    @Test("Two anchors of one paper give one page")
    func twoAnchorsGiveOnePage() {
        let provider = FakePageContentProvider()
        let papers = FakeReferenceDomain.letters.papers
        var pages = OpenPages<PageItem>(limit: 5)

        let first = Self.follow(EntryReference(sourceID: "box-letters", key: papers[0].key),
                                in: &pages, provider: provider)
        #expect(pages.pages.map(\.id) == [Self.harbourID])
        #expect(pages.pages[0].content.html == Self.harbourHTML)
        #expect(pages.pages[0].displayTitle == "From the Harbour Office")
        #expect(pages.pages.map(\.origin) == [.opened])
        #expect(pages.currentIndex == 0)
        #expect(first.needsResolver == false)
        #expect(first.evicted == 0)
        #expect(first.page.id == Self.harbourID)
        #expect(first.page.content.html == Self.harbourHTML)
        #expect(first.page.origin == .opened)

        let second = Self.follow(EntryReference(sourceID: "box-letters", key: papers[1].key),
                                 in: &pages, provider: provider)
        #expect(pages.pages.map(\.id) == [Self.harbourID])
        #expect(pages.pages[0].content.html == Self.harbourHTML)
        #expect(pages.pages.map(\.origin) == [.opened])
        #expect(pages.currentIndex == 0)
        #expect(second.page.id == first.page.id)
        #expect(second.page.content.html == Self.harbourHTML)
        #expect(second.page.origin == .opened)
        #expect(second.evicted == 0)
        #expect(second.needsResolver == false)
        #expect(provider.requests == [.listed("box-letters"), .content(Self.harbour)])
    }

    @Test("A link to an open page that shows content moves it to the front without asking")
    func linkToShownPageMovesIt() {
        let provider = FakePageContentProvider()
        var pages = Self.list([Self.page(Self.reply, Self.loaded("<p>r</p>")),
                               Self.page(Self.harbour, Self.loaded("<p>h</p>"))], current: 1)

        let outcome = Self.follow(Self.harbour, in: &pages, provider: provider)

        #expect(pages.pages.map(\.id) == [Self.harbourID, Self.replyID])
        #expect(pages.pages.map(\.content) == [Self.loaded("<p>h</p>"), Self.loaded("<p>r</p>")])
        #expect(pages.pages.map(\.origin) == [.opened, .opened])
        #expect(pages.currentIndex == 0)
        #expect(outcome.page.id == Self.harbourID)
        #expect(outcome.page.content.html == "<p>h</p>")
        #expect(outcome.page.origin == .opened)
        #expect(outcome.needsResolver == false)
        #expect(outcome.evicted == 0)
        #expect(provider.requests.isEmpty)
    }

    @Test("A link to an open missing page asks again while its box is listed or expected")
    func linkToMissingPageAsksAgain() {
        let listed = FakePageContentProvider()
        var pages = Self.list([Self.page(Self.harbour, .notFound)])

        let filled = Self.follow(Self.harbour, in: &pages, provider: listed)

        #expect(pages.pages.map(\.id) == [Self.harbourID])
        #expect(pages.pages[0].content.html == Self.harbourHTML)
        #expect(pages.pages[0].sourceTitle == "Letters, 1920–1931")
        #expect(pages.pages.map(\.origin) == [.opened])
        #expect(pages.currentIndex == 0)
        #expect(filled.needsResolver == false)
        #expect(filled.evicted == 0)
        #expect(filled.page.id == Self.harbourID)
        #expect(filled.page.content.html == Self.harbourHTML)
        #expect(filled.page.origin == .opened)

        let expected = FakePageContentProvider()
        expected.listed = [:]
        expected.expected = ["box-letters"]
        var waiting = Self.list([Self.page(Self.harbour, .notFound)])

        let outcome = Self.follow(Self.harbour, in: &waiting, provider: expected)

        #expect(waiting.pages.map(\.id) == [Self.harbourID])
        #expect(Self.waits(waiting.pages[0]))
        #expect(waiting.pages[0].sourceTitle == "Letters (open)")
        #expect(waiting.pages[0].title == nil)
        #expect(waiting.pages.map(\.origin) == [.opened])
        #expect(waiting.currentIndex == 0)
        #expect(outcome.needsResolver == true)
        #expect(outcome.evicted == 0)
        #expect(outcome.page.id == Self.harbourID)
        #expect(Self.waits(outcome.page))
        #expect(outcome.page.origin == .opened)
    }

    @Test("A missing page of a box neither listed nor expected moves as it is")
    func missingPageOfAbsentBoxMoves() {
        for content in [PageContent.notFound, .loadFailed] {
            let provider = FakePageContentProvider()
            provider.listed = [:]
            var pages = Self.list([Self.page(Self.reply, Self.loaded("<p>r</p>")),
                                   Self.page(Self.harbour, content)], current: 1)

            let outcome = Self.follow(Self.harbour, in: &pages, provider: provider)

            #expect(pages.pages.map(\.id) == [Self.harbourID, Self.replyID])
            #expect(pages.pages.map(\.content) == [content, Self.loaded("<p>r</p>")])
            #expect(pages.pages[0].sourceTitle == "Letters (open)")
            #expect(pages.pages.map(\.origin) == [.opened, .opened])
            #expect(pages.currentIndex == 0)
            #expect(outcome.page.id == Self.harbourID)
            #expect(outcome.page.content == content)
            #expect(outcome.page.origin == .opened)
            #expect(outcome.needsResolver == false)
            #expect(outcome.evicted == 0)
            #expect(provider.requests == [.listed("box-letters"), .expected("box-letters")])
            #expect(!Self.asksForContent(provider.requests))
        }

        let provider = FakePageContentProvider()
        provider.listed = [:]
        var pages = Self.list([Self.page(Self.reply, Self.loaded("<p>r</p>")),
                               Self.page(Self.harbour, .unavailable)], current: 1)

        let outcome = Self.follow(Self.harbour, in: &pages, provider: provider)

        #expect(pages.pages.map(\.id) == [Self.harbourID, Self.replyID])
        #expect(pages.pages.map(\.content) == [.pending, Self.loaded("<p>r</p>")])
        #expect(pages.pages[0].sourceTitle == "Letters (open)")
        #expect(pages.pages.map(\.origin) == [.opened, .opened])
        #expect(pages.currentIndex == 0)
        #expect(outcome.page.id == Self.harbourID)
        #expect(Self.waits(outcome.page))
        #expect(outcome.page.origin == .opened)
        #expect(outcome.needsResolver == true)
        #expect(outcome.evicted == 0)
        #expect(provider.requests == [.listed("box-letters"), .content(Self.harbour)])
    }

    @Test("A retry found under another key leaves only that key's page")
    func looseRetryLeavesOnePage() {
        let provider = FakePageContentProvider()
        var pages = Self.list([Self.page(Self.alias, .notFound),
                               Self.page(Self.harbour, Self.loaded("<p>older</p>"))])

        let outcome = Self.follow(Self.alias, in: &pages, provider: provider)

        #expect(pages.pages.map(\.id) == [Self.harbourID])
        #expect(pages.pages[0].content.html == Self.harbourHTML)
        #expect(pages.pages[0].resolvedFrom == "1923/07/12-harbour")
        #expect(pages.pages[0].displayTitle == "1923/07/12-harbour → From the Harbour Office")
        #expect(pages.pages.map(\.origin) == [.opened])
        #expect(pages.currentIndex == 0)
        #expect(outcome.page.id == Self.harbourID)
        #expect(outcome.page.resolvedFrom == "1923/07/12-harbour")
        #expect(outcome.page.content.html == Self.harbourHTML)
        #expect(outcome.page.origin == .opened)
        #expect(outcome.needsResolver == false)
        #expect(outcome.evicted == 0)
    }

    @Test("A retry answered directly under another key leaves only that key's page, unlabelled")
    func directRetryUnderAnotherKeyLeavesOnePage() {
        let provider = PageContentProviderTests.ScriptedProvider()
        provider.listing = ListedSource(title: "S", instance: 1, readiness: .ready)
        provider.expectedSource = true
        let guide = EntryReference(sourceID: "src", key: "guide/")
        let guideIndex = EntryReference(sourceID: "src", key: "guide/index.html")
        let notesA = EntryReference(sourceID: "src", key: "notes/a.txt")
        let notesB = EntryReference(sourceID: "src", key: "notes/b.txt")
        provider.content = PageLookupResult(entry: guideIndex, title: "Guide",
                                            content: Self.loaded("<p>Guide</p>"))
        var pages = Self.list([Self.page(notesA, Self.loaded("<p>a</p>"), origin: .restored),
                               Self.page(guide, .notFound),
                               Self.page(notesB, Self.loaded("<p>b</p>"))], current: 2)

        let outcome = Self.follow(guide, in: &pages, provider: provider, resetsCurrent: false)

        #expect(pages.pages.map(\.id) == ["src:guide/index.html", "src:notes/a.txt", "src:notes/b.txt"])
        #expect(!pages.pages.contains { $0.id == "src:guide/" })
        #expect(pages.pages.map(\.content) == [Self.loaded("<p>Guide</p>"), Self.loaded("<p>a</p>"),
                                               Self.loaded("<p>b</p>")])
        #expect(pages.pages.map(\.origin) == [.opened, .restored, .opened])
        #expect(pages.pages[0].resolvedFrom == nil)
        #expect(pages.pages[0].displayTitle == "Guide")
        #expect(pages.pages[0].sourceTitle == "S")
        #expect(pages.currentIndex == OpenPageIndex.afterRemoving(at: 1, current: 2, remainingCount: 2))
        #expect(pages.currentIndex == 1)
        #expect(outcome.page.id == "src:guide/index.html")
        #expect(outcome.page.resolvedFrom == nil)
        #expect(outcome.page.origin == .opened)
        #expect(outcome.needsResolver == false)
        #expect(outcome.evicted == 0)
    }

    @Test("A link into a box that is not listed is titled after an open page of that box, else the box id")
    func unlistedBoxTitle() {
        let provider = FakePageContentProvider()
        provider.listed = [:]
        var pages = Self.list([Self.page(Self.folioA, Self.loaded("<p>a</p>"), sourceTitle: "Shop Ledgers")])

        let titled = Self.follow(Self.folioB, in: &pages, provider: provider)

        #expect(pages.pages.map(\.id) == [Self.folioBID, Self.folioAID])
        #expect(pages.pages.map(\.content) == [.pending, Self.loaded("<p>a</p>")])
        #expect(pages.pages[0].sourceTitle == "Shop Ledgers")
        #expect(pages.pages.map(\.origin) == [.opened, .opened])
        #expect(pages.currentIndex == 0)
        #expect(titled.page.id == Self.folioBID)
        #expect(Self.waits(titled.page))
        #expect(titled.page.origin == .opened)
        #expect(titled.needsResolver == true)
        #expect(titled.evicted == 0)

        var other = Self.list([Self.page(Self.reply, Self.loaded("<p>r</p>"))])

        let untitled = Self.follow(Self.folioB, in: &other, provider: provider)

        #expect(other.pages.map(\.id) == [Self.folioBID, Self.replyID])
        #expect(other.pages.map(\.content) == [.pending, Self.loaded("<p>r</p>")])
        #expect(other.pages[0].sourceTitle == "box-ledgers")
        #expect(other.pages.map(\.origin) == [.opened, .opened])
        #expect(other.currentIndex == 0)
        #expect(untitled.page.id == Self.folioBID)
        #expect(Self.waits(untitled.page))
        #expect(untitled.page.origin == .opened)
        #expect(untitled.needsResolver == true)
        #expect(untitled.evicted == 0)
    }

    @Test("A link to an open waiting page asks for a resolver and does not ask for content")
    func linkToWaitingPageNeedsResolver() {
        let provider = FakePageContentProvider()
        var pages = Self.list([Self.page(Self.reply, Self.loaded("<p>r</p>"), origin: .restored),
                               Self.page(Self.harbour, .pending, origin: .restored)], current: 1)

        let outcome = Self.follow(Self.harbour, in: &pages, provider: provider)

        #expect(pages.pages.map(\.id) == [Self.harbourID, Self.replyID])
        #expect(pages.pages.map(\.content) == [.pending, Self.loaded("<p>r</p>")])
        #expect(pages.pages.map(\.origin) == [.opened, .restored])
        #expect(pages.currentIndex == 0)
        #expect(outcome.needsResolver == true)
        #expect(outcome.evicted == 0)
        #expect(outcome.page.id == Self.harbourID)
        #expect(Self.waits(outcome.page))
        #expect(outcome.page.origin == .opened)
        #expect(!Self.asksForContent(provider.requests))
    }

    // MARK: - open

    @Test("open keeps content against a waiting newcomer, takes a newcomer with content, and replaces a missing page")
    func openWeighsTheNewcomer() {
        var kept = Self.list([Self.page(Self.reply, Self.loaded("<p>r</p>")),
                              Self.page(Self.harbour, Self.loaded("<p>h</p>"))])
        let keptOutcome = PageOpening.open(Self.page(Self.harbour, .pending), in: &kept, resetsCurrent: true)
        #expect(kept.pages.map(\.id) == [Self.harbourID, Self.replyID])
        #expect(kept.pages.map(\.content) == [Self.loaded("<p>h</p>"), Self.loaded("<p>r</p>")])
        #expect(kept.pages.map(\.origin) == [.opened, .opened])
        #expect(kept.currentIndex == 0)
        #expect(keptOutcome.page.id == Self.harbourID)
        #expect(keptOutcome.page.content.html == "<p>h</p>")
        #expect(keptOutcome.page.origin == .opened)
        #expect(keptOutcome.needsResolver == false)
        #expect(keptOutcome.evicted == 0)

        var taken = Self.list([Self.page(Self.harbour, .pending)])
        let takenOutcome = PageOpening.open(Self.page(Self.harbour, Self.loaded("<p>new</p>")),
                                            in: &taken, resetsCurrent: true)
        #expect(taken.pages.map(\.id) == [Self.harbourID])
        #expect(taken.pages[0].content.html == "<p>new</p>")
        #expect(taken.pages.map(\.origin) == [.opened])
        #expect(taken.currentIndex == 0)
        #expect(takenOutcome.page.id == Self.harbourID)
        #expect(takenOutcome.page.content.html == "<p>new</p>")
        #expect(takenOutcome.page.origin == .opened)
        #expect(takenOutcome.needsResolver == false)
        #expect(takenOutcome.evicted == 0)

        var replaced = Self.list([Self.page(Self.harbour, .notFound)])
        let replacedOutcome = PageOpening.open(Self.page(Self.harbour, .pending), in: &replaced,
                                               resetsCurrent: true)
        #expect(replaced.pages.map(\.id) == [Self.harbourID])
        #expect(Self.waits(replaced.pages[0]))
        #expect(replaced.pages.map(\.origin) == [.opened])
        #expect(replaced.currentIndex == 0)
        #expect(replacedOutcome.page.id == Self.harbourID)
        #expect(Self.waits(replacedOutcome.page))
        #expect(replacedOutcome.page.origin == .opened)
        #expect(replacedOutcome.needsResolver == true)
        #expect(replacedOutcome.evicted == 0)
    }

    @Test("open and followLink count a restored page as opened")
    func restoredPageCountsAsOpened() {
        var opened = Self.list([Self.page(Self.reply, Self.loaded("<p>r</p>")),
                                Self.page(Self.harbour, Self.loaded("<p>h</p>"), origin: .restored)],
                               limit: 2)
        let openOutcome = PageOpening.open(Self.page(Self.harbour, .pending), in: &opened,
                                           resetsCurrent: true)
        #expect(opened.pages.map(\.id) == [Self.harbourID, Self.replyID])
        #expect(opened.pages.map(\.origin) == [.opened, .opened])
        #expect(opened.pages.map(\.content) == [Self.loaded("<p>h</p>"), Self.loaded("<p>r</p>")])
        #expect(opened.currentIndex == 0)
        #expect(openOutcome.page.id == Self.harbourID)
        #expect(openOutcome.page.content.html == "<p>h</p>")
        #expect(openOutcome.page.origin == .opened)
        #expect(openOutcome.needsResolver == false)
        #expect(openOutcome.evicted == 0)

        let provider = FakePageContentProvider()
        var followed = Self.list([Self.page(Self.reply, Self.loaded("<p>r</p>")),
                                  Self.page(Self.harbour, Self.loaded("<p>h</p>"), origin: .restored)],
                                 limit: 2)
        let followOutcome = Self.follow(Self.harbour, in: &followed, provider: provider)
        #expect(followed.pages.map(\.id) == [Self.harbourID, Self.replyID])
        #expect(followed.pages.map(\.origin) == [.opened, .opened])
        #expect(followed.pages.map(\.content) == [Self.loaded("<p>h</p>"), Self.loaded("<p>r</p>")])
        #expect(followed.currentIndex == 0)
        #expect(followOutcome.page.id == Self.harbourID)
        #expect(followOutcome.page.content.html == "<p>h</p>")
        #expect(followOutcome.page.origin == .opened)
        #expect(followOutcome.needsResolver == false)
        #expect(followOutcome.evicted == 0)
        #expect(provider.requests.isEmpty)
    }

    @Test("The current index moves to 0 only when resetsCurrent is true")
    func currentIndexFollowsResetsCurrent() {
        for resets in [true, false] {
            var opened = Self.list([Self.page(Self.reply, Self.loaded("<p>r</p>")),
                                    Self.page(Self.harbour, Self.loaded("<p>h</p>"))], current: 1)
            let openOutcome = PageOpening.open(Self.page(Self.harbour, Self.loaded("<p>h</p>")), in: &opened,
                                               resetsCurrent: resets)
            #expect(opened.pages.map(\.id) == [Self.harbourID, Self.replyID])
            #expect(opened.pages.map(\.content) == [Self.loaded("<p>h</p>"), Self.loaded("<p>r</p>")])
            #expect(opened.pages.map(\.origin) == [.opened, .opened])
            #expect(opened.currentIndex == (resets ? 0 : 1))
            #expect(openOutcome.page.id == Self.harbourID)
            #expect(openOutcome.page.origin == .opened)
            #expect(openOutcome.needsResolver == false)
            #expect(openOutcome.evicted == 0)

            let provider = FakePageContentProvider()
            var followed = Self.list([Self.page(Self.reply, Self.loaded("<p>r</p>")),
                                      Self.page(Self.harbour, Self.loaded("<p>h</p>"))], current: 1)
            let followOutcome = Self.follow(Self.harbour, in: &followed, provider: provider,
                                            resetsCurrent: resets)
            #expect(followed.pages.map(\.id) == [Self.harbourID, Self.replyID])
            #expect(followed.pages.map(\.content) == [Self.loaded("<p>h</p>"), Self.loaded("<p>r</p>")])
            #expect(followed.pages.map(\.origin) == [.opened, .opened])
            #expect(followed.currentIndex == (resets ? 0 : 1))
            #expect(followOutcome.page.id == Self.harbourID)
            #expect(followOutcome.page.origin == .opened)
            #expect(followOutcome.needsResolver == false)
            #expect(followOutcome.evicted == 0)
        }

        let provider = FakePageContentProvider()
        var loose = Self.list([Self.page(Self.folioA, Self.loaded("<p>a</p>")),
                               Self.page(Self.alias, .notFound),
                               Self.page(Self.folioB, Self.loaded("<p>b</p>"))], current: 2)
        let looseOutcome = Self.follow(Self.alias, in: &loose, provider: provider, resetsCurrent: false)
        #expect(loose.pages.map(\.id) == [Self.harbourID, Self.folioAID, Self.folioBID])
        #expect(loose.pages.map(\.content) == [Self.loaded(Self.harbourHTML), Self.loaded("<p>a</p>"),
                                               Self.loaded("<p>b</p>")])
        #expect(loose.pages.map(\.origin) == [.opened, .opened, .opened])
        #expect(looseOutcome.page.id == Self.harbourID)
        #expect(looseOutcome.page.resolvedFrom == "1923/07/12-harbour")
        #expect(looseOutcome.page.origin == .opened)
        #expect(looseOutcome.needsResolver == false)
        #expect(looseOutcome.evicted == 0)
        #expect(loose.currentIndex == OpenPageIndex.afterRemoving(at: 1, current: 2, remainingCount: 2))
        #expect(loose.currentIndex == 1)
    }

    @Test("A followed link into a deferred box waits with its title, then fills")
    func deferredBoxFillsLater() {
        let provider = FakePageContentProvider()
        provider.defersContent = true
        var pages = OpenPages<PageItem>(limit: 5)

        let outcome = Self.follow(Self.harbour, in: &pages, provider: provider)

        #expect(outcome.needsResolver == true)
        #expect(outcome.evicted == 0)
        #expect(pages.pages.map(\.id) == [Self.harbourID])
        #expect(Self.waits(pages.pages[0]))
        #expect(pages.pages[0].displayTitle == "From the Harbour Office")
        #expect(pages.pages[0].entry == Self.harbour)
        #expect(pages.pages.map(\.origin) == [.opened])
        #expect(pages.currentIndex == 0)
        #expect(outcome.page.id == Self.harbourID)
        #expect(Self.waits(outcome.page))
        #expect(outcome.page.origin == .opened)
        #expect(outcome.page.displayTitle == "From the Harbour Office")

        provider.completeFetches()

        #expect(Self.resolve(&pages, with: provider) == true)
        #expect(pages.pages.map(\.id) == [Self.harbourID])
        #expect(pages.pages[0].content.html == Self.harbourHTML)
        #expect(pages.pages[0].displayTitle == "From the Harbour Office")
        #expect(pages.pages[0].entry == Self.harbour)
        #expect(pages.pages.map(\.origin) == [.opened])
        #expect(pages.currentIndex == 0)
    }

    @Test("The provider is asked in a fixed order")
    func providerOrder() {
        let expected = FakePageContentProvider()
        expected.listed = [:]
        expected.expected = ["box-letters"]
        var retried = Self.list([Self.page(Self.harbour, .notFound)])
        let retriedOutcome = Self.follow(Self.harbour, in: &retried, provider: expected)
        #expect(expected.requests == [.listed("box-letters"), .expected("box-letters"),
                                      .listed("box-letters"), .content(Self.harbour)])
        #expect(retried.pages.map(\.id) == [Self.harbourID])
        #expect(retried.pages.map(\.content) == [.pending])
        #expect(retried.pages.map(\.origin) == [.opened])
        #expect(retried.currentIndex == 0)
        #expect(retriedOutcome.page.id == Self.harbourID)
        #expect(retriedOutcome.needsResolver == true)
        #expect(retriedOutcome.evicted == 0)

        let listed = FakePageContentProvider()
        var built = OpenPages<PageItem>(limit: 5)
        let builtOutcome = Self.follow(Self.harbour, in: &built, provider: listed)
        #expect(listed.requests == [.listed("box-letters"), .content(Self.harbour)])
        #expect(built.pages.map(\.id) == [Self.harbourID])
        #expect(built.pages.map(\.content) == [Self.loaded(Self.harbourHTML)])
        #expect(built.pages.map(\.origin) == [.opened])
        #expect(built.currentIndex == 0)
        #expect(builtOutcome.page.id == Self.harbourID)
        #expect(builtOutcome.needsResolver == false)
        #expect(builtOutcome.evicted == 0)

        let moved = FakePageContentProvider()
        var shown = Self.list([Self.page(Self.harbour, Self.loaded("<p>h</p>"))])
        let movedOutcome = Self.follow(Self.harbour, in: &shown, provider: moved)
        #expect(moved.requests.isEmpty)
        #expect(shown.pages.map(\.id) == [Self.harbourID])
        #expect(shown.pages.map(\.content) == [Self.loaded("<p>h</p>")])
        #expect(shown.pages.map(\.origin) == [.opened])
        #expect(shown.currentIndex == 0)
        #expect(movedOutcome.page.id == Self.harbourID)
        #expect(movedOutcome.needsResolver == false)
        #expect(movedOutcome.evicted == 0)
    }

    @Test("A loose retry asks the provider three questions in order, then gives the page found")
    func looseRetryQuestionsAndResult() {
        // followLink takes the list by value, so the provider never sees a list being changed.
        let provider = FakePageContentProvider()
        let pages = Self.list([Self.page(Self.alias, .notFound),
                               Self.page(Self.reply, Self.loaded("<p>r</p>"))])

        let followed = PageOpening.followLink(to: Self.alias, in: pages, provider: provider,
                                              resetsCurrent: true)

        #expect(provider.requests.count == 3)
        #expect(provider.requests == [.listed("box-letters"), .listed("box-letters"), .content(Self.alias)])
        #expect(followed.pages.pages.map(\.id) == [Self.harbourID, Self.replyID])
        #expect(followed.pages.pages.map(\.content) == [Self.loaded(Self.harbourHTML), Self.loaded("<p>r</p>")])
        #expect(followed.pages.pages.map(\.origin) == [.opened, .opened])
        #expect(followed.pages.currentIndex == 0)
        #expect(followed.outcome.page.id == Self.harbourID)
        #expect(followed.outcome.page.resolvedFrom == "1923/07/12-harbour")
        #expect(followed.outcome.page.origin == .opened)
        #expect(followed.outcome.needsResolver == false)
        #expect(followed.outcome.evicted == 0)
    }

    // MARK: - Limit and current index

    @Test("A page put at the front takes pages past the limit off the tail and counts them")
    func frontPageEvictsTail() {
        let built = FakePageContentProvider()
        var inserted = Self.list([Self.page(Self.reply, Self.loaded("<p>r</p>")),
                                  Self.page(Self.folioA, Self.loaded("<p>a</p>"))], current: 1, limit: 2)
        let insertedOutcome = Self.follow(Self.harbour, in: &inserted, provider: built, resetsCurrent: false)
        #expect(inserted.pages.map(\.id) == [Self.harbourID, Self.replyID])
        #expect(inserted.pages.map(\.content) == [Self.loaded(Self.harbourHTML), Self.loaded("<p>r</p>")])
        #expect(inserted.pages.map(\.origin) == [.opened, .opened])
        #expect(inserted.currentIndex == 1)
        #expect(insertedOutcome.page.id == Self.harbourID)
        #expect(insertedOutcome.page.content.html == Self.harbourHTML)
        #expect(insertedOutcome.page.origin == .opened)
        #expect(insertedOutcome.needsResolver == false)
        #expect(insertedOutcome.evicted == 1)
        #expect(built.requests == [.listed("box-letters"), .content(Self.harbour)])

        // A list over its limit, as one is after the limit is lowered without a trim.
        let moved = FakePageContentProvider()
        var over = Self.list([Self.page(Self.reply, Self.loaded("<p>r</p>")),
                              Self.page(Self.folioA, Self.loaded("<p>a</p>")),
                              Self.page(Self.harbour, Self.loaded("<p>h</p>"))], current: 1, limit: 2)
        let movedOutcome = Self.follow(Self.harbour, in: &over, provider: moved)
        #expect(over.pages.map(\.id) == [Self.harbourID, Self.replyID])
        #expect(over.pages.map(\.content) == [Self.loaded("<p>h</p>"), Self.loaded("<p>r</p>")])
        #expect(over.pages.map(\.origin) == [.opened, .opened])
        #expect(over.currentIndex == 0)
        #expect(movedOutcome.page.id == Self.harbourID)
        #expect(movedOutcome.page.content.html == "<p>h</p>")
        #expect(movedOutcome.page.origin == .opened)
        #expect(movedOutcome.needsResolver == false)
        #expect(movedOutcome.evicted == 1)
        #expect(moved.requests.isEmpty)

        var opened = Self.list([Self.page(Self.reply, Self.loaded("<p>r</p>")),
                                Self.page(Self.folioA, Self.loaded("<p>a</p>"))], current: 1, limit: 2)
        let openOutcome = PageOpening.open(Self.page(Self.harbour, Self.loaded("<p>h</p>")), in: &opened,
                                           resetsCurrent: false)
        #expect(opened.pages.map(\.id) == [Self.harbourID, Self.replyID])
        #expect(opened.pages.map(\.content) == [Self.loaded("<p>h</p>"), Self.loaded("<p>r</p>")])
        #expect(opened.pages.map(\.origin) == [.opened, .opened])
        #expect(opened.currentIndex == 1)
        #expect(openOutcome.page.id == Self.harbourID)
        #expect(openOutcome.page.content.html == "<p>h</p>")
        #expect(openOutcome.page.origin == .opened)
        #expect(openOutcome.needsResolver == false)
        #expect(openOutcome.evicted == 1)
    }

    @Test("A link moves the first restored page under its id to the front as opened and keeps the current index")
    func linkMovesFirstRestoredPage() {
        // `restore` takes pages as given, so two pages can share an id; a link takes the first.
        let provider = FakePageContentProvider()
        var pages = Self.list([Self.page(Self.reply, Self.loaded("<p>r</p>")),
                               Self.page(Self.harbour, Self.loaded("<p>first</p>"), origin: .restored),
                               Self.page(Self.folioA, Self.loaded("<p>a</p>"), origin: .restored),
                               Self.page(Self.harbour, Self.loaded("<p>second</p>"))], current: 1)

        let outcome = Self.follow(Self.harbour, in: &pages, provider: provider, resetsCurrent: false)

        #expect(pages.pages.map(\.id) == [Self.harbourID, Self.replyID, Self.folioAID, Self.harbourID])
        #expect(pages.pages.map(\.content) == [Self.loaded("<p>first</p>"), Self.loaded("<p>r</p>"),
                                               Self.loaded("<p>a</p>"), Self.loaded("<p>second</p>")])
        #expect(pages.pages.map(\.origin) == [.opened, .opened, .restored, .opened])
        // `OpenPages.bringToFront` leaves the index as it is when resetsCurrent is false.
        #expect(pages.currentIndex == 1)
        #expect(outcome.page.id == Self.harbourID)
        #expect(outcome.page.content.html == "<p>first</p>")
        #expect(outcome.page.origin == .opened)
        #expect(outcome.page == pages.pages[0])
        #expect(outcome.needsResolver == false)
        #expect(outcome.evicted == 0)
        #expect(provider.requests.isEmpty)
    }
}
