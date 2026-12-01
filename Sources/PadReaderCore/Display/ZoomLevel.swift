//
//  ZoomLevel.swift
//  PadReaderCore
//
//  The text zoom of a page, as a step on a fixed ladder of percentages.
//
//  Why a ladder: zoom is chosen from a menu and persisted as a plain
//  percentage, so only a small set of values may ever be stored or shown.
//  A value that is not on the ladder, such as one persisted by a build
//  with a different ladder, falls back to the default.
//

import Foundation

public struct ZoomLevel: Hashable, Sendable {
    /// The zoom steps, in percent, from smallest to largest.
    public static let levels = [50, 75, 100, 125, 150, 175, 200]

    /// The step a page starts on and returns to on reset.
    public static let defaultLevel = 100

    /// The current step, in percent. Always one of `levels`.
    public private(set) var current: Int

    /// Starts on `level`, or on `defaultLevel` when `level` is not a step.
    public init(_ level: Int = defaultLevel) {
        self.current = Self.levels.contains(level) ? level : Self.defaultLevel
    }

    /// Whether a larger step exists.
    public var canZoomIn: Bool {
        guard let index = Self.levels.firstIndex(of: current) else { return false }
        return index < Self.levels.count - 1
    }

    /// Whether a smaller step exists.
    public var canZoomOut: Bool {
        guard let index = Self.levels.firstIndex(of: current) else { return false }
        return index > 0
    }

    /// Whether the current step is the default one.
    public var isDefault: Bool {
        current == Self.defaultLevel
    }

    /// The current step as shown to the user, such as "100%".
    public var displayString: String {
        "\(current)%"
    }

    /// Moves one step up; does nothing on the largest step.
    public mutating func zoomIn() {
        guard let index = Self.levels.firstIndex(of: current),
              index < Self.levels.count - 1 else { return }
        current = Self.levels[index + 1]
    }

    /// Moves one step down; does nothing on the smallest step.
    public mutating func zoomOut() {
        guard let index = Self.levels.firstIndex(of: current),
              index > 0 else { return }
        current = Self.levels[index - 1]
    }

    /// Returns to the default step.
    public mutating func reset() {
        current = Self.defaultLevel
    }
}
