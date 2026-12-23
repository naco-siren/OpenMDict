//
//  KeyboardFocusRouter.swift
//  PadReaderCore
//
//  Which of a window's two search fields typed text is meant for.
//
//  A reader window has two fields that take text: the query field above
//  the list of found entries, and the page search field that highlights
//  text in the open pages. Both can be active at once, and each is opened
//  and closed by taps, by key commands and by the other field's rules, in
//  callbacks that arrive in no fixed order. The router keeps the one fact
//  those callbacks have to agree on, the field the user means to type in,
//  and answers each callback with what the shell does to the other field.
//
//  The router never touches a field. The shell tells it what happened and
//  performs the effects it returns, in order. Performing an effect may
//  bring the next callback before the shell is done with the list; by then
//  the router has already changed, which is what the rules below rely on.
//
//  What the router needs to know about the fields it asks through
//  closures, and it asks only on the paths that read the answer. A shell
//  that passes its fields' live state therefore reads each field exactly
//  when a rule looks at it. The closures run inside the call; they must not
//  read or change the router.
//

import Foundation

public struct KeyboardFocusRouter: Equatable, Sendable {

    /// The field typed text is meant for.
    public enum Focus: Equatable, Sendable {
        /// Neither field.
        case neither
        /// The query field above the list of found entries.
        case queryField
        /// The field that highlights text in the open pages.
        case pageSearch
    }

    /// Something the shell does after a callback.
    public enum Effect: Equatable, Sendable {
        /// Deactivate the page search field.
        case dismissPageSearch
        /// Deactivate the query field.
        case dismissQueryField
        /// A main-queue turn later, ask `wantsQueryRefocus` and give the
        /// query field the keyboard when it says so. The wait lets a field
        /// that is still being shown or dismissed settle first.
        case scheduleQueryRefocus
    }

    /// The field typed text is meant for. A new router starts at
    /// `.neither`.
    public private(set) var focus: Focus = .neither

    public init() {}

    /// The query field became active: it takes the focus, and an active
    /// page search field gives way.
    ///
    /// - Parameter pageSearchIsActive: Read once.
    /// - Returns: `[.dismissPageSearch]` when the page search field is
    ///   active, otherwise nothing.
    public mutating func queryFieldDidActivate(pageSearchIsActive: @autoclosure () -> Bool) -> [Effect] {
        focus = .queryField
        return pageSearchIsActive() ? [.dismissPageSearch] : []
    }

    /// The page search field became active: it takes the focus. An active
    /// query field with nothing typed gives way; one with text stays, so
    /// the user can come back to the query.
    ///
    /// - Parameters:
    ///   - queryFieldIsActive: Read once.
    ///   - queryFieldHasText: Read once, and only when the query field is
    ///     active.
    /// - Returns: `[.dismissQueryField]` when the query field is active and
    ///   has no text, otherwise nothing.
    public mutating func pageSearchDidActivate(
        queryFieldIsActive: @autoclosure () -> Bool,
        queryFieldHasText: @autoclosure () -> Bool
    ) -> [Effect] {
        focus = .pageSearch
        return queryFieldIsActive() && !queryFieldHasText() ? [.dismissQueryField] : []
    }

    /// The query field stopped being active.
    ///
    /// When it had the focus, the focus falls back to the page search
    /// field if that is active, and to `.neither` otherwise. When the page
    /// search field has the focus it keeps it, whether the query field
    /// closed because that field took over or the user closed it. With no
    /// focus nothing changes.
    ///
    /// - Parameter pageSearchIsActive: Read once, and only when the query
    ///   field had the focus.
    public mutating func queryFieldDidDeactivate(pageSearchIsActive: @autoclosure () -> Bool) {
        guard focus == .queryField else { return }
        focus = pageSearchIsActive() ? .pageSearch : .neither
    }

    /// The page search field stopped being active.
    ///
    /// - When the query field has the focus, the page search field was
    ///   closed because the query field took over. The focus stays, and the
    ///   query field may still be without the keyboard.
    /// - When the page search field had the focus, the user closed it. The
    ///   focus goes to the query field if that is active, and to
    ///   `.neither` otherwise.
    /// - With no focus nothing changes.
    ///
    /// - Parameter queryFieldIsActive: Read once, and only when the page
    ///   search field had the focus.
    /// - Returns: `[.scheduleQueryRefocus]` when the query field has the
    ///   focus afterwards, otherwise nothing.
    public mutating func pageSearchDidDeactivate(queryFieldIsActive: @autoclosure () -> Bool) -> [Effect] {
        if focus == .queryField {
            return [.scheduleQueryRefocus]
        }
        guard focus == .pageSearch else { return [] }
        if queryFieldIsActive() {
            focus = .queryField
            return [.scheduleQueryRefocus]
        }
        focus = .neither
        return []
    }

    /// Whether the shell gives the query field the keyboard now, a
    /// main-queue turn after `.scheduleQueryRefocus`: the query field still
    /// has the focus, is active, and does not have the keyboard.
    ///
    /// - Parameters:
    ///   - queryFieldIsActive: Read once, and only when the query field has
    ///     the focus.
    ///   - queryFieldHasKeyboard: Read once, and only when the query field
    ///     has the focus and is active.
    public func wantsQueryRefocus(
        queryFieldIsActive: @autoclosure () -> Bool,
        queryFieldHasKeyboard: @autoclosure () -> Bool
    ) -> Bool {
        focus == .queryField && queryFieldIsActive() && !queryFieldHasKeyboard()
    }

    /// What the dismiss command closes: the field that has the focus.
    ///
    /// The focus does not change here; it changes when the field reports
    /// that it stopped being active.
    ///
    /// - Returns: `[.dismissQueryField]` or `[.dismissPageSearch]` for the
    ///   field that has the focus. Nothing when neither has it; the command
    ///   is then free to close something else.
    public func dismissEffects() -> [Effect] {
        switch focus {
        case .queryField: return [.dismissQueryField]
        case .pageSearch: return [.dismissPageSearch]
        case .neither: return []
        }
    }

    /// Forgets the focus. For a change of layout, where the fields of the
    /// layout that goes away do not always report that they stopped being
    /// active.
    public mutating func reset() {
        focus = .neither
    }
}
