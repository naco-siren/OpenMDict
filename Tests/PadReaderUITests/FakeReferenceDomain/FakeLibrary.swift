import Combine
import Foundation
import PadReaderCore
import PadReaderUI

// The archive as a library: its shelves as collections, its boxes as
// sources, and the places its reading room has besides them.

/// The archive held in memory. Notes every edit the sidebar makes.
@MainActor
final class FakeLibrary: LibrarySidebarDataSource {

    var collections: [SourceCollection]
    var sources: [String: SidebarSource]

    var sourceStates: [String: SourceSyncState] = [:]
    var collectionHealth: [String: SyncHealth] = [:]
    var sectionHealth: [LibrarySidebarSection: SyncHealth] = [:]

    private(set) var reordered: [[String]] = []
    private(set) var deleted: [String] = []

    private let subject = PassthroughSubject<LibrarySidebarChange, Never>()

    /// Every box on the first shelf and the letters on a second one, all
    /// ready.
    init(shelves: [FakeReferenceDomain.Shelf] = FakeReferenceDomain.shelves) {
        collections = shelves.map(Self.collection)
        sources = Dictionary(uniqueKeysWithValues: FakeReferenceDomain.boxes.map {
            ($0.id, SidebarSource(title: $0.title, phase: .ready))
        })
    }

    static func collection(_ shelf: FakeReferenceDomain.Shelf) -> SourceCollection {
        SourceCollection(id: shelf.id, name: shelf.name,
                         isDefault: shelf.id == FakeReferenceDomain.everything.id, sourceIDs: shelf.boxIDs)
    }

    func source(_ id: String) -> SidebarSource? { sources[id] }

    var changes: AnyPublisher<LibrarySidebarChange, Never> { subject.eraseToAnyPublisher() }
    func send(_ change: LibrarySidebarChange) { subject.send(change) }

    func syncState(ofSource id: String) -> SourceSyncState? { sourceStates[id] }
    func syncHealth(ofCollection id: String) -> SyncHealth? { collectionHealth[id] }
    func syncHealth(of section: LibrarySidebarSection) -> SyncHealth? { sectionHealth[section] }

    func reorderCollections(_ ids: [String]) {
        reordered.append(ids)
        let kept = collections.filter(\.isDefault)
        collections = kept + ids.compactMap { id in collections.first { $0.id == id } }
    }

    func deleteCollection(_ id: String) {
        deleted.append(id)
        collections.removeAll { $0.id == id }
    }

    /// Moves a box on to another phase, as a library does between changes.
    func set(_ phase: SourcePhase, for id: String) {
        sources[id] = SidebarSource(title: sources[id]?.title ?? id, phase: phase)
    }
}

extension FakeReferenceDomain {

    /// A place the reading room shows beside the sidebar.
    static let flags = SidebarDestination(id: "flags", title: "Flagged papers", symbol: "flag", staysSelected: true)
    /// Opens over everything and leaves the selection alone.
    static let hours = SidebarDestination(id: "hours", title: "Opening hours", symbol: "clock")
    /// Where a box is added, offered below the boxes, too.
    static let delivery = SidebarDestination(
        id: "delivery", title: "Order a box", symbol: "shippingbox", staysSelected: true, inlineSection: .sources)
    /// Where a shelf is added, offered below the shelves, too.
    static let carpenter = SidebarDestination(
        id: "carpenter", title: "Build a shelf", symbol: "hammer", staysSelected: true, inlineSection: .collections)

    static let destinations = [flags, hours, delivery, carpenter]

    /// The archive's sidebar wording. Every string differs from the English
    /// defaults, so a test sees which ones the sidebar used.
    static let sidebarStrings = LibrarySidebarStrings(
        title: "Archive", backButton: "Shelves", collectionsHeader: "Own shelves", destinationsHeader: "Reading room",
        editInfo: "Relabel", viewInfo: "Read label", moveUp: "Shelve higher", moveDown: "Shelve lower",
        deleteCollection: "Dismantle shelf", deleteCollectionMessage: { "\($0 ?? "a lost shelf") comes down" },
        cancel: "Leave it", delete: "Dismantle")

    static let sidebarSymbols = LibrarySidebarSymbols(
        defaultCollection: "building.columns", collection: "tray", selectedCollection: "tray.fill",
        source: "archivebox", openSource: "archivebox.fill", member: "doc", openMember: "doc.fill")
}
