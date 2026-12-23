import Testing
import Foundation
@testable import PadReaderCore

// MARK: - The original, transcribed

/// The guards of `pressesBegan(_:with:)` in the first app's
/// `Apps/iOS/OpenMDict-iOS/OpenMDict-iOS/Screens/MainSplitViewController.swift`,
/// lines 1458-1507 as of commit 185c0fde, copied with their line numbers
/// at that commit.
///
/// What differs from the app, none of it in the conditions:
///
/// - UIKit's values are stored ones: `presentedViewController != nil` is
///   `isModalPresented`; `presses.first?.key` is `key`, with the two
///   properties the guards read; `UIKeyModifierFlags` is `Flags`, with
///   UIKit's raw values.
/// - The context guard reads the layout through stored values:
///   `compactTabBarController.selectedIndex`, whether the lookup stack's
///   top is the word list (`topIsWordList`), `currentColumnTarget`.
/// - Each `super.pressesBegan(presses, with: event); return` is
///   `return nil`, and the two calls of `focusSearchBar(withInitialText:)`
///   at the end, which pass the same `String(char)`, are `return String(char)`.
private struct Reference {
    enum AppMode { case lookup, management }
    enum KeyboardTarget { case none, wordList, detailSearch }
    enum ColumnTarget: CaseIterable { case lookup, bookmarks, lookupHistory, managementDict, managementGroup }

    struct Flags: OptionSet {
        let rawValue: Int
        static let alphaShift = Flags(rawValue: 1 << 16)
        static let shift = Flags(rawValue: 1 << 17)
        static let control = Flags(rawValue: 1 << 18)
        static let alternate = Flags(rawValue: 1 << 19)
        static let command = Flags(rawValue: 1 << 20)
        static let numericPad = Flags(rawValue: 1 << 21)
    }

    struct Key {
        var modifierFlags: Flags
        var charactersIgnoringModifiers: String
    }

    var isModalPresented: Bool
    var currentMode: AppMode
    var keyboardTarget: KeyboardTarget
    var isCollapsed: Bool
    var selectedIndex: Int
    var topIsWordList: Bool
    var currentColumnTarget: ColumnTarget

    func pressesBegan(_ pressedKey: Key?) -> String? {
        guard !isModalPresented else {                                         // 1462
            return nil
        }
        guard currentMode == .lookup,                                          // 1466
              keyboardTarget == .none,                                         // 1467
              let key = pressedKey else {                                      // 1468
            return nil
        }
        if isCollapsed {                                                       // 1473
            guard selectedIndex == 0,                                          // 1477
                  topIsWordList else {                                         // 1478
                return nil
            }
        } else {
            guard currentColumnTarget == .lookup else {                        // 1483
                return nil
            }
        }
        let forbidden: Flags = [.command, .control, .alternate]                // 1489
        guard key.modifierFlags.intersection(forbidden).isEmpty,               // 1490
              let char = key.charactersIgnoringModifiers.first,                // 1491
              char.isLetter else {                                             // 1492
            return nil
        }
        return String(char)                                                    // 1498, 1505
    }
}

// MARK: - Tests

@Suite
struct TypeToSearchGateTests {

    typealias Focus = KeyboardFocusRouter.Focus

    static let everyFocus: [Focus] = [.neither, .queryField, .pageSearch]

    /// The characters of keys, by kind. The last two are names the
    /// platform reports for keys without text.
    static let letters = ["a", "Z", "é", "ß", "я", "字", "ab"]
    static let nonLetters = ["", "1", " ", "-", "\r", "\t", "\u{8}", "1a", "😀"]
    static let namedKeys = ["UIKeyInputUpArrow", "UIKeyInputEscape"]

    static func gate(
        modal: Bool = false, browsing: Bool = true, focus: Focus = .neither,
        characters: String?, commandModifier: Bool = false, frontmost: Bool = true
    ) -> String? {
        TypeToSearchGate.initialText(
            isModalShown: modal, isBrowsing: browsing, focus: focus, characters: characters,
            hasCommandModifier: commandModifier, queryListIsFrontmost: frontmost)
    }

    @Test("A bare letter starts a query with that letter", arguments: [
        ("a", "a"), ("Z", "Z"), ("é", "é"), ("ß", "ß"), ("я", "я"), ("字", "字"),
        // Only the first character is taken.
        ("ab", "a"),
        // A letter with a combining mark is one character.
        ("e\u{301}x", "e\u{301}"),
    ])
    func bareLetter(characters: String, text: String) {
        #expect(Self.gate(characters: characters) == text)
    }

    @Test("A key that types no letter starts nothing", arguments: nonLetters + [
        // A math symbol, a currency symbol, a digit of another script and
        // a letter after a space.
        "=", "$", "\u{663}", " a",
    ])
    func noLetter(characters: String) {
        #expect(Self.gate(characters: characters) == nil)
    }

    @Test("A key reported by name starts a query with the first letter of the name")
    func keyReportedByName() {
        #expect(Self.gate(characters: "UIKeyInputUpArrow") == "U")
        #expect(Self.gate(characters: "UIKeyInputEscape") == "U")
    }

    @Test("A press without a key starts nothing")
    func noKey() {
        #expect(Self.gate(characters: nil) == nil)
        #expect(Self.gate(characters: nil, commandModifier: true) == nil)
    }

    @Test("A command modifier stops every key", arguments: letters + nonLetters + namedKeys)
    func commandModifier(characters: String) {
        #expect(Self.gate(characters: characters, commandModifier: true) == nil)
    }

    /// Every combination of the gate's other inputs with a plain letter:
    /// the letter passes in exactly one row.
    @Test("Only a browsing shell without a modal, with no focus, no command modifier and the list in front lets a letter through")
    func context() {
        var passing: [String] = []
        for modal in [false, true] {
            for browsing in [false, true] {
                for focus in Self.everyFocus {
                    for commandModifier in [false, true] {
                        for frontmost in [false, true] {
                            let text = Self.gate(
                                modal: modal, browsing: browsing, focus: focus, characters: "q",
                                commandModifier: commandModifier, frontmost: frontmost)
                            if let text {
                                #expect(text == "q")
                                passing.append("\(modal) \(browsing) \(focus) \(commandModifier) \(frontmost)")
                            }
                        }
                    }
                }
            }
        }
        #expect(passing == ["false true neither false true"])
    }

    /// Lines 1462-1487: the layout is looked at only after the modal, the
    /// mode, the focus and the key have passed, and before the modifiers
    /// and the characters are.
    @Test("The list is asked about only when everything before it holds")
    func frontmostIsAskedLate() {
        for modal in [false, true] {
            for browsing in [false, true] {
                for focus in Self.everyFocus {
                    for characters in ["q", "1", "", nil] {
                        for commandModifier in [false, true] {
                            var reads = 0
                            _ = TypeToSearchGate.initialText(
                                isModalShown: modal, isBrowsing: browsing, focus: focus, characters: characters,
                                hasCommandModifier: commandModifier,
                                queryListIsFrontmost: { reads += 1; return true }())
                            let expected = (!modal && browsing && focus == .neither && characters != nil) ? 1 : 0
                            #expect(
                                reads == expected,
                                "\(modal) \(browsing) \(focus) \(String(describing: characters)) \(commandModifier)")
                        }
                    }
                }
            }
        }
    }

    // MARK: - Against the original

    /// The gate's arguments as the shell derives them from the original's
    /// state. The three flags of line 1489 decide the modifier argument.
    private static func viaGate(_ original: Reference, _ pressedKey: Reference.Key?) -> String? {
        let forbidden: Reference.Flags = [.command, .control, .alternate]
        let focus: Focus
        switch original.keyboardTarget {
        case .none: focus = .neither
        case .wordList: focus = .queryField
        case .detailSearch: focus = .pageSearch
        }
        let frontmost = original.isCollapsed
            ? original.selectedIndex == 0 && original.topIsWordList
            : original.currentColumnTarget == .lookup
        return TypeToSearchGate.initialText(
            isModalShown: original.isModalPresented,
            isBrowsing: original.currentMode == .lookup,
            focus: focus,
            characters: pressedKey?.charactersIgnoringModifiers,
            hasCommandModifier: pressedKey.map { !$0.modifierFlags.intersection(forbidden).isEmpty } ?? false,
            queryListIsFrontmost: frontmost
        )
    }

    @Test("The gate answers as the original guards do for every state and key")
    func matchesOriginal() {
        let flagBits: [Reference.Flags] = [.alphaShift, .shift, .control, .alternate, .command, .numericPad]
        var flagSets: [Reference.Flags] = []
        for mask in 0..<(1 << flagBits.count) {
            var flags: Reference.Flags = []
            for (bit, flag) in flagBits.enumerated() where mask & (1 << bit) != 0 {
                flags.insert(flag)
            }
            flagSets.append(flags)
        }
        var keys: [Reference.Key?] = [nil]
        for characters in Self.letters + Self.nonLetters + Self.namedKeys {
            for flags in flagSets {
                keys.append(Reference.Key(modifierFlags: flags, charactersIgnoringModifiers: characters))
            }
        }

        var compared = 0
        var passed = 0
        for modal in [false, true] {
            for mode in [Reference.AppMode.lookup, .management] {
                for target in [Reference.KeyboardTarget.none, .wordList, .detailSearch] {
                    for collapsed in [false, true] {
                        for selectedIndex in [0, 1, 2, 3, Int.max] {
                            for topIsWordList in [false, true] {
                                for columnTarget in Reference.ColumnTarget.allCases {
                                    let original = Reference(
                                        isModalPresented: modal, currentMode: mode, keyboardTarget: target,
                                        isCollapsed: collapsed, selectedIndex: selectedIndex,
                                        topIsWordList: topIsWordList, currentColumnTarget: columnTarget)
                                    for key in keys {
                                        let expected = original.pressesBegan(key)
                                        compared += 1
                                        if expected != nil { passed += 1 }
                                        if Self.viaGate(original, key) != expected {
                                            Issue.record("\(original) \(String(describing: key))")
                                            return
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        // 2 modal x 2 modes x 3 targets x 2 layouts x 5 indices x 2 tops
        // x 5 columns states, each with no key and 18 characters x 64 flag
        // sets.
        #expect(compared == 1200 * (1 + 18 * 64))
        #expect(passed > 0)
    }
}
