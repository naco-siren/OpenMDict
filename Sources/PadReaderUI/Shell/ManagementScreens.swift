//
//  ManagementScreens.swift
//  PadReaderUI
//
//  The four management screens of one layout, and what the two of a pair
//  are told to show together.
//
//  Why: the layouts differ in where these screens go and when, not in which
//  slots belong together. An app's flows make a new screen each time they
//  are asked, and both layouts rely on the identity of a screen they have
//  shown before.
//

#if os(iOS)
import PadReaderCore
import UIKit

/// The management screens of one layout, each asked for once, at its first
/// use.
@MainActor
final class ManagementScreens {
    private let flows: any ReaderFlows
    private let presentation: ManagementPresentation

    private(set) lazy var source = flows.resolveFlow(.sourceInfo, presentation: presentation)
    private(set) lazy var attachments = flows.resolveFlow(.attachments, presentation: presentation)
    private(set) lazy var collection = flows.resolveFlow(.collectionInfo, presentation: presentation)
    private(set) lazy var members = flows.resolveFlow(.collectionMembers, presentation: presentation)

    init(flows: any ReaderFlows, presentation: ManagementPresentation) {
        self.flows = flows
        self.presentation = presentation
    }

    /// The form that adds a source, as `slot` starts it.
    func fillSourceForm(_ slot: FlowSlot) {
        source.present(slot)
        attachments.present(.empty(.attachments))
    }

    /// The details of the source `id`, and its files.
    func fillSourceDetail(_ id: String) {
        source.present(.sourceDetail(id))
        attachments.present(.attachments(id))
    }

    /// The form that creates a collection, for a draft that has begun.
    func fillCollectionForm(name: String) {
        collection.present(.newCollection(pendingName: name))
        members.present(.newCollectionMembers)
    }

    /// The details of the collection `id`, for a draft that has begun.
    func fillCollectionDetail(_ id: String) {
        collection.present(.collectionDetail(id))
        members.present(.collectionMembers(id))
    }

    /// The details of the default collection. It has every source, so there
    /// is only an order to edit and nothing to draft.
    func fillDefaultCollectionDetail(_ id: String) {
        collection.present(.defaultCollectionDetail(id))
        members.present(.collectionMemberOrder(id))
    }
}
#endif
