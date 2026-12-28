//
//  EnhanceDarkModeStrength.swift
//  PadReaderCore
//
//  How strongly pages are recoloured for dark appearance, chosen per
//  source.
//
//  The recolouring inverts the page's colours through a gamma curve, and
//  undoes it again for images and video. Both directions are SVG
//  `feComponentTransfer` tables precomputed here, so the web view only has
//  to paste them into a filter.
//

import Foundation

/// Signed strength tier, chosen per source, for recolouring its pages in dark
/// appearance.
///
/// Raw values are the tiers −3 … +3, not gamma values. The raw value is what
/// gets persisted, so it stays stable when the gamma mapping changes, and the
/// user's chosen slot in the picker stays where it was.
///
/// Turning the recolouring off is not a tier; callers keep that as a
/// separate flag or as the absence of a tier.
///
/// - Negative tiers (`dimmest` … `dim`) compress contrast, for a dimmer
///   result. They suit sources whose own style is already bright.
/// - The zero tier (`standard`) is the baseline, γ = 1.0.
/// - Positive tiers (`bright` … `brightest`) boost separation, for a brighter
///   result. A higher gamma separates background levels more in the dark end
///   (Weber–Fechner).
///
/// The tiers say "dim" and "bright" so they never read like the "light" and
/// "dark" appearance settings.
public enum EnhanceDarkModeStrength: Int16, Sendable, CaseIterable {
    // Dimmer direction: compresses contrast, mirroring the positive spacing.
    case dimmest  = -3  // γ = 0.4
    case dimmer   = -2  // γ = 0.6
    case dim      = -1  // γ = 0.8

    // Baseline, and the tier a source starts on when recolouring is enabled.
    case standard  = 0  // γ = 1.0

    // Brighter direction: boosts separation.
    case bright    = 1  // γ = 1.2
    case brighter  = 2  // γ = 1.4
    case brightest = 3  // γ = 1.6

    /// All tiers in ascending order, for building the picker menu.
    public static let allTiers: [EnhanceDarkModeStrength] = [
        .dimmest, .dimmer, .dim, .standard, .bright, .brighter, .brightest
    ]

    /// Short tag for SVG filter ids and CSS data attributes:
    /// "n3" for −3, "0" for 0, "p2" for +2.
    public var filterTag: String {
        let r = rawValue
        if r < 0 { return "n\(-r)" }
        if r > 0 { return "p\(r)" }
        return "0"
    }

    /// The gamma of the inversion curve.
    public var gamma: Double {
        switch self {
        case .dimmest:  return 0.4
        case .dimmer:   return 0.6
        case .dim:      return 0.8
        case .standard:  return 1.0
        case .bright:   return 1.2
        case .brighter: return 1.4
        case .brightest: return 1.6
        }
    }

    /// The lowest output of the inversion, so white turns dark gray rather
    /// than black.
    ///
    /// The baseline is 28/255, close to the system's dark
    /// `secondarySystemGroupedBackground` (#1C1C1C). Each tier adds an
    /// absolute ±2/255, so dim tiers end slightly darker and bright tiers
    /// slightly lighter.
    ///
    /// | Tier      | Floor | ≈ Hex   |
    /// |-----------|-------|---------|
    /// | dimmest   |  22   | #161616 |
    /// | dimmer    |  24   | #181818 |
    /// | dim       |  26   | #1A1A1A |
    /// | standard  |  28   | #1C1C1C |
    /// | bright    |  30   | #1E1E1E |
    /// | brighter  |  32   | #202020 |
    /// | brightest |  34   | #222222 |
    private var floor: Double {
        let base = 28.0
        let step = 2.0
        return (base + step * Double(rawValue)) / 255.0
    }

    /// `floor` as an 8-bit gray level (0-255): the table above, 22 for
    /// `dimmest` up to 34 for `brightest`. CSS writes it as `rgb(G,G,G)`.
    public var floorGrayLevel: Int { Int((floor * 255).rounded()) }

    /// `tableValues` for the forward (inverting) SVG filter: 33 samples,
    /// four decimals each, separated by spaces.
    ///
    /// Formula: `output(x) = floor + (1 - floor) × pow(1 - pow(x, γ), 1/γ)`
    ///
    /// The output range is `[floor, 1]`: white maps to dark gray and black to
    /// full white, which keeps background levels apart the way the system's
    /// own dark appearance does.
    public var svgTableValues: String {
        let steps = 32
        let g = gamma
        let invG = 1.0 / g
        let f = floor
        return (0...steps).map { i in
            let x = Double(i) / Double(steps)
            let raw = pow(max(0, 1.0 - pow(x, g)), invG)
            let output = f + (1.0 - f) * raw
            return String(format: "%.4f", output)
        }.joined(separator: " ")
    }

    /// `tableValues` for the reverse SVG filter, applied to images, video and
    /// inline SVG so they show their own colours inside inverted content.
    ///
    /// It is the inverse of `svgTableValues`:
    /// `output(y) = pow(1 - pow(clamp((y - floor)/(1 - floor)), γ), 1/γ)`
    public var svgReverseTableValues: String {
        let steps = 32
        let g = gamma
        let invG = 1.0 / g
        let f = floor
        return (0...steps).map { i in
            let y = Double(i) / Double(steps)
            let normalized = max(0, min(1, (y - f) / (1.0 - f)))
            let output = pow(max(0, 1.0 - pow(normalized, g)), invG)
            return String(format: "%.4f", output)
        }.joined(separator: " ")
    }
}
