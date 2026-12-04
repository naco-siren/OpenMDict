//
//  DeviceCapability.swift
//  OpenMDict-iOS
//
//  Device RAM tier for scaling resource limits.
//

import Foundation
import PadReaderCore

/// Device capability classification based on physical RAM.
///
/// `nonisolated` because the project uses `-default-isolation=MainActor` with Swift 6,
/// and this type is thread-safe (read-only system value, `static let` with dispatch_once).
nonisolated enum DeviceCapability {

    /// low: up to 2 GB, medium: 3–4 GB, high: 5 GB and more (PadReaderCore's
    /// `MemoryTier`). Determined once at first access, cached for process lifetime.
    static let ramTier = MemoryTier(physicalMemory: ProcessInfo.processInfo.physicalMemory)
}
