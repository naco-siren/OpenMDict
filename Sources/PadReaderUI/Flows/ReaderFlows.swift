//
//  ReaderFlows.swift
//  PadReaderUI
//
//  The factory through which an app registers its management screens.
//
//  The framework has screens of its own for the collection roles. An app
//  that hands over its library through `collectionManagement` gets them for
//  the collection roles it does not build itself.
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

    /// The library, copy and symbols of the framework's collection screens,
    /// or nil for none. With it, `.collectionInfo` resolves to a
    /// `CollectionInfoViewController` and `.collectionMembers` to a
    /// `CollectionMembersViewController` unless `makeFlow` builds them.
    /// Each screen reads this once, when it is built; the data sources of
    /// the two must share one draft of a new collection.
    var collectionManagement: CollectionManagement? { get }
}

extension ReaderFlows {
    /// Returns the screen a shell shows for `role`, shown with
    /// `presentation`.
    ///
    /// Shells call this rather than `makeFlow`, so the framework owns the
    /// resolution order: the app's registration first, then the
    /// framework's default screen for the role, then a placeholder. The
    /// framework's default screens are the collection screens, built over
    /// `collectionManagement` when it is not nil; any other role the app
    /// does not register gets the placeholder. Like `makeFlow`, every call
    /// builds a new instance.
    public func resolveFlow(
        _ role: FlowRole,
        presentation: ManagementPresentation
    ) -> any ManagementFlow {
        makeFlow(role, presentation: presentation)
            ?? defaultFlow(role, presentation: presentation)
            ?? UnimplementedFlowViewController(role: role, presentation: presentation)
    }

    /// The framework's own screen for `role`, or nil when it has none.
    private func defaultFlow(
        _ role: FlowRole,
        presentation: ManagementPresentation
    ) -> (any ManagementFlow)? {
        guard let management = collectionManagement else { return nil }
        if role == .collectionInfo {
            return CollectionInfoViewController(management: management, presentation: presentation)
        }
        if role == .collectionMembers {
            return CollectionMembersViewController(management: management, presentation: presentation)
        }
        return nil
    }
}
#endif
