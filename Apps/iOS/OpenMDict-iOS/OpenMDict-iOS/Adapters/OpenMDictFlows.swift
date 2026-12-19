//
//  OpenMDictFlows.swift
//  OpenMDict-iOS
//
//  Registers the app's management screens with PadReader's flow factory.
//
//  Both shells resolve their management screens through `OpenMDictFlows`
//  and talk to them only through `ManagementFlow`: slots go in through
//  `present(_:)`, outcomes come back through `onFinished`. The dictionary
//  screens keep their own callback closures, which the tutorial sets
//  directly; setting `onFinished` binds those closures to forward as flow
//  outcomes. The group screens are PadReader's collection screens, which
//  the framework builds over the library `collectionManagement` returns.
//

import UIKit
import PadReaderCore
import PadReaderUI

// MARK: - App Roles

extension FlowRole {
    /// Edits the resource files (MDD, CSS, JS, fonts) attached to a dictionary.
    static let attachments = FlowRole("attachments")
}

extension FlowSlot.Kind {
    /// The resource files of one dictionary.
    static let attachments = FlowSlot.Kind("attachments")
}

extension FlowSlot {
    /// The resource files of the dictionary with identifier `id`.
    static func attachments(_ id: String) -> FlowSlot {
        FlowSlot(role: .attachments, kind: .attachments, targetID: id)
    }
}

// MARK: - Factory

/// Builds the app's dictionary screens and hands PadReader the library
/// its collection screens show.
struct OpenMDictFlows: ReaderFlows {
    #if DEBUG
    /// Launching with `-PadReaderForceFlowPlaceholders` registers no flows
    /// and hands over no library, so both shells fall back to what the
    /// framework resolves for each role, which is then the placeholder for
    /// every role. This exercises the fallback path on real navigation
    /// without a fake app.
    static let forcesPlaceholders = ProcessInfo.processInfo.arguments
        .contains("-PadReaderForceFlowPlaceholders")
    #endif

    func makeFlow(
        _ role: FlowRole,
        presentation: ManagementPresentation
    ) -> (any ManagementFlow)? {
        #if DEBUG
        if Self.forcesPlaceholders { return nil }
        #endif
        switch role {
        case .sourceInfo:
            let vc = DictInfoViewController()
            vc.presentation = presentation
            return vc
        case .attachments:
            let vc = DictResourceEditorViewController()
            vc.presentation = presentation
            return vc
        default:
            return nil
        }
    }

    /// The group screens are the framework's collection screens over the
    /// app's library. Every call builds a new library; all of them share
    /// the service's one group session, which holds the draft.
    var collectionManagement: CollectionManagement? {
        #if DEBUG
        if Self.forcesPlaceholders { return nil }
        #endif
        return .openMDict()
    }
}

// MARK: - Dictionary Info

extension DictInfoViewController: ManagementFlow {
    var role: FlowRole { .sourceInfo }

    func present(_ slot: FlowSlot) {
        switch slot.kind {
        case .addSource:
            showImportMode()
            if let fileURL = slot.fileURL {
                handleMDXFile(at: fileURL)
            }
        case .sourceDetail:
            guard let dictId = slot.targetID else {
                debugLog("DictInfo: sourceDetail slot without an id, ignored")
                return
            }
            showEditMode(for: dictId)
        case .empty:
            showEmptyState()
        default:
            debugLog("DictInfo: unsupported slot kind \(slot.kind.rawValue), ignored")
        }
    }

    @discardableResult
    func handleIncomingFile(_ url: URL) -> Bool {
        handleMDXFile(at: url)
        return true
    }

    /// Binds every shell-facing callback to forward through `onFinished`.
    /// Each closure reads `onFinished` when it fires, so a later handler
    /// replaces the earlier one. `onViewExistingDictionary` has no shell
    /// handler and stays unbound.
    func forwardCallbacksToFlowOutcomes() {
        onDismiss = { [weak self] in
            self?.onFinished?(.dismissed)
        }
        onManageResources = { [weak self] dictId in
            self?.onFinished?(.showSecondary(.attachments(dictId)))
        }
        onMDXSelected = { [weak self] dictId in
            self?.onFinished?(.prepareSecondary(.attachments(dictId)))
        }
        onImportStarted = { [weak self] in
            self?.onFinished?(.workStarted(message: L10n.Detail.importingDictionary))
        }
        onImportFailed = { [weak self] error in
            self?.onFinished?(.workFailed(message: error.localizedDescription))
        }
        onImportComplete = { [weak self] dictId in
            self?.onFinished?(.sourceAdded(id: dictId))
        }
        onEditComplete = { [weak self] dictId in
            self?.onFinished?(.sourceEdited(id: dictId))
        }
        onDeleteComplete = { [weak self] dictId in
            self?.onFinished?(.sourceDeleted(id: dictId))
        }
    }
}

// MARK: - Dictionary Resources

extension DictResourceEditorViewController: ManagementFlow {
    var role: FlowRole { .attachments }

    func present(_ slot: FlowSlot) {
        switch slot.kind {
        case .attachments:
            guard let dictId = slot.targetID else {
                debugLog("ResourceEditor: attachments slot without an id, ignored")
                return
            }
            showEditor(for: dictId)
        case .empty:
            showEmptyState()
        default:
            debugLog("ResourceEditor: unsupported slot kind \(slot.kind.rawValue), ignored")
        }
    }

    @discardableResult
    func handleIncomingFile(_ url: URL) -> Bool { false }
}
