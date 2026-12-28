import Testing
import PadReaderCore

/// Pins how a page waiting for an entry takes a source's answer: a direct
/// answer for the same entry fills the page in place, and any other answer
/// gives the page of the entry the answer names, labelled only when the
/// answer says it is a loose match.
@Suite
struct PageLookupResultTests {

    private static let source = "src"
    private static let guide = EntryReference(sourceID: source, key: "guide/")
    private static let guideIndex = EntryReference(sourceID: source, key: "guide/index.html")
    private static let note = EntryReference(sourceID: source, key: "notes/a.txt")
    private static let loaded = PageContent.loaded(html: "<p>a</p>", css: nil)

    @Test("A direct answer for the page's entry fills it in place")
    func directAnswerFillsInPlace() {
        let waiting = PageItem(entry: Self.note, sourceTitle: "Notes Shelf", resolvedFrom: "x",
                               origin: .restored)

        let filled = waiting.filled(with: PageLookupResult(entry: Self.note, content: Self.loaded))

        #expect(filled.id == waiting.id)
        #expect(filled.entry == Self.note)
        #expect(filled.sourceTitle == "Notes Shelf")
        #expect(filled.resolvedFrom == "x")
        #expect(filled.origin == .restored)
        #expect(filled.title == nil)
        #expect(filled.content == Self.loaded)
    }

    @Test("A direct answer's title replaces the page's; no title keeps it")
    func directAnswerTitle() {
        let titled = PageItem(entry: Self.note, sourceTitle: "Notes Shelf", title: "A")

        let retitled = titled.filled(with: PageLookupResult(entry: Self.note, title: "B", content: Self.loaded))
        #expect(retitled.displayTitle == "B")
        #expect(retitled.id == titled.id)

        let kept = titled.filled(with: PageLookupResult(entry: Self.note, content: Self.loaded))
        #expect(kept.displayTitle == "A")
        #expect(kept.content == Self.loaded)
    }

    @Test("A direct answer under another entry gives that entry's page, with no label")
    func directAnswerUnderAnotherEntry() {
        let waiting = PageItem(entry: Self.guide, sourceTitle: "Guide Shelf", origin: .restored)

        let titled = waiting.filled(with: PageLookupResult(entry: Self.guideIndex, title: "Guide",
                                                           content: Self.loaded))
        #expect(titled.id == "src:guide/index.html")
        #expect(titled.entry == Self.guideIndex)
        #expect(titled.resolvedFrom == nil)
        #expect(titled.displayTitle == "Guide")
        #expect(titled.sourceTitle == "Guide Shelf")
        #expect(titled.origin == .restored)
        #expect(titled.content == Self.loaded)

        let untitled = waiting.filled(with: PageLookupResult(entry: Self.guideIndex, content: Self.loaded))
        #expect(untitled.id == "src:guide/index.html")
        #expect(untitled.resolvedFrom == nil)
        #expect(untitled.displayTitle == "guide/index.html")
    }

    @Test("A loose match gives the page of the entry found, labelled with what was asked")
    func looseMatchLabelsThePage() {
        let waiting = PageItem(entry: Self.guide, sourceTitle: "Guide Shelf", title: "Asked Title",
                               origin: .restored)

        let titled = waiting.filled(with: PageLookupResult(entry: Self.guideIndex, title: "Guide",
                                                           content: Self.loaded, resolvedFrom: "guide/"))
        #expect(titled.id == "src:guide/index.html")
        #expect(titled.title == "Guide")
        #expect(titled.content == Self.loaded)
        #expect(titled.resolvedFrom == "guide/")
        #expect(titled.sourceTitle == "Guide Shelf")
        #expect(titled.origin == .restored)
        #expect(titled.displayTitle == "guide/ → Guide")

        let untitled = waiting.filled(with: PageLookupResult(entry: Self.guideIndex, content: Self.loaded,
                                                             resolvedFrom: "guide/"))
        #expect(untitled.title == nil)
        #expect(untitled.displayTitle == "guide/ → guide/index.html")
    }

    @Test("The label, not a key comparison, makes a loose match")
    func labelMakesALooseMatch() {
        let entry = EntryReference(sourceID: Self.source, key: "k")
        let waiting = PageItem(entry: entry, sourceTitle: "Shelf", title: "Kept Title")

        let filled = waiting.filled(with: PageLookupResult(entry: entry, content: Self.loaded, resolvedFrom: "k"))

        #expect(filled.id == waiting.id)
        #expect(filled.resolvedFrom == "k")
        #expect(filled.title == nil)
        #expect(filled.displayTitle == "k → k")
        #expect(filled.content == Self.loaded)
    }
}
