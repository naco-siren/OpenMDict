import Foundation
import PadReaderUI

// The places the archive's reading room has besides its boxes.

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
