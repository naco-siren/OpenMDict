//
//  MemoryTier.swift
//  PadReaderCore
//
//  A device's class of physical memory.
//
//  Why: limits on work that costs memory, such as how much is kept open
//  or done at once, scale with the device. Three classes are coarse
//  enough to tune each limit by hand and fine enough to tell a small
//  device from a large one.
//

import Foundation

/// A device's class of physical memory, counted in whole gibibytes
/// rounded down.
public enum MemoryTier: Sendable {
    /// Up to 2 GiB.
    case low
    /// 3 or 4 GiB.
    case medium
    /// 5 GiB or more.
    case high

    /// The tier of a device with `bytes` of physical memory. A device that
    /// reports a little under 3 GiB counts as 2 GiB, so it is `.low`.
    public init(physicalMemory bytes: UInt64) {
        let gibibytes = bytes / (1024 * 1024 * 1024)
        if gibibytes <= 2 {
            self = .low
        } else if gibibytes <= 4 {
            self = .medium
        } else {
            self = .high
        }
    }
}
