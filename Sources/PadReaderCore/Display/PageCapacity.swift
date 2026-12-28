//
//  PageCapacity.swift
//  PadReaderCore
//
//  How many pages a window keeps open, as the user chooses it.
//
//  Why: every open page keeps a web view, and web views cost memory, so
//  how many pages a window may keep depends on the device. The user picks
//  a relative setting and the device's memory tier picks the number: the
//  standard number is 10, 20 or 30 pages by tier, fewer is half of it and
//  more is twice.
//

import Foundation

/// The user's choice of how many pages stay open.
///
/// Raw values are stable, so a stored choice keeps its meaning.
public enum PageCapacity: Int, Sendable {
    /// Half the standard number.
    case fewer = 0
    /// The standard number for the device.
    case standard = 1
    /// Twice the standard number.
    case more = 2

    /// How many pages may stay open on a device of `tier`.
    public func pageLimit(for tier: MemoryTier) -> Int {
        switch (self, tier) {
        case (.fewer, .low): return 5
        case (.fewer, .medium): return 10
        case (.fewer, .high): return 15
        case (.standard, .low): return 10
        case (.standard, .medium): return 20
        case (.standard, .high): return 30
        case (.more, .low): return 20
        case (.more, .medium): return 40
        case (.more, .high): return 60
        }
    }
}
