import Testing
import Foundation
import PadReaderCore

/// The capacity's raw values are stable, so a stored choice keeps its
/// meaning, and its table decides how many pages a window keeps; both stay
/// exactly as they are.
@Suite
struct PageCapacityTests {

    /// Every tier, listed by hand so a new tier needs a deliberate update here.
    private static let tiers: [MemoryTier] = [.low, .medium, .high]

    @Test("Raw values are pinned and an unknown raw value is rejected")
    func rawValues() {
        #expect(PageCapacity.fewer.rawValue == 0)
        #expect(PageCapacity.standard.rawValue == 1)
        #expect(PageCapacity.more.rawValue == 2)
        #expect(PageCapacity(rawValue: 0) == .fewer)
        #expect(PageCapacity(rawValue: 1) == .standard)
        #expect(PageCapacity(rawValue: 2) == .more)
        #expect(PageCapacity(rawValue: 3) == nil)
        #expect(PageCapacity(rawValue: -1) == nil)
    }

    struct Cell: Sendable, CustomTestStringConvertible {
        let capacity: PageCapacity
        let tier: MemoryTier
        let limit: Int

        var testDescription: String { "\(capacity) on \(tier): \(limit)" }
    }

    @Test("Each capacity and tier gives its page limit", arguments: [
        Cell(capacity: .fewer, tier: .low, limit: 5),
        Cell(capacity: .fewer, tier: .medium, limit: 10),
        Cell(capacity: .fewer, tier: .high, limit: 15),
        Cell(capacity: .standard, tier: .low, limit: 10),
        Cell(capacity: .standard, tier: .medium, limit: 20),
        Cell(capacity: .standard, tier: .high, limit: 30),
        Cell(capacity: .more, tier: .low, limit: 20),
        Cell(capacity: .more, tier: .medium, limit: 40),
        Cell(capacity: .more, tier: .high, limit: 60),
    ])
    func table(cell: Cell) {
        #expect(cell.capacity.pageLimit(for: cell.tier) == cell.limit)
    }

    @Test("Standard is twice fewer and more is twice standard on every tier")
    func ratios() {
        for tier in Self.tiers {
            let fewer = PageCapacity.fewer.pageLimit(for: tier)
            let standard = PageCapacity.standard.pageLimit(for: tier)
            let more = PageCapacity.more.pageLimit(for: tier)
            #expect(standard == 2 * fewer, "tier \(tier)")
            #expect(more == 2 * standard, "tier \(tier)")
        }
    }
}
