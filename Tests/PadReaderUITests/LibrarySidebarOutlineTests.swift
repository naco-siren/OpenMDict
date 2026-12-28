import Foundation
import Testing
import PadReaderCore
@testable import PadReaderUI

/// Which rows the sidebar lists, in which order and below what.
@MainActor
@Suite
struct LibrarySidebarOutlineTests {

    typealias Domain = FakeReferenceDomain

    private func outline(
        _ shelves: [Domain.Shelf] = Domain.shelves,
        destinations: [SidebarDestination] = Domain.destinations,
        isEditing: Bool = false,
        showsDestinations: Bool = true
    ) -> LibrarySidebarOutline? {
        LibrarySidebarOutline(collections: shelves.map(FakeLibrary.collection), destinations: destinations,
                              isEditing: isEditing, showsDestinations: showsDestinations)
    }

    private func items(_ row: LibrarySidebarOutline.Row?) -> [LibrarySidebarItem] {
        row?.children.map(\.item) ?? []
    }

    @Test("The default collection holds its sources, and the user's collections stand below their heading")
    func library() throws {
        let outline = try #require(self.outline())

        #expect(outline.sources.item == .collection("shelf-all", in: .sources))
        #expect(items(outline.sources) == [
            .source("box-letters", of: "shelf-all", in: .sources),
            .source("box-ledgers", of: "shelf-all", in: .sources),
        ])
        #expect(outline.collections.item == .header(.collections))
        #expect(items(outline.collections) == [.collection("shelf-correspondence", in: .collections)])
        #expect(items(outline.collections.children.first) == [
            .source("box-letters", of: "shelf-correspondence", in: .collections),
        ])
        #expect(outline.destinations?.item == .header(.destinations))
        #expect(items(outline.destinations) == ["flags", "hours", "delivery", "carpenter"].map {
            .destination($0, in: .destinations)
        })
        #expect(outline.root(of: .sources) == outline.sources)
        #expect(outline.root(of: .collections) == outline.collections)
        #expect(outline.root(of: .destinations) == outline.destinations)
    }

    @Test("The default collection comes first wherever it is, and nothing is listed without it")
    func defaultCollection() throws {
        let reversed = try #require(outline([Domain.correspondence, Domain.everything]))
        #expect(reversed == outline())
        #expect(outline([Domain.correspondence]) == nil)
        #expect(outline([]) == nil)
    }

    @Test("What adds to a section ends it while editing")
    func inlineWhileEditing() throws {
        let outline = try #require(self.outline(isEditing: true))
        #expect(items(outline.sources).last == .destination("delivery", in: .sources))
        #expect(items(outline.sources).count == 3)
        #expect(items(outline.collections).last == .destination("carpenter", in: .collections))
        #expect(items(outline.collections).count == 2)
    }

    @Test("What adds to a section stands in for rows it does not have")
    func inlineWhenEmpty() throws {
        let emptyArchive = Domain.Shelf(id: Domain.everything.id, name: "Everything", boxIDs: [])
        let outline = try #require(self.outline([emptyArchive]))
        #expect(items(outline.sources) == [.destination("delivery", in: .sources)])
        #expect(items(outline.collections) == [.destination("carpenter", in: .collections)])

        // An empty collection is a row itself, so its section is not empty.
        let emptyShelf = Domain.Shelf(id: "shelf-new", name: "New", boxIDs: [])
        let other = try #require(self.outline([Domain.everything, emptyShelf]))
        #expect(items(other.collections) == [.collection("shelf-new", in: .collections)])
    }

    @Test("Without the section of destinations what adds to the library is still offered")
    func withoutDestinations() throws {
        let outline = try #require(self.outline(isEditing: true, showsDestinations: false))
        #expect(outline.destinations == nil)
        #expect(outline.root(of: .destinations) == nil)
        #expect(items(outline.sources).last == .destination("delivery", in: .sources))
    }

    @Test("Two outlines differ by rows and their order, not by names")
    func equality() {
        let renamed = Domain.Shelf(id: "shelf-correspondence", name: "Post", boxIDs: ["box-letters"])
        #expect(outline([Domain.everything, renamed]) == outline())
        let more = Domain.Shelf(id: "shelf-correspondence", name: "Correspondence", boxIDs: ["box-letters", "box-ledgers"])
        let swapped = Domain.Shelf(id: "shelf-correspondence", name: "Correspondence", boxIDs: ["box-ledgers", "box-letters"])
        #expect(outline([Domain.everything, more]) != outline())
        #expect(outline([Domain.everything, more]) != outline([Domain.everything, swapped]))
        #expect(outline(destinations: [Domain.flags]) != outline())
        #expect(outline(isEditing: true) != outline())
    }

    @Test("The same source in two collections, and one destination in two sections, are different rows")
    func identity() {
        #expect(LibrarySidebarItem.source("a", of: "b", in: .collections) != .source("a", of: "c", in: .collections))
        #expect(LibrarySidebarItem.destination("a", in: .sources) != .destination("a", in: .destinations))
        #expect(LibrarySidebarItem.destination("a", in: .sources).isInlineDestination)
        #expect(LibrarySidebarItem.destination("a", in: .collections).isInlineDestination)
        #expect(!LibrarySidebarItem.destination("a", in: .destinations).isInlineDestination)
        #expect(!LibrarySidebarItem.collection("a", in: .sources).isInlineDestination)
        #expect(LibrarySidebarItem.collection("a", in: .sources) != .source("a", of: "a", in: .sources))
    }
}
