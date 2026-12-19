//
//  OpenMDictFlows.swift
//  OpenMDict-iOS
//
//  Registers the app's management screens with PadReader's flow factory.
//
//  Both shells resolve their management screens through `OpenMDictFlows`
//  and talk to them only through `ManagementFlow`: slots go in through
//  `present(_:)`, outcomes come back through `onFinished`. The screens keep
//  their own callback closures, which the tutorial sets directly; setting
//  `onFinished` binds those closures to forward as flow outcomes.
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
    /// Launching with `-PadReaderForceFlowPlaceholders` registers no flows, so
    /// both shells fall back to what the framework resolves for each role,
    /// which is the placeholder for every role today. This exercises the
    /// fallback path on real navigation without a fake app.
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
        case .collectionInfo:
            let vc = GroupInfoViewController()
            vc.presentation = presentation
            return vc
        case .collectionMembers:
            let vc = GroupDictionaryEditorViewController()
            vc.presentation = presentation
            return vc
        default:
            return nil
        }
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

// MARK: - Group Info

extension GroupInfoViewController: ManagementFlow {
    var role: FlowRole { .collectionInfo }

    func present(_ slot: FlowSlot) {
        switch slot.kind {
        case .newCollection:
            showCreatingMode(pendingName: slot.pendingName ?? L10n.GroupInfo.newGroup)
        case .collectionDetail:
            guard let groupId = slot.targetID else {
                debugLog("GroupInfo: collectionDetail slot without an id, ignored")
                return
            }
            showManagingMode(for: groupId)
        case .defaultCollectionDetail:
            guard let groupId = slot.targetID else {
                debugLog("GroupInfo: defaultCollectionDetail slot without an id, ignored")
                return
            }
            showViewingDefaultMode(for: groupId)
        case .empty:
            resetToEmptyState()
        default:
            debugLog("GroupInfo: unsupported slot kind \(slot.kind.rawValue), ignored")
        }
    }

    @discardableResult
    func handleIncomingFile(_ url: URL) -> Bool { false }

    /// Binds every shell-facing callback to forward through `onFinished`.
    /// Each closure reads `onFinished` when it fires, so a later handler
    /// replaces the earlier one.
    func forwardCallbacksToFlowOutcomes() {
        onDismiss = { [weak self] in
            self?.onFinished?(.dismissed)
        }
        onManageDictionaries = { [weak self] groupId in
            guard let self else { return }
            onFinished?(.showSecondary(membersSlot(fallbackGroupId: groupId)))
        }
        onCreateComplete = { [weak self] groupId in
            self?.onFinished?(.collectionCreated(id: groupId))
        }
        onGroupChanged = { [weak self] groupId in
            self?.onFinished?(.collectionChanged(id: groupId))
        }
        onDeleteComplete = { [weak self] groupId in
            self?.onFinished?(.collectionDeleted(id: groupId))
        }
    }

    /// The members slot that matches the current mode. A group being
    /// created has no id yet, so its slot carries none.
    private func membersSlot(fallbackGroupId: String) -> FlowSlot {
        switch currentMode {
        case .creating:
            return .newCollectionMembers
        case .managing(let groupId):
            return .collectionMembers(groupId)
        case .viewingDefault(let groupId):
            return .collectionMemberOrder(groupId)
        case nil:
            return .collectionMembers(fallbackGroupId)
        }
    }
}

// MARK: - Group Dictionaries

extension GroupDictionaryEditorViewController: ManagementFlow {
    var role: FlowRole { .collectionMembers }

    func present(_ slot: FlowSlot) {
        switch slot.kind {
        case .newCollectionMembers:
            showCreatingEditor()
        case .collectionMembers:
            guard let groupId = slot.targetID else {
                debugLog("GroupDictEditor: collectionMembers slot without an id, ignored")
                return
            }
            showEditor(for: groupId)
        case .collectionMemberOrder:
            guard let groupId = slot.targetID else {
                debugLog("GroupDictEditor: collectionMemberOrder slot without an id, ignored")
                return
            }
            showReorderEditor(for: groupId)
        case .empty:
            showEmptyState()
        default:
            debugLog("GroupDictEditor: unsupported slot kind \(slot.kind.rawValue), ignored")
        }
    }

    @discardableResult
    func handleIncomingFile(_ url: URL) -> Bool { false }
}
