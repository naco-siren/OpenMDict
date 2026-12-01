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
#endif
