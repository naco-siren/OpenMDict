//
//  PlaceholderStrings.swift
//  PadReaderUI
//
//  The copy of the screen shown for a role that no app registers.
//
//  The framework ships no string catalog, so the defaults are plain
//  English; an app that localizes passes its own strings.
//

import Foundation
import PadReaderCore

/// The text the placeholder screen shows.
public struct PlaceholderStrings: Sendable {
    /// The title above the message.
    public var title: String
    /// The message for a role and the kind of slot shown in it.
    public var message: @Sendable (FlowRole, FlowSlot.Kind) -> String
    /// The button that leaves a placeholder shown in a column or a modal
    /// sheet.
    public var close: String
    /// The button that moves past a placeholder for the step that brings
    /// new content in.
    public var continueTitle: String

    public init(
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
    public static func defaultMessage(role: FlowRole, kind: FlowSlot.Kind) -> String {
        "No implementation is registered for \(role.rawValue) (\(kind.rawValue))."
    }
}
