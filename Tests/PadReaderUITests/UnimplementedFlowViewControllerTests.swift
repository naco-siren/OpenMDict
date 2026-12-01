#if os(iOS)
import Testing
import UIKit
import PadReaderCore
@testable import PadReaderUI

/// Pins how the placeholder screen offers its way out for each
/// presentation, and that it reports leaving instead of navigating.
@MainActor
@Suite(.serialized)
struct UnimplementedFlowViewControllerTests {

    // MARK: - Helpers

    private func loaded(
        _ role: FlowRole,
        _ presentation: ManagementPresentation
    ) -> UnimplementedFlowViewController {
        let vc = UnimplementedFlowViewController(role: role, presentation: presentation)
        vc.loadViewIfNeeded()
        return vc
    }

    private func subviews<T: UIView>(of type: T.Type, in view: UIView) -> [T] {
        view.subviews.flatMap { sub -> [T] in
            let match: [T] = (sub as? T).map { [$0] } ?? []
            return match + subviews(of: type, in: sub)
        }
    }

    /// The action button, when the screen shows one.
    private func visibleButton(in vc: UIViewController) -> UIButton? {
        subviews(of: UIButton.self, in: vc.view).first { !$0.isHidden }
    }

    private func labelTexts(in vc: UIViewController) -> [String] {
        subviews(of: UILabel.self, in: vc.view).filter { !$0.isHidden }.compactMap(\.text)
    }

    /// Performs the button's touch-up actions directly. `sendActions(for:)`
    /// routes through the shared application, which a package test bundle
    /// does not have, so the actions would never run.
    private func tap(_ button: UIButton) {
        for target in button.allTargets {
            for action in button.actions(forTarget: target, forControlEvent: .touchUpInside) ?? [] {
                _ = (target as NSObject).perform(Selector(action))
            }
        }
    }

    // MARK: - Buttons

    @Test("A placeholder in a column or a modal sheet offers Close", arguments: [
        ManagementPresentation.column, .modal,
    ])
    func closeButton(presentation: ManagementPresentation) throws {
        let vc = loaded(.collectionInfo, presentation)
        #expect(vc.view.backgroundColor == .systemBackground)
        let button = try #require(visibleButton(in: vc))
        #expect(button.configuration?.title == "Close")
    }

    @Test("Close reports .dismissed and leaves navigation to the shell", arguments: [
        ManagementPresentation.column, .modal,
    ])
    func closeFiresDismissed(presentation: ManagementPresentation) throws {
        let vc = loaded(.sourceInfo, presentation)
        let nav = UINavigationController(rootViewController: UIViewController())
        nav.pushViewController(vc, animated: false)
        var outcomes: [FlowOutcome] = []
        vc.onFinished = { outcomes.append($0) }

        let button = try #require(visibleButton(in: vc))
        tap(button)

        #expect(outcomes == [.dismissed])
        #expect(nav.viewControllers.last === vc)
    }

    @Test("A pushed placeholder shows no button; the back button applies")
    func pushedHasNoButton() {
        let vc = loaded(.collectionMembers, .pushed)
        #expect(visibleButton(in: vc) == nil)
        #expect(vc.actionTitle == nil)
    }

    @Test("The step that brings content in offers Continue in every presentation", arguments: [
        ManagementPresentation.column, .pushed, .modal,
    ])
    func acquireContentShowsContinue(presentation: ManagementPresentation) throws {
        let vc = loaded(.sourceInfo, presentation)
        var outcomes: [FlowOutcome] = []
        vc.onFinished = { outcomes.append($0) }
        vc.present(.acquireContent)

        let button = try #require(visibleButton(in: vc))
        #expect(button.configuration?.title == "Continue")
        tap(button)
        #expect(outcomes == [.dismissed])
    }

    @Test("Custom copy replaces the defaults")
    func customStrings() throws {
        let vc = UnimplementedFlowViewController(
            role: .collectionInfo,
            presentation: .column,
            strings: PlaceholderStrings(
                title: "Missing", message: { _, kind in "kind \(kind.rawValue)" }, close: "Done"
            )
        )
        vc.loadViewIfNeeded()
        let button = try #require(visibleButton(in: vc))
        #expect(button.configuration?.title == "Done")
        #expect(labelTexts(in: vc).contains("Missing"))
        #expect(labelTexts(in: vc).contains("kind empty"))
    }

    // MARK: - Slots

    @Test("The screen starts on the role's empty slot")
    func startsEmpty() {
        let vc = UnimplementedFlowViewController(role: .collectionMembers, presentation: .column)
        #expect(vc.shownSlot == .empty(.collectionMembers))
        #expect(vc.role == .collectionMembers)
        #expect(vc.presentation == .column)
    }

    @Test("present(_:) updates the shown slot and the message")
    func presentUpdatesSlotAndMessage() {
        let vc = loaded(.collectionInfo, .column)
        #expect(labelTexts(in: vc).contains("Not Available"))
        #expect(labelTexts(in: vc).contains(
            "No implementation is registered for collectionInfo (empty)."
        ))

        vc.present(.collectionDetail("c1"))

        #expect(vc.shownSlot == .collectionDetail("c1"))
        #expect(vc.message == "No implementation is registered for collectionInfo (collectionDetail).")
        #expect(labelTexts(in: vc).contains(vc.message))
    }

    @Test("A placeholder declines incoming files")
    func declinesIncomingFiles() {
        let vc = UnimplementedFlowViewController(role: .sourceInfo, presentation: .column)
        #expect(vc.handleIncomingFile(URL(fileURLWithPath: "/tmp/x")) == false)
    }

    @Test("A subclass that accepts files is reached through the protocol")
    func subclassAcceptsFilesThroughProtocol() {
        final class Accepting: UnimplementedFlowViewController {
            override func handleIncomingFile(_ url: URL) -> Bool { true }
        }
        let flow: any ManagementFlow = Accepting(role: .sourceInfo, presentation: .column)
        #expect(flow.handleIncomingFile(URL(fileURLWithPath: "/tmp/x")))
    }

    // MARK: - Debug log

    #if DEBUG
    @Test("The log fires once per role and kind pair")
    func logsOncePerPair() {
        let savedSink = UnimplementedFlowViewController.logSink
        let savedPairs = UnimplementedFlowViewController.loggedPairs
        defer {
            UnimplementedFlowViewController.logSink = savedSink
            UnimplementedFlowViewController.loggedPairs = savedPairs
        }
        var lines: [String] = []
        UnimplementedFlowViewController.logSink = { lines.append($0) }
        UnimplementedFlowViewController.loggedPairs = []

        let first = UnimplementedFlowViewController(role: .collectionInfo, presentation: .column)
        #expect(lines.count == 1)

        // The same pair from another instance or a second present stays quiet.
        _ = UnimplementedFlowViewController(role: .collectionInfo, presentation: .pushed)
        first.present(.empty(.collectionInfo))
        #expect(lines.count == 1)

        // A new kind for the same role, and a new role, each log once.
        first.present(.collectionDetail("c1"))
        first.present(.collectionDetail("c2"))
        #expect(lines.count == 2)
        _ = UnimplementedFlowViewController(role: FlowRole("appDeclared"), presentation: .modal)
        #expect(lines.count == 3)

        #expect(lines[0].contains("collectionInfo") && lines[0].contains("empty"))
        #expect(lines[1].contains("collectionInfo") && lines[1].contains("collectionDetail"))
        #expect(lines[2].contains("appDeclared"))
    }
    #endif
}
#endif
