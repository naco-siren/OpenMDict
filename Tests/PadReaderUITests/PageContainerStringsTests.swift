import Testing
@testable import PadReaderUI

/// Pins the page container's default copy, which every app that does not
/// localize it shows as is.
@Suite
struct PageContainerStringsTests {

    @Test("The default copy is plain English, field by field")
    func defaults() {
        let strings = PageContainerStrings()
        #expect(strings.layoutGroup == "Layout")
        #expect(strings.columnsLayout == "Columns")
        #expect(strings.gridLayout == "Grid")
        #expect(strings.listLayout == "List")
        #expect(strings.zoomGroup == "Zoom")
        #expect(strings.currentZoomLevel("125%") == "Current level: 125%")
        #expect(strings.highlightPlaceholder == "Keywords to highlight\u{2026}")
        #expect(strings.jumpSearch == "Jump Search")

        let menus = strings.menus
        let english = DisplayMenuStrings.english
        #expect(menus.zoomTitle("125%") == english.zoomTitle("125%"))
        #expect(menus.zoomIn == english.zoomIn)
        #expect(menus.resetZoom == english.resetZoom)
        #expect(menus.zoomOut == english.zoomOut)
        #expect(menus.appearanceTitle == english.appearanceTitle)
        #expect(menus.light == english.light)
        #expect(menus.system == english.system)
        #expect(menus.dark == english.dark)
    }

    @Test("english is the default copy")
    func englishMatchesDefaults() {
        let english = PageContainerStrings.english
        #expect(english.layoutGroup == "Layout")
        #expect(english.columnsLayout == "Columns")
        #expect(english.gridLayout == "Grid")
        #expect(english.listLayout == "List")
        #expect(english.zoomGroup == "Zoom")
        #expect(english.currentZoomLevel("50%") == "Current level: 50%")
        #expect(english.highlightPlaceholder == "Keywords to highlight\u{2026}")
        #expect(english.jumpSearch == "Jump Search")
    }

    @Test("The edit-menu search title is the page views' by default, so the menu shows one title on every system")
    func searchTitleMatchesPageViews() {
        #expect(PageContainerStrings.english.jumpSearch == PageViewStrings.english.jumpSearch)
    }

    @Test("An app replaces any of the copy")
    func customCopy() {
        let strings = PageContainerStrings(
            menus: DisplayMenuStrings(appearanceTitle: "Look"),
            layoutGroup: "Arrangement",
            columnsLayout: "Side by side",
            gridLayout: "Tiles",
            listLayout: "Stack",
            zoomGroup: "Size",
            currentZoomLevel: { "Now \($0)" },
            highlightPlaceholder: "Mark text",
            jumpSearch: "Find selection")
        #expect(strings.menus.appearanceTitle == "Look")
        #expect(strings.layoutGroup == "Arrangement")
        #expect(strings.columnsLayout == "Side by side")
        #expect(strings.gridLayout == "Tiles")
        #expect(strings.listLayout == "Stack")
        #expect(strings.zoomGroup == "Size")
        #expect(strings.currentZoomLevel("75%") == "Now 75%")
        #expect(strings.highlightPlaceholder == "Mark text")
        #expect(strings.jumpSearch == "Find selection")
    }
}
