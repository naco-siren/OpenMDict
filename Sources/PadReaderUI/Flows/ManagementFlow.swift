//
//  ManagementFlow.swift
//  PadReaderUI
//
//  The screen side of the management flows.
//
//  A shell keeps one instance per role and drives it with slots. The
//  screen reports back through `onFinished` instead of navigating the shell
//  itself, so each layout decides how to respond to the same outcome.
//

#if os(iOS)
import UIKit
import PadReaderCore

/// A management screen that a shell shows for one role.
@MainActor
public protocol ManagementFlow: UIViewController {
    /// The role this screen fills. It matches the role of every slot the
    /// shell presents to it.
    var role: FlowRole { get }

    /// Where the shell shows this screen.
    var presentation: ManagementPresentation { get }

    /// Receives every outcome the screen reports. The shell installs one
    /// handler per role.
    var onFinished: ((FlowOutcome) -> Void)? { get set }

    /// Shows the content the slot describes. `FlowSlot.empty(role)` is the
    /// idle state.
    func present(_ slot: FlowSlot)

    /// Takes a file the system hands to the app, such as one opened from
    /// another app. Returns whether the screen accepted it.
    ///
    /// There is no default: a screen that takes no files returns false
    /// itself. A default would quietly stand in for a screen whose own
    /// method no longer matches this signature, and files would be dropped.
    @discardableResult
    func handleIncomingFile(_ url: URL) -> Bool
}
#endif
