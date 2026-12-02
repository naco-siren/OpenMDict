import Testing
@testable import PadReaderUI

/// Pins the display menus' default copy, which every app that does not
/// localize it shows as is.
@Suite
struct DisplayMenuStringsTests {

    @Test("The default titles are plain English")
    func defaultTitles() {
        let strings = DisplayMenuStrings()
        #expect(strings.zoomIn == "Zoom In")
        #expect(strings.resetZoom == "Reset")
        #expect(strings.zoomOut == "Zoom Out")
        #expect(strings.appearanceTitle == "Appearance")
        #expect(strings.light == "Light")
        #expect(strings.system == "Auto")
        #expect(strings.dark == "Dark")
    }

    @Test("The default zoom title wraps the step it receives")
    func defaultZoomTitle() {
        #expect(DisplayMenuStrings().zoomTitle("125%") == "Current zoom level: 125%")
    }

    @Test("english is the default copy")
    func englishMatchesDefaults() {
        let english = DisplayMenuStrings.english
        #expect(english.zoomTitle("50%") == "Current zoom level: 50%")
        #expect(english.zoomIn == "Zoom In")
        #expect(english.resetZoom == "Reset")
        #expect(english.zoomOut == "Zoom Out")
        #expect(english.appearanceTitle == "Appearance")
        #expect(english.light == "Light")
        #expect(english.system == "Auto")
        #expect(english.dark == "Dark")
    }

    @Test("An app replaces any of the copy")
    func customCopy() {
        let strings = DisplayMenuStrings(
            zoomTitle: { "Z[\($0)]" },
            zoomIn: "I", resetZoom: "R", zoomOut: "O",
            appearanceTitle: "A", light: "L", system: "S", dark: "D"
        )
        #expect(strings.zoomTitle("75%") == "Z[75%]")
        #expect(strings.zoomIn == "I")
        #expect(strings.resetZoom == "R")
        #expect(strings.zoomOut == "O")
        #expect(strings.appearanceTitle == "A")
        #expect(strings.light == "L")
        #expect(strings.system == "S")
        #expect(strings.dark == "D")
    }
}
