import Testing
import Foundation
@testable import PadReaderCore

@Suite
struct CollectionMembershipProbeTests {

    @Test("A preserved id stored twice is kept once")
    func preservedStoredTwice() {
        #expect(CollectionMembership.merge(incoming: ["a"], existing: ["n", "a", "n"], preserved: ["n"]) == ["n", "a"])
    }

    @Test("Duplicates in the incoming list are passed through untouched")
    func incomingDuplicates() {
        #expect(CollectionMembership.merge(incoming: ["a", "a"], existing: [], preserved: []) == ["a", "a"])
    }

    @Test("A preserved member whose earlier neighbour is another preserved member follows it")
    func chainedPreserved() {
        #expect(CollectionMembership.merge(incoming: ["b"], existing: ["a", "m", "n", "b"], preserved: ["m", "n"])
                == ["m", "n", "b"])
    }

    @Test("Everything preserved and nothing incoming keeps the stored order")
    func allPreserved() {
        #expect(CollectionMembership.merge(incoming: [], existing: ["x", "y", "z"], preserved: ["x", "y", "z"])
                == ["x", "y", "z"])
    }

    @Test("Large inputs finish quickly", .timeLimit(.minutes(1)))
    func large() {
        let existing = (0..<3000).map { "id\($0)" }
        let preserved = Set(existing.enumerated().filter { $0.offset % 2 == 0 }.map(\.element))
        let incoming = existing.filter { !preserved.contains($0) }.reversed()
        let result = CollectionMembership.merge(incoming: Array(incoming), existing: existing, preserved: preserved)
        #expect(result.count == 3000)
        #expect(Set(result).count == 3000)
    }
}
