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
}
