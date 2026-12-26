#if os(iOS)
import UIKit
import PadReaderCore
@testable import PadReaderUI

// The fake domain's management screens, and a shell that holds them the way
// an app's shells do.

extension FlowRole {
    /// A role the fake domain declares itself: the labels attached to a box.
    static let boxLabels = FlowRole("boxLabels")
}

extension FlowSlot.Kind {
    static let boxLabels = FlowSlot.Kind("boxLabels")
}

extension FlowSlot {
    static func boxLabels(_ boxID: String) -> FlowSlot {
        FlowSlot(role: .boxLabels, kind: .boxLabels, targetID: boxID)
    }
}

/// Registers no screen, so every role resolves to the placeholder.
struct FakeFlows: ReaderFlows {
    func makeFlow(
        _ role: FlowRole,
        presentation: ManagementPresentation
    ) -> (any ManagementFlow)? {
        nil
    }

    var collectionManagement: CollectionManagement? { nil }
}

/// Registers the fake domain's shelf screen for `.collectionInfo` and
/// nothing else.
struct FakeRegisteredFlows: ReaderFlows {
    func makeFlow(
        _ role: FlowRole,
        presentation: ManagementPresentation
    ) -> (any ManagementFlow)? {
        guard role == .collectionInfo else { return nil }
        return FakeShelfInfoFlow(presentation: presentation)
    }

    var collectionManagement: CollectionManagement? { nil }
}

/// Hands the framework the archive's shelves, so the collection roles get
/// the framework's screens, unless the shelf screen is registered.
struct FakeShelfFlows: ReaderFlows {
    let registersShelfInfo: Bool
    let library = FakeShelfLibrary()

    func makeFlow(
        _ role: FlowRole,
        presentation: ManagementPresentation
    ) -> (any ManagementFlow)? {
        guard registersShelfInfo, role == .collectionInfo else { return nil }
        return FakeShelfInfoFlow(presentation: presentation)
    }

    var collectionManagement: CollectionManagement? {
        CollectionManagement(dataSource: library, symbols: FakeReferenceDomain.shelfSymbols)
    }
}

/// The fake domain's shelf screen. It records every slot it is shown and
/// reports outcomes only when a test asks it to.
@MainActor
final class FakeShelfInfoFlow: UIViewController, ManagementFlow {
    let role = FlowRole.collectionInfo
    let presentation: ManagementPresentation
    var onFinished: ((FlowOutcome) -> Void)?

    private(set) var presentedSlots: [FlowSlot] = []

    init(presentation: ManagementPresentation) {
        self.presentation = presentation
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func present(_ slot: FlowSlot) {
        presentedSlots.append(slot)
    }

    func handleIncomingFile(_ url: URL) -> Bool { false }

    func finish(_ outcome: FlowOutcome) {
        onFinished?(outcome)
    }
}

/// Holds the management screens the way an app's shell does: one cached
/// instance per role, resolved through the factory on first use, and one
/// outcome handler per role.
@MainActor
final class FakeShell {

    /// One outcome together with the role whose handler received it.
    struct Record: Equatable {
        let role: FlowRole
        let outcome: FlowOutcome
    }

    private let flows: any ReaderFlows
    let presentation: ManagementPresentation

    private(set) var records: [Record] = []

    lazy var shelfInfo: any ManagementFlow = flows.resolveFlow(.collectionInfo, presentation: presentation)
    lazy var shelfMembers: any ManagementFlow = flows.resolveFlow(.collectionMembers, presentation: presentation)
    lazy var boxInfo: any ManagementFlow = flows.resolveFlow(.sourceInfo, presentation: presentation)
    lazy var boxLabels: any ManagementFlow = flows.resolveFlow(.boxLabels, presentation: presentation)

    init(flows: any ReaderFlows, presentation: ManagementPresentation = .column) {
        self.flows = flows
        self.presentation = presentation
    }

    /// Installs one handler per role. Each handler records under its own
    /// role, so a test sees which screen an outcome came from.
    func installHandlers() {
        boxInfo.onFinished = { [weak self] in self?.handleBoxInfo($0) }
        boxLabels.onFinished = { [weak self] in self?.handleBoxLabels($0) }
        shelfInfo.onFinished = { [weak self] in self?.handleShelfInfo($0) }
        shelfMembers.onFinished = { [weak self] in self?.handleShelfMembers($0) }
    }

    private func handleBoxInfo(_ outcome: FlowOutcome) {
        records.append(Record(role: .sourceInfo, outcome: outcome))
    }

    private func handleBoxLabels(_ outcome: FlowOutcome) {
        records.append(Record(role: .boxLabels, outcome: outcome))
    }

    private func handleShelfInfo(_ outcome: FlowOutcome) {
        records.append(Record(role: .collectionInfo, outcome: outcome))
    }

    private func handleShelfMembers(_ outcome: FlowOutcome) {
        records.append(Record(role: .collectionMembers, outcome: outcome))
    }
}
#endif
