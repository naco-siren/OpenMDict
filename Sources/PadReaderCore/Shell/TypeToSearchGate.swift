//
//  TypeToSearchGate.swift
//  PadReaderCore
//
//  Whether a key pressed while no field has the keyboard starts a query.
//
//  With a hardware keyboard a reader can start typing a query without
//  first putting the cursor in the query field: a letter that reaches the
//  shell unhandled opens the field with that letter in it. The gate
//  decides when that happens, so that letters typed for something else (a
//  sheet, a management screen, a key command) are left alone.
//
//  The key arrives as plain values. The shell reads them from the
//  platform's key event; nothing here knows that event's type.
//

import Foundation

public enum TypeToSearchGate {

    /// The text to start a query with when a key is pressed, or `nil` when
    /// the key press is not for the query field and goes on to whoever
    /// handles it next.
    ///
    /// A key starts a query when all of this holds, checked in this order:
    ///
    /// 1. No modal screen is shown.
    /// 2. The shell is browsing, not managing.
    /// 3. Neither search field has the focus.
    /// 4. There is a key.
    /// 5. The list of found entries is in front.
    /// 6. No command modifier is held.
    /// 7. The first of the key's characters is a letter, in any script.
    ///
    /// The text is that first character alone. Digits, punctuation and
    /// space never start a query. A key the platform reports by name
    /// passes rule 7 with the first letter of its name.
    ///
    /// - Parameters:
    ///   - isModalShown: Whether the shell presents a modal screen.
    ///   - isBrowsing: Whether the shell shows its browsing screens rather
    ///     than its management screens.
    ///   - focus: The keyboard focus router's focus.
    ///   - characters: The text of the key with the modifier keys left
    ///     out, as the platform reports it; `nil` when the press carries
    ///     no key. Where the platform reports a key without text, such as
    ///     an arrow key, by a name, this is the name.
    ///   - hasCommandModifier: Whether a modifier key is held that turns
    ///     the press into a command: on a hardware keyboard Command,
    ///     Control or Option. Shift and Caps Lock are not such keys; with
    ///     them a key still types text.
    ///   - queryListIsFrontmost: Whether the list of found entries is what
    ///     the user sees in the place where it lives. Read once, and only
    ///     when rules 1 to 4 hold.
    public static func initialText(
        isModalShown: Bool,
        isBrowsing: Bool,
        focus: KeyboardFocusRouter.Focus,
        characters: String?,
        hasCommandModifier: Bool,
        queryListIsFrontmost: @autoclosure () -> Bool
    ) -> String? {
        guard !isModalShown else { return nil }
        guard isBrowsing, focus == .neither, let characters else { return nil }
        guard queryListIsFrontmost() else { return nil }
        guard !hasCommandModifier,
              let character = characters.first,
              character.isLetter else { return nil }
        return String(character)
    }
}
