//
//  ReaderFlows.swift
//  PadReaderUI
//
//  The factory through which an app registers its management screens.
//
//  Shells ask it for one screen per role and cache what it returns, so a
//  shell keeps the same instance for as long as it lives and two shells
//  never share one.
//

#if os(iOS)
import Foundation
import PadReaderCore

/// Builds the management screens an app registers, keyed by role.
@MainActor
public protocol ReaderFlows {
    /// Builds the screen for `role`, shown with `presentation`.
    ///
    /// Every call builds a new instance; the factory does not memoize.
    /// Callers that need a stable screen keep the instance they receive.
    ///
    /// Returns nil when the app registers no screen for `role`.
    func makeFlow(
        _ role: FlowRole,
        presentation: ManagementPresentation
    ) -> (any ManagementFlow)?
}

extension ReaderFlows {
    /// Returns the screen a shell shows for `role`, shown with
    /// `presentation`.
    ///
    /// Shells call this rather than `makeFlow`, so the framework owns the
    /// resolution order: the app's registration first, then the
    /// framework's default screen for the role, then a placeholder. The
    /// framework ships no default screens, so a role the app does not
    /// register gets the placeholder. Like `makeFlow`, every call builds a
    /// new instance.
    public func resolveFlow(
        _ role: FlowRole,
        presentation: ManagementPresentation
    ) -> any ManagementFlow {
        makeFlow(role, presentation: presentation)
            ?? UnimplementedFlowViewController(role: role, presentation: presentation)
    }
}
#endif
