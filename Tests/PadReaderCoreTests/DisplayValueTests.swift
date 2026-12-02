import Testing
import Foundation
import PadReaderCore

/// Display values are persisted and pasted into page styles, so their raw
/// values and generated strings must stay exactly as they are.
@Suite
struct DisplayValueTests {

    // MARK: - Zoom ladder

    @Test("The zoom ladder runs from 50 to 200 in steps of 25")
    func zoomLadder() {
        #expect(ZoomLevel.levels == [50, 75, 100, 125, 150, 175, 200])
        #expect(ZoomLevel.defaultLevel == 100)
        #expect(ZoomLevel().current == 100)
        #expect(ZoomLevel().isDefault)
        #expect(ZoomLevel(150).displayString == "150%")
    }

    @Test("A level that is not on the ladder starts at the default", arguments: [0, 49, 60, 101, 225, -100])
    func invalidLevelSnapsToDefault(level: Int) {
        #expect(ZoomLevel(level).current == 100)
    }

    @Test("Zooming steps along the ladder and stops at its ends")
    func zoomSteps() {
        var zoom = ZoomLevel(50)
        #expect(!zoom.canZoomOut)
        #expect(zoom.canZoomIn)
        zoom.zoomOut()
        #expect(zoom.current == 50)

        var visited = [zoom.current]
        while zoom.canZoomIn {
            zoom.zoomIn()
            visited.append(zoom.current)
        }
        #expect(visited == ZoomLevel.levels)
        #expect(!zoom.canZoomIn)
        zoom.zoomIn()
        #expect(zoom.current == 200)

        zoom.zoomOut()
        #expect(zoom.current == 175)
        zoom.reset()
        #expect(zoom.current == 100)
        #expect(zoom.isDefault)
    }

    // MARK: - Enhance tiers

    @Test("Tier raw values are the signed tiers -3 to 3")
    func tierRawValues() {
        #expect(EnhanceDarkModeStrength.allTiers.map(\.rawValue) == [-3, -2, -1, 0, 1, 2, 3])
        #expect(EnhanceDarkModeStrength.allCases == EnhanceDarkModeStrength.allTiers)
        #expect(EnhanceDarkModeStrength(rawValue: 0) == .standard)
        #expect(EnhanceDarkModeStrength(rawValue: 4) == nil)
    }

    @Test("Filter tags name negative tiers n, positive tiers p")
    func filterTags() {
        #expect(EnhanceDarkModeStrength.dimmest.filterTag == "n3")
        #expect(EnhanceDarkModeStrength.standard.filterTag == "0")
        #expect(EnhanceDarkModeStrength.brighter.filterTag == "p2")
        #expect(EnhanceDarkModeStrength.allTiers.map(\.filterTag) == ["n3", "n2", "n1", "0", "p1", "p2", "p3"])
    }

    @Test("Each tier's gamma")
    func gammas() {
        #expect(EnhanceDarkModeStrength.allTiers.map(\.gamma) == [0.4, 0.6, 0.8, 1.0, 1.2, 1.4, 1.6])
    }

    static func samples(_ table: String) -> [Double] {
        table.split(separator: " ").map { Double($0)! }
    }

    @Test("Both tables have 33 four-decimal samples", arguments: EnhanceDarkModeStrength.allTiers)
    func tableShape(tier: EnhanceDarkModeStrength) {
        for table in [tier.svgTableValues, tier.svgReverseTableValues] {
            let parts = table.split(separator: " ", omittingEmptySubsequences: false)
            #expect(parts.count == 33)
            let fourDecimals = parts.allSatisfy { $0.count == 6 && $0.dropFirst().hasPrefix(".") }
            #expect(fourDecimals)
        }
    }

    @Test("The standard forward table runs from white down to the floor")
    func standardTableEnds() {
        let parts = EnhanceDarkModeStrength.standard.svgTableValues.split(separator: " ")
        #expect(parts.first == "1.0000")
        #expect(parts.last == "0.1098")
    }

    /// The forward curve as documented, written out independently of the
    /// type: `floor + (1 - floor) × (1 - x^γ)^(1/γ)` with a floor of
    /// (28 + 2 × tier) / 255.
    static func forward(_ x: Double, tier: EnhanceDarkModeStrength) -> Double {
        let floor = (28.0 + 2.0 * Double(tier.rawValue)) / 255.0
        let g = tier.gamma
        return floor + (1.0 - floor) * pow(max(0, 1.0 - pow(x, g)), 1.0 / g)
    }

    @Test("The reverse table inverts the forward table", arguments: EnhanceDarkModeStrength.allTiers)
    func reverseInvertsForward(tier: EnhanceDarkModeStrength) {
        let forwardTable = Self.samples(tier.svgTableValues)
        let reverseTable = Self.samples(tier.svgReverseTableValues)

        // The documented curve is the one the forward table samples, to
        // within its rounding.
        for (i, value) in forwardTable.enumerated() {
            #expect(abs(Self.forward(Double(i) / 32, tier: tier) - value) <= 1e-4, "forward sample \(i)")
        }

        // Each reverse sample is the x the forward curve maps to its y. The
        // curve falls monotonically, so bisection finds that x. Below the
        // floor, which the forward curve never reaches, the reverse clamps
        // to 1.
        let floor = Self.forward(1, tier: tier)
        for (j, value) in reverseTable.enumerated() {
            let y = Double(j) / 32
            guard y >= floor else {
                #expect(value == 1, "reverse sample \(j)")
                continue
            }
            var low = 0.0, high = 1.0
            for _ in 0..<60 {
                let mid = (low + high) / 2
                if Self.forward(mid, tier: tier) > y { low = mid } else { high = mid }
            }
            #expect(abs(value - (low + high) / 2) <= 1e-3, "reverse sample \(j)")
        }
    }

    @Test("Each tier's floor as a gray level")
    func floorGrayLevels() {
        #expect(EnhanceDarkModeStrength.allTiers.map(\.floorGrayLevel) == [22, 24, 26, 28, 30, 32, 34])
    }

    @Test("Golden tables for the standard and brightest tiers")
    func goldenTables() {
        #expect(EnhanceDarkModeStrength.standard.svgTableValues
            == "1.0000 0.9722 0.9444 0.9165 0.8887 0.8609 0.8331 0.8053 0.7775 0.7496 0.7218 0.6940 0.6662 0.6384 0.6105 0.5827 0.5549 0.5271 0.4993 0.4714 0.4436 0.4158 0.3880 0.3602 0.3324 0.3045 0.2767 0.2489 0.2211 0.1933 0.1654 0.1376 0.1098")
        #expect(EnhanceDarkModeStrength.standard.svgReverseTableValues
            == "1.0000 1.0000 1.0000 1.0000 0.9829 0.9478 0.9127 0.8776 0.8425 0.8074 0.7723 0.7372 0.7021 0.6670 0.6319 0.5968 0.5617 0.5266 0.4915 0.4564 0.4213 0.3862 0.3510 0.3159 0.2808 0.2457 0.2106 0.1755 0.1404 0.1053 0.0702 0.0351 0.0000")
        #expect(EnhanceDarkModeStrength.brightest.svgTableValues
            == "1.0000 0.9979 0.9936 0.9877 0.9804 0.9719 0.9623 0.9516 0.9398 0.9270 0.9131 0.8982 0.8824 0.8654 0.8474 0.8284 0.8082 0.7868 0.7642 0.7404 0.7152 0.6885 0.6602 0.6301 0.5980 0.5637 0.5268 0.4867 0.4427 0.3934 0.3364 0.2658 0.1333")
        #expect(EnhanceDarkModeStrength.brightest.svgReverseTableValues
            == "1.0000 1.0000 1.0000 1.0000 1.0000 0.9981 0.9926 0.9846 0.9745 0.9627 0.9490 0.9338 0.9169 0.8985 0.8785 0.8569 0.8337 0.8089 0.7823 0.7540 0.7238 0.6917 0.6573 0.6207 0.5814 0.5391 0.4934 0.4437 0.3888 0.3272 0.2558 0.1670 0.0000")
    }

    // MARK: - Appearance and layout modes

    @Test("Appearance raw values are light 0, system 1, dark 2")
    func appearanceRawValues() {
        #expect(AppearanceMode.allCases == [.light, .system, .dark])
        #expect(AppearanceMode.allCases.map(\.rawValue) == [0, 1, 2])
        #expect(AppearanceMode(rawValue: 3) == nil)
    }

    @Test("Layout raw values are columns 0, grid 1, list 2")
    func layoutRawValues() {
        #expect(PageLayoutMode.allCases == [.columns, .grid, .list])
        #expect(PageLayoutMode.allCases.map(\.rawValue) == [0, 1, 2])
        #expect(PageLayoutMode(rawValue: 3) == nil)
    }
}
