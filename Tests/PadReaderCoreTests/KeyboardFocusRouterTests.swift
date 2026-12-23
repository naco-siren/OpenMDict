import Testing
import Foundation
@testable import PadReaderCore

/// The router against the first app's keyboard routing as of commit
/// 185c0fde, which keeps a `keyboardTarget` of `.none`, `.wordList` or
/// `.detailSearch` in
/// `Apps/iOS/OpenMDict-iOS/OpenMDict-iOS/Screens/MainSplitViewController.swift`
/// (lines 1264-1281 and 1378-1454; line numbers are of that file at that
/// commit). Here `.none` is `.neither`, `.wordList` is `.queryField` and
/// `.detailSearch` is `.pageSearch`.
///
/// Every table below lists every combination of the focus before the call
/// and of the answers the shell can give. A row also says which answers
/// the router asks for, in order, because the app reads them from live
/// views and only on the paths its rules need.
@Suite
struct KeyboardFocusRouterTests {

    typealias Focus = KeyboardFocusRouter.Focus
    typealias Effect = KeyboardFocusRouter.Effect

    static let everyFocus: [Focus] = [.neither, .queryField, .pageSearch]

    /// A router whose focus is `focus`, reached through the public calls.
    static func router(at focus: Focus) -> KeyboardFocusRouter {
        var router = KeyboardFocusRouter()
        switch focus {
        case .neither:
            break
        case .queryField:
            _ = router.queryFieldDidActivate(pageSearchIsActive: false)
        case .pageSearch:
            _ = router.pageSearchDidActivate(queryFieldIsActive: false, queryFieldHasText: false)
        }
        return router
    }

    /// Records the answers a call asks for.
    final class Asked {
        var names: [String] = []
        func answer(_ name: String, _ value: Bool) -> Bool {
            names.append(name)
            return value
        }
    }

    @Test("A new router has no focus, and each focus can be reached")
    func startAndSetup() {
        #expect(KeyboardFocusRouter().focus == .neither)
        for focus in Self.everyFocus {
            #expect(Self.router(at: focus).focus == focus)
        }
    }

    // MARK: - The query field becomes active

    /// Lines 1382-1387:
    ///
    ///     keyboardTarget = .wordList
    ///     if activeDetailContainer.isSearchActive { activeDetailContainer.dismissSearch() }
    @Test("The query field takes the focus and closes an active page search", arguments: [
        (Focus.neither, false, Focus.queryField, [Effect]()),
        (.neither, true, .queryField, [.dismissPageSearch]),
        (.queryField, false, .queryField, []),
        (.queryField, true, .queryField, [.dismissPageSearch]),
        (.pageSearch, false, .queryField, []),
        (.pageSearch, true, .queryField, [.dismissPageSearch]),
    ])
    func queryFieldDidActivate(before: Focus, pageSearchIsActive: Bool, after: Focus, effects: [Effect]) {
        var router = Self.router(at: before)
        let asked = Asked()
        let result = router.queryFieldDidActivate(pageSearchIsActive: asked.answer("pageSearchIsActive", pageSearchIsActive))
        #expect(result == effects)
        #expect(router.focus == after)
        #expect(asked.names == ["pageSearchIsActive"])
    }

    // MARK: - The page search becomes active

    /// Lines 1392-1397:
    ///
    ///     keyboardTarget = .detailSearch
    ///     if activeWordListVC.isSearchBarActive && !activeWordListVC.hasSearchText {
    ///         activeWordListVC.dismissSearchBar()
    ///     }
    @Test("The page search takes the focus and closes an active, empty query field", arguments: [
        // before, field active, field has text, after, effects, asked
        (Focus.neither, false, false, Focus.pageSearch, [Effect](), ["active"]),
        (.neither, false, true, .pageSearch, [], ["active"]),
        (.neither, true, false, .pageSearch, [.dismissQueryField], ["active", "text"]),
        (.neither, true, true, .pageSearch, [], ["active", "text"]),
        (.queryField, false, false, .pageSearch, [], ["active"]),
        (.queryField, false, true, .pageSearch, [], ["active"]),
        (.queryField, true, false, .pageSearch, [.dismissQueryField], ["active", "text"]),
        (.queryField, true, true, .pageSearch, [], ["active", "text"]),
        (.pageSearch, false, false, .pageSearch, [], ["active"]),
        (.pageSearch, false, true, .pageSearch, [], ["active"]),
        (.pageSearch, true, false, .pageSearch, [.dismissQueryField], ["active", "text"]),
        (.pageSearch, true, true, .pageSearch, [], ["active", "text"]),
    ])
    func pageSearchDidActivate(
        before: Focus, active: Bool, hasText: Bool, after: Focus, effects: [Effect], expectedAsked: [String]
    ) {
        var router = Self.router(at: before)
        let asked = Asked()
        let result = router.pageSearchDidActivate(
            queryFieldIsActive: asked.answer("active", active),
            queryFieldHasText: asked.answer("text", hasText)
        )
        #expect(result == effects)
        #expect(router.focus == after)
        #expect(asked.names == expectedAsked)
    }

    // MARK: - The query field stops being active

    /// Lines 1406-1411:
    ///
    ///     guard keyboardTarget == .wordList else { return }
    ///     keyboardTarget = activeDetailContainer.isSearchActive ? .detailSearch : .none
    @Test("A query field that had the focus hands it to an active page search, else to nothing", arguments: [
        // before, page search active, after, asked
        (Focus.neither, false, Focus.neither, [String]()),
        (.neither, true, .neither, []),
        (.queryField, false, .neither, ["pageSearchIsActive"]),
        (.queryField, true, .pageSearch, ["pageSearchIsActive"]),
        (.pageSearch, false, .pageSearch, []),
        (.pageSearch, true, .pageSearch, []),
    ])
    func queryFieldDidDeactivate(before: Focus, pageSearchIsActive: Bool, after: Focus, expectedAsked: [String]) {
        var router = Self.router(at: before)
        let asked = Asked()
        router.queryFieldDidDeactivate(pageSearchIsActive: asked.answer("pageSearchIsActive", pageSearchIsActive))
        #expect(router.focus == after)
        #expect(asked.names == expectedAsked)
    }

    // MARK: - The page search stops being active

    /// Lines 1424-1439:
    ///
    ///     if keyboardTarget == .wordList {
    ///         scheduleWordListRefocusIfNeeded()
    ///         return
    ///     }
    ///     guard keyboardTarget == .detailSearch else { return }
    ///     if activeWordListVC.isSearchBarActive {
    ///         keyboardTarget = .wordList
    ///         scheduleWordListRefocusIfNeeded()
    ///     } else {
    ///         keyboardTarget = .none
    ///     }
    @Test("A closed page search leaves the focus with the query field, or hands it over, and asks for a refocus", arguments: [
        // before, field active, after, effects, asked
        (Focus.neither, false, Focus.neither, [Effect](), [String]()),
        (.neither, true, .neither, [], []),
        (.queryField, false, .queryField, [.scheduleQueryRefocus], []),
        (.queryField, true, .queryField, [.scheduleQueryRefocus], []),
        (.pageSearch, false, .neither, [], ["queryFieldIsActive"]),
        (.pageSearch, true, .queryField, [.scheduleQueryRefocus], ["queryFieldIsActive"]),
    ])
    func pageSearchDidDeactivate(
        before: Focus, queryFieldIsActive: Bool, after: Focus, effects: [Effect], expectedAsked: [String]
    ) {
        var router = Self.router(at: before)
        let asked = Asked()
        let result = router.pageSearchDidDeactivate(queryFieldIsActive: asked.answer("queryFieldIsActive", queryFieldIsActive))
        #expect(result == effects)
        #expect(router.focus == after)
        #expect(asked.names == expectedAsked)
    }

    // MARK: - The deferred refocus

    /// Lines 1448-1452, the guard of the deferred block:
    ///
    ///     guard let self,
    ///           self.keyboardTarget == .wordList,
    ///           self.activeWordListVC.isSearchBarActive,
    ///           !self.activeWordListVC.isSearchBarFirstResponder else { return }
    ///     self.activeWordListVC.refocusSearchBar()
    @Test("The refocus happens only for a focused, active query field without the keyboard", arguments: [
        // focus, field active, field has keyboard, refocus, asked
        (Focus.neither, false, false, false, [String]()),
        (.neither, false, true, false, []),
        (.neither, true, false, false, []),
        (.neither, true, true, false, []),
        (.queryField, false, false, false, ["active"]),
        (.queryField, false, true, false, ["active"]),
        (.queryField, true, false, true, ["active", "keyboard"]),
        (.queryField, true, true, false, ["active", "keyboard"]),
        (.pageSearch, false, false, false, []),
        (.pageSearch, false, true, false, []),
        (.pageSearch, true, false, false, []),
        (.pageSearch, true, true, false, []),
    ])
    func wantsQueryRefocus(focus: Focus, active: Bool, hasKeyboard: Bool, refocus: Bool, expectedAsked: [String]) {
        let router = Self.router(at: focus)
        let asked = Asked()
        let result = router.wantsQueryRefocus(
            queryFieldIsActive: asked.answer("active", active),
            queryFieldHasKeyboard: asked.answer("keyboard", hasKeyboard)
        )
        #expect(result == refocus)
        #expect(router.focus == focus)
        #expect(asked.names == expectedAsked)
    }

    // MARK: - The dismiss command and the layout change

    /// Lines 1266-1275, the head of `dismissShortcut()`:
    ///
    ///     switch keyboardTarget {
    ///     case .wordList:     activeWordListVC.dismissSearchBar(); return
    ///     case .detailSearch: activeDetailContainer.dismissSearch(); return
    ///     case .none:         break
    ///     }
    @Test("The dismiss command closes the field that has the focus and leaves the focus alone", arguments: [
        (Focus.neither, [Effect]()),
        (.queryField, [.dismissQueryField]),
        (.pageSearch, [.dismissPageSearch]),
    ])
    func dismissEffects(focus: Focus, effects: [Effect]) {
        let router = Self.router(at: focus)
        #expect(router.dismissEffects() == effects)
        #expect(router.focus == focus)
    }

    /// Lines 229-232, `resetKeyboardStateForLayoutTransition()`:
    /// `keyboardTarget = .none`.
    @Test("A reset forgets the focus", arguments: everyFocus)
    func reset(focus: Focus) {
        var router = Self.router(at: focus)
        router.reset()
        #expect(router.focus == .neither)
        #expect(router == KeyboardFocusRouter())
    }

    // MARK: - Callbacks in the order a shell sees them

    @Test("The query command during a page search: the page search closes, the focus stays with the query field")
    func queryCommandDuringPageSearch() {
        var router = Self.router(at: .pageSearch)
        // The query field reports first; the shell performs the effect,
        // and the page search reports its end before the shell returns.
        #expect(router.queryFieldDidActivate(pageSearchIsActive: true) == [.dismissPageSearch])
        #expect(router.pageSearchDidDeactivate(queryFieldIsActive: true) == [.scheduleQueryRefocus])
        #expect(router.focus == .queryField)
        // A turn later the field is active without the keyboard.
        #expect(router.wantsQueryRefocus(queryFieldIsActive: true, queryFieldHasKeyboard: false))
        #expect(router.dismissEffects() == [.dismissQueryField])
    }

    @Test("The find command over an empty query field: the field closes, the focus stays with the page search")
    func findCommandOverEmptyQueryField() {
        var router = Self.router(at: .queryField)
        #expect(router.pageSearchDidActivate(queryFieldIsActive: true, queryFieldHasText: false) == [.dismissQueryField])
        router.queryFieldDidDeactivate(pageSearchIsActive: true)
        #expect(router.focus == .pageSearch)
        #expect(router.dismissEffects() == [.dismissPageSearch])
        // The user closes the page search; no field is left.
        #expect(router.pageSearchDidDeactivate(queryFieldIsActive: false) == [])
        #expect(router.focus == .neither)
        #expect(router.dismissEffects() == [])
    }

    @Test("The find command over a typed query keeps the field, and the focus returns to it")
    func findCommandOverTypedQuery() {
        var router = Self.router(at: .queryField)
        #expect(router.pageSearchDidActivate(queryFieldIsActive: true, queryFieldHasText: true) == [])
        #expect(router.focus == .pageSearch)
        #expect(router.pageSearchDidDeactivate(queryFieldIsActive: true) == [.scheduleQueryRefocus])
        #expect(router.focus == .queryField)
        // By the next turn the field took the keyboard itself.
        #expect(!router.wantsQueryRefocus(queryFieldIsActive: true, queryFieldHasKeyboard: true))
    }

    @Test("Closing the query field while a page search is active hands the focus over")
    func closingQueryFieldOverPageSearch() {
        var router = Self.router(at: .queryField)
        router.queryFieldDidDeactivate(pageSearchIsActive: true)
        #expect(router.focus == .pageSearch)
        router.queryFieldDidDeactivate(pageSearchIsActive: false)
        #expect(router.focus == .pageSearch)
    }

    @Test("After a reset a late report from either field changes nothing")
    func lateReportsAfterReset() {
        for before in Self.everyFocus {
            var router = Self.router(at: before)
            router.reset()
            router.queryFieldDidDeactivate(pageSearchIsActive: true)
            #expect(router.focus == .neither)
            #expect(router.pageSearchDidDeactivate(queryFieldIsActive: true) == [])
            #expect(router.focus == .neither)
            #expect(!router.wantsQueryRefocus(queryFieldIsActive: true, queryFieldHasKeyboard: false))
        }
    }
}
