#if os(iOS)
import Combine
import Foundation
import PadReaderCore
import PadReaderUI

// The archive as the collection screens see it: shelves that can be made,
// relabelled, filled and taken down, and a shelf being built that is not
// on the floor yet.

/// The archive's shelves in memory. Notes every edit in order.
@MainActor
final class FakeShelfLibrary: CollectionManagementDataSource {

    var collections: [SourceCollection]
    var sources: [String: SourceSummary]
    var sourceIDs: [String]
    var counts: [String: [CollectionCount]] = [:]

    /// Every edit and draft change, and what a test notes beside them, in
    /// order.
    private(set) var notes: [String] = []

    private var memberSubjects: [String: PassthroughSubject<Void, Never>] = [:]
    private let draftSubject = PassthroughSubject<[String], Never>()
    private var made = 0

    /// The archive's two shelves and two boxes, all ready.
    init() {
        collections = FakeReferenceDomain.shelves.map(FakeLibrary.collection)
        sources = FakeReferenceDomain.boxes.reduce(into: [:]) {
            $0[$1.id] = SourceSummary(title: $1.title, phase: .ready)
        }
        sourceIDs = FakeReferenceDomain.boxes.map(\.id)
    }

    func collection(_ id: String) -> SourceCollection? {
        collections.first { $0.id == id }
    }

    func source(_ id: String) -> SourceSummary? { sources[id] }

    func memberChanges(ofCollection id: String) -> AnyPublisher<Void, Never>? {
        guard collection(id) != nil else { return nil }
        return subject(id).receive(on: DispatchQueue.main).eraseToAnyPublisher()
    }

    func counts(ofCollection id: String) -> [CollectionCount] { counts[id] ?? [] }

    var draftMemberIDs: [String] = [] {
        didSet {
            notes.append("draft \(draftMemberIDs)")
            draftSubject.send(draftMemberIDs)
        }
    }

    var draftMemberChanges: AnyPublisher<[String], Never> {
        draftSubject.receive(on: DispatchQueue.main).eraseToAnyPublisher()
    }

    func discardDraft() {
        notes.append("discard")
        draftMemberIDs = []
    }

    func createCollection(named name: String) -> String {
        made += 1
        let id = "shelf-new-\(made)"
        notes.append("create \(name) as \(id)")
        collections.append(SourceCollection(id: id, name: name, isDefault: false, sourceIDs: []))
        return id
    }

    func renameCollection(_ id: String, to name: String) throws {
        notes.append("rename \(id) to \(name)")
        let label = try CollectionRules.validatedName(
            name, forCollection: id, among: collections.map { ($0.id, $0.name, $0.isDefault) })
        edit(id) { SourceCollection(id: $0.id, name: label, isDefault: $0.isDefault, sourceIDs: $0.sourceIDs) }
    }

    func deleteCollection(_ id: String) {
        notes.append("delete \(id)")
        collections.removeAll { $0.id == id }
    }

    func setMembers(_ memberIDs: [String], ofCollection id: String) {
        notes.append("set \(id) \(memberIDs)")
        setSourceIDs(memberIDs, of: id)
    }

    func addMember(_ sourceID: String, toCollection id: String) {
        notes.append("add \(sourceID) to \(id)")
        setSourceIDs((collection(id)?.sourceIDs ?? []) + [sourceID], of: id)
    }

    func removeMember(_ sourceID: String, fromCollection id: String) {
        notes.append("remove \(sourceID) from \(id)")
        setSourceIDs((collection(id)?.sourceIDs ?? []).filter { $0 != sourceID }, of: id)
    }

    /// Forgets the notes so far.
    func clearNotes() { notes = [] }

    /// Notes what happened beside the edits, such as a screen's outcome.
    func note(_ text: String) { notes.append(text) }

    /// Changes the members as another screen would, and says so.
    func setSourceIDs(_ ids: [String], of id: String) {
        edit(id) { SourceCollection(id: $0.id, name: $0.name, isDefault: $0.isDefault, sourceIDs: ids) }
        subject(id).send()
    }

    private func edit(_ id: String, _ change: (SourceCollection) -> SourceCollection) {
        guard let index = collections.firstIndex(where: { $0.id == id }) else { return }
        collections[index] = change(collections[index])
    }

    private func subject(_ id: String) -> PassthroughSubject<Void, Never> {
        if let subject = memberSubjects[id] { return subject }
        let subject = PassthroughSubject<Void, Never>()
        memberSubjects[id] = subject
        return subject
    }
}

extension FakeReferenceDomain {

    /// The archive's wording of the shelf screens. Every string differs
    /// from the English defaults, so a test sees which ones a screen used.
    static let shelfStrings = CollectionManagementStrings(
        title: "Shelf", newCollection: "New shelf", defaultCollectionTitle: "Whole archive",
        defaultNameHeader: "Archive label", nameHeader: "Shelf label", untitled: "Unlabelled shelf",
        emptyName: "Label missing", nameTaken: "Label in use", membersHeader: "On the shelf",
        memberCount: { "\($0) box(es)" }, addMembersPrompt: "Tap to shelve boxes",
        needsMembers: "Shelve a box first", reorderMembers: "Rearrange boxes", detailsHeader: "Shelf record",
        created: "Built", modified: "Last moved", date: { "day \(Int($0.timeIntervalSince1970) / 86_400)" },
        deleteCollection: "Dismantle shelf",
        deleteCollectionMessage: { "\($0 ?? "a lost shelf") comes down" }, discardNewTitle: "Scrap the shelf?",
        discardNewMessage: "Nothing is built.", discardChangesTitle: "Scrap the relabel?",
        discardChangesMessage: "The old label stays.", keepEditing: "Keep at it", discard: "Scrap",
        cancel: "Leave it", delete: "Dismantle", membersTitle: "Boxes", noSelectionTitle: "No shelf",
        noSelectionMessage: "Pick a shelf to fill it", inCollectionHeader: "Shelved here",
        availableHeader: "In the stacks", noMembers: "Bare shelf", allAdded: "Every box shelved",
        orderHeader: "Box order", noSources: "No boxes")

    static let shelfSymbols = CollectionManagementSymbols(
        members: "archivebox", member: "shippingbox.fill", candidate: "shippingbox")
}
#endif
