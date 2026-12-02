import Testing
import PadReaderCore
@testable import PadReaderUI

/// Pins the enhance slider's default copy, which every app that does not
/// localize it shows as is.
@Suite
struct EnhanceSliderStringsTests {

    @Test("The default labels are plain English")
    func defaultLabels() {
        let strings = EnhanceSliderStrings()
        #expect(strings.title == "Dark Enhancements")
        #expect(strings.enabled == "Enabled")
        #expect(strings.adjustment == "Adjustment")
        #expect(strings.footer == "Improves readability when a source brings its own styles.")
        #expect(strings.minimumLabel == "Dim")
        #expect(strings.maximumLabel == "Bright")
    }

    @Test("Every tier has a default English name", arguments: [
        (EnhanceDarkModeStrength.dimmest, "Dimmest"),
        (.dimmer, "Dimmer"),
        (.dim, "Dim"),
        (.standard, "Standard"),
        (.bright, "Bright"),
        (.brighter, "Brighter"),
        (.brightest, "Brightest"),
    ])
    func defaultTierName(tier: EnhanceDarkModeStrength, name: String) {
        #expect(EnhanceSliderStrings().tierName(tier) == name)
        #expect(EnhanceSliderStrings.english.tierName(tier) == name)
    }

    @Test("The tier table covers every tier")
    func tierTableCoversAllTiers() {
        #expect(EnhanceDarkModeStrength.allTiers.count == 7)
        #expect(Set(EnhanceDarkModeStrength.allTiers) == Set(EnhanceDarkModeStrength.allCases))
    }

    @Test("english is the default copy")
    func englishMatchesDefaults() {
        let english = EnhanceSliderStrings.english
        #expect(english.title == "Dark Enhancements")
        #expect(english.enabled == "Enabled")
        #expect(english.adjustment == "Adjustment")
        #expect(english.footer == "Improves readability when a source brings its own styles.")
        #expect(english.minimumLabel == "Dim")
        #expect(english.maximumLabel == "Bright")
    }

    @Test("An app replaces any of the copy")
    func customCopy() {
        let strings = EnhanceSliderStrings(
            title: "T", enabled: "E", adjustment: "A", footer: "F",
            minimumLabel: "Lo", maximumLabel: "Hi",
            tierName: { "tier \($0.rawValue)" }
        )
        #expect(strings.title == "T")
        #expect(strings.enabled == "E")
        #expect(strings.adjustment == "A")
        #expect(strings.footer == "F")
        #expect(strings.minimumLabel == "Lo")
        #expect(strings.maximumLabel == "Hi")
        #expect(strings.tierName(.brighter) == "tier 2")
    }
}
