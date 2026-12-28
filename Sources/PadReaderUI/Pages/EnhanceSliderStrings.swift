//
//  EnhanceSliderStrings.swift
//  PadReaderUI
//
//  The copy of the popover that sets how strongly a source's pages are
//  recoloured in dark appearance.
//
//  The framework ships no string catalog, so the defaults are plain
//  English; an app that localizes passes its own strings.
//

import Foundation
import PadReaderCore

/// The text the enhance slider popover shows.
public struct EnhanceSliderStrings: Sendable {
    /// The popover's title.
    public var title: String
    /// The label of the on/off switch.
    public var enabled: String
    /// The label of the row that names the chosen tier.
    public var adjustment: String
    /// The note under the switch that says what the recolouring is for.
    public var footer: String
    /// The label at the slider's low end.
    public var minimumLabel: String
    /// The label at the slider's high end.
    public var maximumLabel: String
    /// The name the adjustment row shows for a tier.
    public var tierName: @Sendable (EnhanceDarkModeStrength) -> String

    public init(
        title: String = "Dark Enhancements",
        enabled: String = "Enabled",
        adjustment: String = "Adjustment",
        footer: String = "Improves readability when a source brings its own styles.",
        minimumLabel: String = "Dim",
        maximumLabel: String = "Bright",
        tierName: @escaping @Sendable (EnhanceDarkModeStrength) -> String = { tier in
            switch tier {
            case .dimmest: return "Dimmest"
            case .dimmer: return "Dimmer"
            case .dim: return "Dim"
            case .standard: return "Standard"
            case .bright: return "Bright"
            case .brighter: return "Brighter"
            case .brightest: return "Brightest"
            }
        }
    ) {
        self.title = title
        self.enabled = enabled
        self.adjustment = adjustment
        self.footer = footer
        self.minimumLabel = minimumLabel
        self.maximumLabel = maximumLabel
        self.tierName = tierName
    }

    /// The plain English copy, used when an app passes none.
    public static let english = EnhanceSliderStrings()
}
