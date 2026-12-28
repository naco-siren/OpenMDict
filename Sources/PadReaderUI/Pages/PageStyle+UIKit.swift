//
//  PageStyle+UIKit.swift
//  PadReaderUI
//
//  Builds a page style from UIKit's system colours, resolved for a trait
//  collection, so pages match the light or dark appearance the screen
//  shows at the moment they are rendered.
//

#if os(iOS)
import UIKit

extension PageStyle {

    /// The CSS `rgba(…)` form of `color` as it resolves in
    /// `traitCollection`. Channels are truncated to whole numbers from 0
    /// to 255; alpha keeps its fraction.
    public static func cssColor(_ color: UIColor, in traitCollection: UITraitCollection) -> String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.resolvedColor(with: traitCollection).getRed(&r, green: &g, blue: &b, alpha: &a)
        return "rgba(\(Int(r*255)), \(Int(g*255)), \(Int(b*255)), \(a))"
    }

    /// A style in the system colours: label text, secondary-label status
    /// text, link-coloured links, separator rules and a system-blue accent,
    /// with the default font, sizes and viewport.
    public init(traitCollection: UITraitCollection, domIDs: PageDOMIDs = .standard) {
        self.init(
            textColor: Self.cssColor(.label, in: traitCollection),
            secondaryTextColor: Self.cssColor(.secondaryLabel, in: traitCollection),
            linkColor: Self.cssColor(.link, in: traitCollection),
            separatorColor: Self.cssColor(.separator, in: traitCollection),
            accentColor: Self.cssColor(.systemBlue, in: traitCollection),
            domIDs: domIDs
        )
    }
}
#endif
