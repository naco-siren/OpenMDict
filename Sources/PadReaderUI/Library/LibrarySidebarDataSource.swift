//
//  LibrarySidebarDataSource.swift
//  PadReaderUI
//
//  What the sidebar asks the app's library: the collections and their
//  sources, how the sync of their files goes, and the two edits the sidebar
//  makes itself.
//
//  Why values by id: rows are made and drawn at different times, and a
//  source can finish loading, be renamed or be replaced by another object
//  in between. The sidebar keeps ids and asks again each time it draws, so
//  it never shows an object the library has let go of.
//

import Combine
import Foundation
import PadReaderCore

/// What a row shows of one source.
public struct SidebarSource: Sendable, Equatable {
    public let title: String
    public let phase: SourcePhase

    public init(title: String, phase: SourcePhase) {
        self.title = title
        self.phase = phase
    }
}

/// What may have changed in the library, and so what the sidebar does.
public struct LibrarySidebarChange: OptionSet, Sendable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    /// Which collections or sources there are, or their order. The sidebar
    /// lists them again if that is so, and else redraws its rows.
    public static let outline = LibrarySidebarChange(rawValue: 1 << 0)
    /// The name of a collection or source. The sidebar redraws those rows
    /// at once: UIKit can leave out a row with a disclosure control when it
    /// is only told that the row needs an update.
    public static let names = LibrarySidebarChange(rawValue: 1 << 1)
    /// How far a source has come, or how the sync goes. The sidebar redraws
    /// its rows.
    public static let status = LibrarySidebarChange(rawValue: 1 << 2)
}

/// The library as the sidebar shows it. Answers are read synchronously
/// while rows are drawn, so they should be cheap.
@MainActor
public protocol LibrarySidebarDataSource: AnyObject {

    /// The collections in order, among them the default one; nothing is
    /// listed without it. The `sourceIDs` of a collection are its members
    /// that the library holds now. Ids are unique, and a collection lists a
    /// source once.
    var collections: [SourceCollection] { get }

    /// The source with the identifier `id`, or nil when the library holds
    /// none. Its row then keeps the look it had, until the row goes.
    func source(_ id: String) -> SidebarSource?

    /// Emits after each change, on the main actor and once the change can
    /// be read: the sidebar reads again before this returns. Never on
    /// subscription. A library that publishes a change before it makes it
    /// passes it on a main-queue turn later.
    var changes: AnyPublisher<LibrarySidebarChange, Never> { get }

    // MARK: Sync

    /// What the source's row shows of its sync, or nil for nothing, as in a
    /// library that does not sync.
    func syncState(ofSource id: String) -> SourceSyncState?

    /// The same for the row of a collection the user made.
    func syncHealth(ofCollection id: String) -> SyncHealth?

    /// The same for a whole section: every source in the library, shown
    /// beside the default collection, or every collection the user made,
    /// shown beside their heading. Not asked about the destinations.
    func syncHealth(of section: LibrarySidebarSection) -> SyncHealth?

    // MARK: Edits

    /// Puts the collections the user made in the order of `ids`.
    func reorderCollections(_ ids: [String])

    /// Deletes a collection the user made. Its sources stay.
    func deleteCollection(_ id: String)
}
