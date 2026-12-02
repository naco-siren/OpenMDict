#if os(iOS)
import Testing
import UIKit
import PadReaderCore
@testable import PadReaderUI

/// Pins the zoom and appearance menus: their copy, icons, order and the
/// disabled and checked states that follow the value they are built from.
@MainActor
@Suite
struct DisplayMenusTests {

    private static let custom = DisplayMenuStrings(
        zoomTitle: { "Z[\($0)]" },
        zoomIn: "In", resetZoom: "Reset", zoomOut: "Out",
        appearanceTitle: "Look", light: "Day", system: "Follow", dark: "Night"
    )

    private func zoomMenu(_ level: Int, strings: DisplayMenuStrings = custom) -> UIMenu {
        DisplayMenus.makeZoomMenu(
            for: ZoomLevel(level), strings: strings,
            onZoomIn: {}, onReset: {}, onZoomOut: {}
        )
    }

    private func actions(_ menu: UIMenu) -> [UIAction] {
        menu.children.compactMap { $0 as? UIAction }
    }

    /// Whether `image` is the SF Symbol `name`. The check is meaningful
    /// only because a different symbol compares unequal, which
    /// `symbolCheckTellsSymbolsApart` pins.
    private func isSymbol(_ image: UIImage?, _ name: String) -> Bool {
        guard let image, let expected = UIImage(systemName: name) else { return false }
        return image.isEqual(expected)
    }

    @Test("The symbol check tells two symbols apart")
    func symbolCheckTellsSymbolsApart() {
        #expect(isSymbol(UIImage(systemName: "moon"), "moon"))
        #expect(!isSymbol(UIImage(systemName: "moon"), "sun.max"))
        #expect(!isSymbol(nil, "moon"))
    }

    // MARK: - Zoom

    @Test("The zoom menu's title comes from the injected strings")
    func zoomTitle() {
        #expect(zoomMenu(125).title == "Z[125%]")
        #expect(zoomMenu(100, strings: .english).title == "Current zoom level: 100%")
    }

    @Test("The zoom menu uses small elements and orders out, reset, in")
    func zoomOrderAndSize() {
        let menu = zoomMenu(125)
        #expect(menu.preferredElementSize == .small)
        #expect(menu.children.count == 3)
        #expect(actions(menu).map(\.title) == ["Out", "Reset", "In"])
    }

    @Test("The zoom actions carry the magnifying-glass symbols")
    func zoomImages() throws {
        let items = actions(zoomMenu(125))
        try #require(items.count == 3)
        #expect(isSymbol(items[0].image, "minus.magnifyingglass"))
        #expect(isSymbol(items[1].image, "1.magnifyingglass"))
        #expect(isSymbol(items[2].image, "plus.magnifyingglass"))
    }

    @Test("Disabled states follow the zoom step", arguments: [
        // level, out disabled, reset disabled, in disabled
        (50, true, false, false),
        (100, false, true, false),
        (200, false, false, true),
        (125, false, false, false),
    ])
    func zoomDisabled(level: Int, outDisabled: Bool, resetDisabled: Bool, inDisabled: Bool) throws {
        let items = actions(zoomMenu(level))
        try #require(items.count == 3)
        #expect(items[0].attributes.contains(.disabled) == outDisabled)
        #expect(items[1].attributes.contains(.disabled) == resetDisabled)
        #expect(items[2].attributes.contains(.disabled) == inDisabled)
    }

    @Test("Each zoom action calls its own handler")
    func zoomHandlers() throws {
        var calls: [String] = []
        let menu = DisplayMenus.makeZoomMenu(
            for: ZoomLevel(125), strings: Self.custom,
            onZoomIn: { calls.append("in") },
            onReset: { calls.append("reset") },
            onZoomOut: { calls.append("out") }
        )
        let items = actions(menu)
        try #require(items.count == 3)
        for item in items {
            item.performWithSender(nil, target: nil)
        }
        #expect(calls == ["out", "reset", "in"])
    }

    // MARK: - Appearance

    @Test("symbolName(for:) maps each appearance mode to its symbol", arguments: [
        (AppearanceMode.light, "sun.max"),
        (AppearanceMode.system, "circle.lefthalf.filled"),
        (AppearanceMode.dark, "moon"),
    ])
    func appearanceSymbols(mode: AppearanceMode, name: String) {
        #expect(DisplayMenus.symbolName(for: mode) == name)
    }

    @Test("The appearance menu lists light, system and dark with their copy and symbols")
    func appearanceMenu() throws {
        let menu = DisplayMenus.makeAppearanceMenu(current: .system, strings: Self.custom) { _ in }
        #expect(menu.title == "Look")
        let items = actions(menu)
        try #require(items.count == 3)
        #expect(menu.children.count == 3)
        #expect(items.map(\.title) == ["Day", "Follow", "Night"])
        #expect(isSymbol(items[0].image, "sun.max"))
        #expect(isSymbol(items[1].image, "circle.lefthalf.filled"))
        #expect(isSymbol(items[2].image, "moon"))
    }

    @Test("The appearance menu's default title is plain English")
    func appearanceDefaultTitle() {
        let menu = DisplayMenus.makeAppearanceMenu(current: .light) { _ in }
        #expect(menu.title == "Appearance")
        #expect(actions(menu).map(\.title) == ["Light", "Auto", "Dark"])
    }

    @Test("Exactly the current mode is checked", arguments: AppearanceMode.allCases)
    func appearanceChecked(current: AppearanceMode) throws {
        let menu = DisplayMenus.makeAppearanceMenu(current: current, strings: Self.custom) { _ in }
        let items = actions(menu)
        try #require(items.count == 3)
        let modes: [AppearanceMode] = [.light, .system, .dark]
        #expect(items.filter { $0.state == .on }.count == 1)
        for (item, mode) in zip(items, modes) {
            #expect(item.state == (mode == current ? .on : .off))
        }
    }

    @Test("Each appearance action reports its mode")
    func appearanceHandler() throws {
        var chosen: [AppearanceMode] = []
        let menu = DisplayMenus.makeAppearanceMenu(current: .dark, strings: Self.custom) {
            chosen.append($0)
        }
        let items = actions(menu)
        try #require(items.count == 3)
        for item in items {
            item.performWithSender(nil, target: nil)
        }
        #expect(chosen == [.light, .system, .dark])
    }
}
#endif
