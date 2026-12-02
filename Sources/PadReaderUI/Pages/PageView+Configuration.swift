//
//  PageView+Configuration.swift
//  PadReaderUI
//
//  What a page view is built with: the controls it shows and how its web
//  view, links, text, page ids and colours are set up.
//

#if os(iOS)
import PadReaderCore
import UIKit
import WebKit

extension PageView {

    /// The controls and behaviours a page view has. They are chosen when the
    /// view is built.
    public struct Features: OptionSet, Sendable {
        public let rawValue: Int

        public init(rawValue: Int) {
            self.rawValue = rawValue
        }

        // ── Views over the page (bits 1–7, layout order) ──
        /// A placeholder over the web view while a page waits for its source.
        public static let pendingOverlay  = Features(rawValue: 1 << 1)

        // ── Header controls (bits 8–15, leading to trailing) ──
        /// The leading bookmark button.
        public static let bookmark        = Features(rawValue: 1 << 8)
        /// The open-count row under the header.
        public static let openCount       = Features(rawValue: 1 << 9)
        /// The find button and the web view's find interaction (iOS 16+).
        public static let findInPage      = Features(rawValue: 1 << 10)
        /// A trailing button that opens the page in a new window.
        public static let newWindowButton = Features(rawValue: 1 << 11)
        /// The trailing close button.
        public static let closeButton     = Features(rawValue: 1 << 12)
        /// A button for the source's dark-appearance recolouring.
        public static let enhanceDarkMode = Features(rawValue: 1 << 13)

        // ── Interactions (bits 16–23) ──
        /// Dragging the header opens the page elsewhere.
        public static let dragInteraction = Features(rawValue: 1 << 16)
        /// "Jump Search" in the selection's edit menu.
        public static let jumpSearch      = Features(rawValue: 1 << 17)
    }

    /// How a page view is built.
    @MainActor
    public struct Configuration {
        /// The controls the view has.
        public var features: Features
        /// The configuration the view's web view is created with.
        public var webViewConfiguration: WKWebViewConfiguration
        /// Decides which navigations the web view performs.
        public var linkPolicy: PageLinkPolicy
        /// Gives the navigations the policy does not allow their meaning.
        /// A router is stateless, so one instance may be shared by every
        /// page view. With none, those navigations are refused.
        public var linkRouting: (any PageLinkRouting)?
        /// The text the view shows.
        public var strings: PageViewStrings
        /// The ids of the elements the view's scripts address. They must
        /// equal the `domIDs` of the `PageStyle` the app renders pages with.
        public var domIDs: PageDOMIDs
        /// The markup of the pages the view shows, used unless
        /// `loadHTMLContent` passes one. It must match what the app passed
        /// to `PageHTMLRenderer`.
        public var markup: PageMarkup
        /// Selectors naming elements whose colours survive the dark
        /// recolouring, for example emoji flags. Each entry is one complex
        /// selector with no top-level comma.
        public var colorPreservingSelectors: [String]
        /// Whether the enhance button may show. It is read each time the
        /// button's visibility is updated.
        public var showsEnhanceControl: @MainActor () -> Bool
        /// The open-count row's text colour for a count.
        public var openCountColor: @MainActor (Int) -> UIColor
        /// The header's height.
        public var headerHeight: CGFloat
        /// The corner radius of the view's container. Zero leaves corners
        /// square and unclipped.
        public var cornerRadius: CGFloat
        /// The colour behind the page.
        public var backgroundColor: UIColor
        /// The header's colour.
        public var headerBackgroundColor: UIColor
        /// The title's font.
        public var titleFont: UIFont
        /// The source title's font.
        public var subtitleFont: UIFont

        public init(
            features: Features,
            webViewConfiguration: WKWebViewConfiguration,
            linkPolicy: PageLinkPolicy,
            linkRouting: (any PageLinkRouting)? = nil,
            strings: PageViewStrings = .english,
            domIDs: PageDOMIDs = .standard,
            markup: PageMarkup = .fragment,
            colorPreservingSelectors: [String] = [],
            showsEnhanceControl: @escaping @MainActor () -> Bool = { true },
            openCountColor: @escaping @MainActor (Int) -> UIColor = { count in
                switch count {
                case 15...:   return .systemRed
                case 10..<15: return .systemOrange
                case 6..<10:  return .systemBrown
                case 3..<6:   return .secondaryLabel
                default:      return .tertiaryLabel
                }
            },
            headerHeight: CGFloat = 64,
            cornerRadius: CGFloat = 0,
            backgroundColor: UIColor = .secondarySystemGroupedBackground,
            headerBackgroundColor: UIColor = .tertiarySystemFill,
            titleFont: UIFont = .systemFont(ofSize: 17, weight: .semibold),
            subtitleFont: UIFont = .systemFont(ofSize: 11)
        ) {
            self.features = features
            self.webViewConfiguration = webViewConfiguration
            self.linkPolicy = linkPolicy
            self.linkRouting = linkRouting
            self.strings = strings
            self.domIDs = domIDs
            self.markup = markup
            self.colorPreservingSelectors = colorPreservingSelectors
            self.showsEnhanceControl = showsEnhanceControl
            self.openCountColor = openCountColor
            self.headerHeight = headerHeight
            self.cornerRadius = cornerRadius
            self.backgroundColor = backgroundColor
            self.headerBackgroundColor = headerBackgroundColor
            self.titleFont = titleFont
            self.subtitleFont = subtitleFont
        }
    }
}
#endif
