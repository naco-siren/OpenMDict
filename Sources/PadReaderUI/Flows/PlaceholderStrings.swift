//
//  PlaceholderStrings.swift
//  PadReaderUI
//
//  The copy of the screen shown for a role that no app registers.
//
//  The screen is for the developer, who sees it while a registration is
//  missing, so the copy is plain English and is not localized.
//

import Foundation
import PadReaderCore

/// The text the placeholder screen shows.
struct PlaceholderStrings: Sendable {
    /// The title above the message.
    var title: String
    /// The message for a role and the kind of slot shown in it.
    var message: @Sendable (FlowRole, FlowSlot.Kind) -> String
    /// The button that leaves a placeholder shown in a column or a modal
    /// sheet.
    var close: String
    /// The button that moves past a placeholder for the step that brings
    /// new content in.
    var continueTitle: String

    init(
        title: String = "Not Available",
        message: @escaping @Sendable (FlowRole, FlowSlot.Kind) -> String = PlaceholderStrings.defaultMessage,
        close: String = "Close",
        continueTitle: String = "Continue"
    ) {
        self.title = title
        self.message = message
        self.close = close
        self.continueTitle = continueTitle
    }

    /// Names the role and the kind by their raw values, which is enough
    /// for a developer to find the missing registration.
    static func defaultMessage(role: FlowRole, kind: FlowSlot.Kind) -> String {
        "No implementation is registered for \(role.rawValue) (\(kind.rawValue))."
    }
}
