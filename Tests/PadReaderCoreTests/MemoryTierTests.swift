import Testing
import Foundation
import PadReaderCore

private let gibibyte: UInt64 = 1024 * 1024 * 1024

/// A device's memory is counted in whole gibibytes rounded down, so the
/// tiers change exactly at 3 and 5 GiB.
@Suite
struct MemoryTierTests {

    struct Sample: Sendable, CustomTestStringConvertible {
        let bytes: UInt64
        let tier: MemoryTier
        let label: String

        var testDescription: String { "\(label) -> \(tier)" }
    }

    @Test("Physical memory maps to its tier", arguments: [
        Sample(bytes: 0, tier: .low, label: "0 GiB"),
        Sample(bytes: 1 * gibibyte, tier: .low, label: "1 GiB"),
        Sample(bytes: 2 * gibibyte, tier: .low, label: "2 GiB"),
        Sample(bytes: 3 * gibibyte - 1, tier: .low, label: "3 GiB - 1 byte"),
        Sample(bytes: 3 * gibibyte, tier: .medium, label: "3 GiB"),
        Sample(bytes: 4 * gibibyte, tier: .medium, label: "4 GiB"),
        Sample(bytes: 5 * gibibyte - 1, tier: .medium, label: "5 GiB - 1 byte"),
        Sample(bytes: 5 * gibibyte, tier: .high, label: "5 GiB"),
        Sample(bytes: 6 * gibibyte, tier: .high, label: "6 GiB"),
        Sample(bytes: 16 * gibibyte, tier: .high, label: "16 GiB"),
    ])
    func tier(sample: Sample) {
        #expect(MemoryTier(physicalMemory: sample.bytes) == sample.tier)
    }
}
