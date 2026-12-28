import Testing
@testable import PadReaderUI

/// Pins the page grid's and the pager's default copy and symbols, which
/// every app that does not localize them shows as they are.
@Suite
struct PageCollectionStringsTests {

    @Test("The default strings are plain English")
    func defaultStrings() {
        let strings = PageCollectionStrings()
        #expect(strings.emptyMessage == "Select an entry to view")
        #expect(strings.bookmark == "Bookmark")
        #expect(strings.removeBookmark == "Remove Bookmark")
        #expect(strings.enhanceDarkMode == "Enhance Dark Mode")
        #expect(strings.findInPage == "Find in Page")
        #expect(strings.openInNewWindow == "Open in New Window")
        #expect(strings.close == "Close")
        #expect(strings.removeBookmarkTitle == "Remove Bookmark")
        #expect(strings.cancel == "Cancel")
        #expect(strings.delete == "Delete")
    }

    @Test("The default removal message quotes the title and names the source")
    func defaultRemovalMessage() {
        let message = PageCollectionStrings().removeBookmarkMessage("A Reply in Winter", "Letters, 1920\u{2013}1931")
        #expect(message == "\u{201C}A Reply in Winter\u{201D}\nfrom Letters, 1920\u{2013}1931\nwill be removed from your bookmarks.")
    }

    @Test("english is the default copy")
    func englishMatchesDefaults() {
        let english = PageCollectionStrings.english
        #expect(english.emptyMessage == "Select an entry to view")
        #expect(english.bookmark == "Bookmark")
        #expect(english.removeBookmark == "Remove Bookmark")
        #expect(english.enhanceDarkMode == "Enhance Dark Mode")
        #expect(english.findInPage == "Find in Page")
        #expect(english.openInNewWindow == "Open in New Window")
        #expect(english.close == "Close")
        #expect(english.removeBookmarkTitle == "Remove Bookmark")
        #expect(english.removeBookmarkMessage("T", "S") == "\u{201C}T\u{201D}\nfrom S\nwill be removed from your bookmarks.")
        #expect(english.cancel == "Cancel")
        #expect(english.delete == "Delete")
    }

    @Test("An app replaces every string")
    func customStrings() {
        let strings = FakeReferenceDomain.collectionStrings
        let defaults = PageCollectionStrings.english
        #expect(strings.emptyMessage == "Pick a paper from a box")
        #expect(strings.bookmark == "Flag paper")
        #expect(strings.removeBookmark == "Unflag paper")
        #expect(strings.enhanceDarkMode == "Darken paper")
        #expect(strings.findInPage == "Search paper")
        #expect(strings.openInNewWindow == "Open on another desk")
        #expect(strings.close == "Put back")
        #expect(strings.removeBookmarkTitle == "Unflag?")
        #expect(strings.removeBookmarkMessage("A Reply in Winter", "Letters") == "A Reply in Winter in Letters loses its flag")
        #expect(strings.cancel == "Keep flag")
        #expect(strings.delete == "Unflag")

        #expect(strings.emptyMessage != defaults.emptyMessage)
        #expect(strings.bookmark != defaults.bookmark)
        #expect(strings.removeBookmark != defaults.removeBookmark)
        #expect(strings.enhanceDarkMode != defaults.enhanceDarkMode)
        #expect(strings.findInPage != defaults.findInPage)
        #expect(strings.openInNewWindow != defaults.openInNewWindow)
        #expect(strings.close != defaults.close)
        #expect(strings.removeBookmarkTitle != defaults.removeBookmarkTitle)
        #expect(strings.removeBookmarkMessage("T", "S") != defaults.removeBookmarkMessage("T", "S"))
        #expect(strings.cancel != defaults.cancel)
        #expect(strings.delete != defaults.delete)
    }

    @Test("The default symbols are a document and a page; an app replaces both")
    func symbols() {
        #expect(PageCollectionSymbols().empty == "doc.text")
        #expect(PageCollectionSymbols().preview == "doc")
        #expect(PageCollectionSymbols.standard.empty == "doc.text")
        #expect(PageCollectionSymbols.standard.preview == "doc")
        #expect(FakeReferenceDomain.collectionSymbols.empty == "archivebox")
        #expect(FakeReferenceDomain.collectionSymbols.preview == "doc.richtext")
    }
}
