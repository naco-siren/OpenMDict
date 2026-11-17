import Testing
import Foundation
@testable import PadReaderCore

@Suite
struct CollectionMembershipTests {

    @Test("Without preserved ids the incoming order is written as is")
    func plain() {
        #expect(CollectionMembership.merge(incoming: ["a", "b"], existing: ["b", "x", "a"], preserved: []) == ["a", "b"])
    }

    @Test("A member whose source is not loaded here survives in place")
    func keepsUnloadedMember() {
        // Another device replaced "o" with "n" in this collection; "n" has
        // not been downloaded here yet.
        #expect(CollectionMembership.merge(incoming: ["a", "b"], existing: ["a", "n", "b"], preserved: ["n"]) == ["a", "n", "b"])
        #expect(CollectionMembership.merge(incoming: ["a", "b"], existing: ["n", "a", "b"], preserved: ["n"]) == ["n", "a", "b"])
        #expect(CollectionMembership.merge(incoming: ["a", "b"], existing: ["a", "b", "n"], preserved: ["n"]) == ["a", "b", "n"])
    }

    @Test("The user's reordering of loaded sources is kept")
    func reorderAroundPreserved() {
        #expect(CollectionMembership.merge(incoming: ["b", "a"], existing: ["a", "n", "b"], preserved: ["n"]) == ["b", "a", "n"])
    }

    @Test("Neighbours that were removed are skipped when placing a preserved member")
    func removedNeighbour() {
        #expect(CollectionMembership.merge(incoming: ["a"], existing: ["a", "r", "n"], preserved: ["n"]) == ["a", "n"])
        #expect(CollectionMembership.merge(incoming: ["a"], existing: ["r", "n", "a"], preserved: ["n"]) == ["n", "a"])
    }

    @Test("Preserved ids without a stored member are not added; duplicates are not created")
    func noInsertion() {
        #expect(CollectionMembership.merge(incoming: ["a"], existing: ["a"], preserved: ["n"]) == ["a"])
        #expect(CollectionMembership.merge(incoming: ["n", "a"], existing: ["a", "n"], preserved: ["n"]) == ["n", "a"])
    }

    @Test("Several preserved members keep their relative order")
    func severalPreserved() {
        #expect(CollectionMembership.merge(incoming: ["a", "b"], existing: ["m", "a", "n", "b", "p"], preserved: ["m", "n", "p"])
                == ["m", "a", "n", "b", "p"])
    }
}
