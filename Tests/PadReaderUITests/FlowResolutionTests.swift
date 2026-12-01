#if os(iOS)
import Testing
import UIKit
import PadReaderCore
import PadReaderUI

/// Pins how a shell gets its management screens from the factory: the
/// order the screens resolve in, that each shell caches its own instances,
/// and that every outcome reaches the handler of the role it came from.
@MainActor
@Suite
struct FlowResolutionTests {

    private typealias Domain = FakeReferenceDomain

    // MARK: - Helpers

    private func subviews<T: UIView>(of type: T.Type, in view: UIView) -> [T] {
        view.subviews.flatMap { sub -> [T] in
            let match: [T] = (sub as? T).map { [$0] } ?? []
            return match + subviews(of: type, in: sub)
        }
    }

    /// Performs the touch-up actions of the screen's visible button
    /// directly. `sendActions(for:)` routes through the shared application,
    /// which a package test bundle does not have.
    private func tapVisibleButton(in vc: UIViewController) throws {
        vc.loadViewIfNeeded()
        let button = try #require(subviews(of: UIButton.self, in: vc.view).first { !$0.isHidden })
        for target in button.allTargets {
            for action in button.actions(forTarget: target, forControlEvent: .touchUpInside) ?? [] {
                _ = (target as NSObject).perform(Selector(action))
            }
        }
    }

    // MARK: - Resolution

    @Test("A role the app does not register resolves to the placeholder", arguments: [
        FlowRole.sourceInfo, .collectionInfo, .collectionMembers, .boxLabels,
    ])
    func unregisteredRoleGetsPlaceholder(role: FlowRole) throws {
        for presentation in [ManagementPresentation.column, .pushed, .modal] {
            let flow = FakeFlows().resolveFlow(role, presentation: presentation)
            let placeholder = try #require(flow as? UnimplementedFlowViewController)
            #expect(placeholder.role == role)
            #expect(placeholder.presentation == presentation)
            #expect(placeholder.shownSlot == .empty(role))
        }
    }

    @Test("The app's registration wins over the placeholder")
    func registeredFlowWins() throws {
        let flows = FakeRegisteredFlows()

        let shelfInfo = try #require(
            flows.resolveFlow(.collectionInfo, presentation: .pushed) as? FakeShelfInfoFlow
        )
        #expect(shelfInfo.role == .collectionInfo)
        #expect(shelfInfo.presentation == .pushed)

        // Roles it does not register still fall through to the placeholder.
        #expect(flows.resolveFlow(.collectionMembers, presentation: .pushed) is UnimplementedFlowViewController)
        #expect(flows.resolveFlow(.boxLabels, presentation: .pushed) is UnimplementedFlowViewController)
    }

    @Test("Each resolution builds a new instance")
    func resolutionDoesNotMemoize() {
        let placeholders = FakeFlows()
        #expect(placeholders.resolveFlow(.collectionInfo, presentation: .column)
            !== placeholders.resolveFlow(.collectionInfo, presentation: .column))

        let registered = FakeRegisteredFlows()
        #expect(registered.resolveFlow(.collectionInfo, presentation: .column)
            !== registered.resolveFlow(.collectionInfo, presentation: .column))
    }

    // MARK: - Caching per shell

    @Test("A shell keeps the instance it resolved for each role")
    func shellCachesItsInstances() {
        let shell = FakeShell(flows: FakeRegisteredFlows())
        #expect(shell.shelfInfo === shell.shelfInfo)
        #expect(shell.shelfMembers === shell.shelfMembers)
        #expect(shell.boxInfo === shell.boxInfo)
        #expect(shell.boxLabels === shell.boxLabels)

        // The cache holds what the shell resolved for each role.
        #expect(shell.shelfInfo is FakeShelfInfoFlow)
        #expect(shell.boxLabels.role == .boxLabels)
        #expect(shell.boxInfo.presentation == .column)
    }

    @Test("Two shells never share an instance")
    func shellsHoldDistinctInstances() {
        let flows = FakeRegisteredFlows()
        let regular = FakeShell(flows: flows, presentation: .column)
        let compact = FakeShell(flows: flows, presentation: .pushed)

        #expect(regular.shelfInfo !== compact.shelfInfo)
        #expect(regular.shelfMembers !== compact.shelfMembers)
        #expect(regular.boxInfo !== compact.boxInfo)
        #expect(regular.boxLabels !== compact.boxLabels)
        #expect(regular.shelfInfo.presentation == .column)
        #expect(compact.shelfInfo.presentation == .pushed)
    }

    // MARK: - Outcome origin

    @Test("Close on the shelf placeholder reaches only the shelf handler")
    func placeholderCloseReachesItsRole() throws {
        let shell = FakeShell(flows: FakeFlows())
        shell.installHandlers()

        try tapVisibleButton(in: shell.shelfInfo)

        #expect(shell.records == [FakeShell.Record(role: .collectionInfo, outcome: .dismissed)])
    }

    @Test("An outcome from a registered screen reaches its role's handler")
    func registeredOutcomeReachesItsRole() throws {
        let shell = FakeShell(flows: FakeRegisteredFlows())
        shell.installHandlers()
        let shelfInfo = try #require(shell.shelfInfo as? FakeShelfInfoFlow)

        shelfInfo.finish(.collectionCreated(id: Domain.correspondence.id))
        shelfInfo.finish(.showSecondary(.collectionMembers(Domain.correspondence.id)))

        #expect(shell.records == [
            FakeShell.Record(role: .collectionInfo, outcome: .collectionCreated(id: Domain.correspondence.id)),
            FakeShell.Record(
                role: .collectionInfo,
                outcome: .showSecondary(.collectionMembers(Domain.correspondence.id))
            ),
        ])
    }

    @Test("present(_:) through a cached instance reaches that instance")
    func presentReachesCachedInstance() throws {
        let shell = FakeShell(flows: FakeRegisteredFlows())
        shell.installHandlers()

        shell.shelfInfo.present(.collectionDetail(Domain.correspondence.id))
        shell.shelfInfo.present(.defaultCollectionDetail(Domain.everything.id))
        let shelfInfo = try #require(shell.shelfInfo as? FakeShelfInfoFlow)
        #expect(shelfInfo.presentedSlots == [
            .collectionDetail(Domain.correspondence.id),
            .defaultCollectionDetail(Domain.everything.id),
        ])

        shell.shelfMembers.present(.collectionMemberOrder(Domain.everything.id))
        shell.boxLabels.present(.boxLabels(Domain.letters.id))
        let members = try #require(shell.shelfMembers as? UnimplementedFlowViewController)
        let labels = try #require(shell.boxLabels as? UnimplementedFlowViewController)
        #expect(members.shownSlot == .collectionMemberOrder(Domain.everything.id))
        #expect(labels.shownSlot == .boxLabels(Domain.letters.id))

        // Presenting reports nothing.
        #expect(shell.records.isEmpty)
    }
}
#endif
