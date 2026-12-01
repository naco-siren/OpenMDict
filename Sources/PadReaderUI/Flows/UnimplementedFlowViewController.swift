//
//  UnimplementedFlowViewController.swift
//  PadReaderUI
//
//  The screen a shell shows for a role that neither the app nor the
//  framework fills.
//
//  It keeps the shell's navigation working while a role has no screen:
//  it accepts every slot, says which role and kind are missing, and offers
//  the way out its presentation calls for. Leaving is reported through
//  `onFinished`, so the shell decides what happens next, exactly as it
//  does for a real screen. The framework links into app extensions, so
//  this screen uses no application-only API.
//

#if os(iOS)
import UIKit
import PadReaderCore

/// Stands in for a management screen no one registers.
@MainActor
open class UnimplementedFlowViewController: UIViewController, ManagementFlow {

    public let role: FlowRole
    public let presentation: ManagementPresentation
    public var onFinished: ((FlowOutcome) -> Void)?

    /// The text the screen shows.
    public let strings: PlaceholderStrings

    /// The slot most recently presented; `.empty(role)` until the shell
    /// presents one.
    public private(set) var shownSlot: FlowSlot

    /// Built with the screen, so `present(_:)` can configure it before the
    /// view loads.
    let emptyStateView = EmptyStateView(frame: .zero)

    public init(
        role: FlowRole,
        presentation: ManagementPresentation,
        strings: PlaceholderStrings = .init()
    ) {
        self.role = role
        self.presentation = presentation
        self.strings = strings
        self.shownSlot = .empty(role)
        super.init(nibName: nil, bundle: nil)
        applyShownSlot()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    open override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground

        emptyStateView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(emptyStateView)
        let guide = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            emptyStateView.topAnchor.constraint(equalTo: guide.topAnchor),
            emptyStateView.bottomAnchor.constraint(equalTo: guide.bottomAnchor),
            emptyStateView.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
            emptyStateView.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
        ])
    }

    // MARK: - ManagementFlow

    open func present(_ slot: FlowSlot) {
        shownSlot = slot
        applyShownSlot()
    }

    /// Open, so a subclass that accepts files is reached through
    /// `ManagementFlow`.
    @discardableResult
    open func handleIncomingFile(_ url: URL) -> Bool {
        false
    }

    // MARK: - Content

    /// The button title for the shown slot, or nil when the screen offers
    /// no button. A pushed screen leaves through the navigation bar's back
    /// button; the step that brings content in always offers a way on.
    var actionTitle: String? {
        if shownSlot.kind == .acquireContent {
            return strings.continueTitle
        }
        switch presentation {
        case .column, .modal:
            return strings.close
        case .pushed:
            return nil
        }
    }

    /// The message for the shown slot, named by this screen's role.
    var message: String {
        strings.message(role, shownSlot.kind)
    }

    private func applyShownSlot() {
        let title = actionTitle
        emptyStateView.configure(.warning(
            title: strings.title,
            message: message,
            actionTitle: title,
            actionHandler: title == nil ? nil : { [weak self] in
                // The screen never dismisses or pops itself; the shell
                // responds to the outcome as it would for a real screen.
                self?.onFinished?(.dismissed)
            }
        ))
        #if DEBUG
        Self.logOnce(role: role, kind: shownSlot.kind)
        #endif
    }

    // MARK: - Debug log

    #if DEBUG
    /// Receives one line per role and kind shown, so a missing registration
    /// is visible without flooding the console. Tests replace it.
    static var logSink: (String) -> Void = { print($0) }

    /// The role and kind pairs already logged.
    static var loggedPairs: Set<LoggedPair> = []

    struct LoggedPair: Hashable {
        let role: FlowRole
        let kind: FlowSlot.Kind
    }

    private static func logOnce(role: FlowRole, kind: FlowSlot.Kind) {
        let pair = LoggedPair(role: role, kind: kind)
        guard loggedPairs.insert(pair).inserted else { return }
        logSink("[PadReader] No flow is registered for role \(role.rawValue); showing a placeholder for \(kind.rawValue).")
    }
    #endif
}
#endif
