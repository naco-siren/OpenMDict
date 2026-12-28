import Testing
import Foundation
import PadReaderCore

/// The page id is persisted, and the open-page list closes pages and
/// refuses duplicates by equality, so both must stay exactly as they are.
@Suite
struct PageItemTests {

    private static let entry = EntryReference(sourceID: "src-1", key: "alpha")

    private static func page(
        title: String? = nil,
        content: PageContent = .pending,
        resolvedFrom: String? = nil,
        origin: PageOrigin = .opened
    ) -> PageItem {
        PageItem(entry: entry, sourceTitle: "Source One", title: title, content: content,
                 resolvedFrom: resolvedFrom, origin: origin)
    }

    // MARK: - Id

    @Test("The id is the source id and the key joined by a colon")
    func idFormat() {
        #expect(PageItem.pageID(sourceID: "src-1", key: "alpha") == "src-1:alpha")
        #expect(PageItem.pageID(sourceID: "a:b", key: "c:d") == "a:b:c:d")
        #expect(PageItem.pageID(sourceID: "", key: "") == ":")
        #expect(Self.page().id == "src-1:alpha")
        #expect(Self.page(title: "Alpha", resolvedFrom: "alfa").id == "src-1:alpha")
    }

    @Test("Init defaults to a pending page opened in this session")
    func initDefaults() {
        let page = PageItem(entry: Self.entry, sourceTitle: "Source One")
        #expect(page.title == nil)
        #expect(page.content == .pending)
        #expect(page.resolvedFrom == nil)
        #expect(page.origin == .opened)
        #expect(page.sourceTitle == "Source One")
        #expect(page.entry == Self.entry)
    }

    // MARK: - Equality

    @Test("Pages that differ only in origin are equal and hash alike")
    func equalAcrossOrigins() {
        let opened = Self.page(origin: .opened)
        let restored = Self.page(origin: .restored)
        #expect(opened == restored)
        #expect(opened.hashValue == restored.hashValue)
        #expect(Set([opened, restored]).count == 1)
    }

    @Test("Pages that differ only in title are equal and hash alike")
    func equalAcrossTitles() {
        let untitled = Self.page(title: nil)
        let titled = Self.page(title: "Alpha")
        let retitled = Self.page(title: "ALPHA", origin: .restored)
        #expect(untitled == titled)
        #expect(titled == retitled)
        #expect(untitled.hashValue == titled.hashValue)
        #expect(titled.hashValue == retitled.hashValue)
    }

    @Test("Pages that differ in any other field are not equal")
    func unequalInOtherFields() {
        let base = Self.page()
        #expect(base != Self.page(content: .notFound))
        #expect(base != Self.page(resolvedFrom: "alfa"))
        #expect(base != PageItem(entry: Self.entry, sourceTitle: "Source Two"))
        #expect(base != PageItem(entry: EntryReference(sourceID: "src-1", key: "beta"),
                                 sourceTitle: "Source One"))
        #expect(base != PageItem(entry: EntryReference(sourceID: "src-2", key: "alpha"),
                                 sourceTitle: "Source One"))
        #expect(Self.page(content: .loaded(html: "<p>a</p>", css: nil))
                != Self.page(content: .loaded(html: "<p>a</p>", css: "p{}")))
    }

    // MARK: - Display title

    @Test("The display title shows the key, or the title, after what was asked")
    func displayTitle() {
        #expect(Self.page().displayTitle == "alpha")
        #expect(Self.page(title: "Alpha").displayTitle == "Alpha")
        #expect(Self.page(resolvedFrom: "alfa").displayTitle == "alfa → alpha")
        #expect(Self.page(title: "Alpha", resolvedFrom: "alfa").displayTitle == "alfa → Alpha")
    }

    // MARK: - Open-page list

    @Test("Preload refuses a page that differs only in origin or title")
    func preloadRefusesDuplicate() {
        var open = OpenPages<PageItem>(limit: 5)
        let added = [
            open.preload(Self.page(title: nil, origin: .opened)),
            open.preload(Self.page(title: nil, origin: .restored)),
            open.preload(Self.page(title: "Alpha", origin: .opened)),
            open.preload(Self.page(title: "Alpha", origin: .restored)),
            open.preload(Self.page(content: .notFound)),
        ]
        #expect(added == [true, false, false, false, true])
        #expect(open.pages.count == 2)
    }

    @Test("Close finds a copy made before the origin or title changed")
    func closeFindsEarlierCopy() {
        let other = PageItem(entry: EntryReference(sourceID: "src-1", key: "beta"),
                             sourceTitle: "Source One")
        let copy = Self.page(origin: .restored)
        var changed = copy
        changed.origin = .opened
        changed.title = "Alpha"

        var open = OpenPages<PageItem>(limit: 5)
        open.restore([other, changed], currentIndex: 1)
        let closed = open.close(copy, tracksCurrent: false)

        #expect(closed == 1)
        #expect(open.pages.map(\.entry.key) == ["beta"])
    }

    // MARK: - Content

    @Test("The content getters return the loaded body and style sheet only")
    func contentGetters() {
        let styled = PageContent.loaded(html: "<p>a</p>", css: "p{}")
        #expect(styled.html == "<p>a</p>")
        #expect(styled.css == "p{}")

        let plain = PageContent.loaded(html: "<p>b</p>", css: nil)
        #expect(plain.html == "<p>b</p>")
        #expect(plain.css == nil)

        for state in [PageContent.pending, .notFound, .unavailable, .loadFailed] {
            #expect(state.html == nil)
            #expect(state.css == nil)
        }
    }
}
