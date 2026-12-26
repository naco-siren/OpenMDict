//
//  ArticlePageView.swift
//  OpenMDict-iOS
//
//  OpenMDict's page view: PadReaderUI's PageView with the app's link
//  schemes, strings, settings and page ids. The compact pager, the regular
//  cells and the Action Extension all build pages from here, so this file
//  is in the extension's exception set.
//

import OpenMDict
import PadReaderCore
import PadReaderUI
import UIKit
import WebKit

typealias ArticlePageView = PageView

// MARK: - Features Presets

extension PageView.Features {
    static let compactPager: Self = [.pendingOverlay, .bookmark, .openCount,
                                     .findInPage, .enhanceDarkMode, .closeButton,
                                     .jumpSearch]
    static let regularCell: Self = [.pendingOverlay, .bookmark, .openCount,
                                    .findInPage, .enhanceDarkMode,
                                    .newWindowButton, .closeButton,
                                    .dragInteraction, .jumpSearch]
    static let actionExtension: Self = [.bookmark, .openCount,
                                        .enhanceDarkMode, .jumpSearch]

    /// OpenMDict's name for the open-count row.
    static var lookupCount: Self { .openCount }
}

// MARK: - Configuration

extension PageView.Configuration {
    /// OpenMDict's configuration: its link schemes and router, strings,
    /// page ids, fragment markup, the `.dir` flags, its settings and the
    /// colours of its lookup count.
    init(features: PageView.Features, webViewConfiguration: WKWebViewConfiguration,
         headerHeight: CGFloat = 64, cornerRadius: CGFloat = 0,
         titleFont: UIFont = .systemFont(ofSize: 17, weight: .semibold),
         subtitleFont: UIFont = .systemFont(ofSize: 11)) {
        self.init(features: features, webViewConfiguration: webViewConfiguration,
                  linkPolicy: PageView.linkPolicy, linkRouting: OpenMDictLinkRouter(),
                  strings: .openMDict, domIDs: ArticleHTMLRenderer.domIDs, markup: .fragment,
                  colorPreservingSelectors: [".dir"],
                  showsEnhanceControl: { UserDefaults.shared.showEnhanceDarkMode },
                  openCountColor: Self.lookupCountColor(_:),
                  headerHeight: headerHeight, cornerRadius: cornerRadius,
                  titleFont: titleFont, subtitleFont: subtitleFont)
    }

    /// A word looked up many times is one the reader keeps forgetting, so
    /// the count goes from faint over brown and orange to red.
    private static func lookupCountColor(_ count: Int) -> UIColor {
        switch count {
        case 15...:   return .systemRed
        case 10..<15: return .systemOrange
        case 6..<10:  return .systemBrown
        case 3..<6:   return .secondaryLabel
        default:      return .tertiaryLabel
        }
    }

    /// Compact pager pages (ArticleViewController) — 64pt header, no rounded corners.
    /// On iPad (supportsMultipleScenes), includes the "Open in New Window" button;
    /// on iPhone, the button is omitted because multi-scene is not available.
    static func compactPager(webViewConfig: WKWebViewConfiguration) -> Self {
        .init(features: .compactPager, webViewConfiguration: webViewConfig)
    }

    /// Regular collection view cells (ArticleCell) — 46pt header, rounded corners.
    /// 46pt accommodates 2 lines (title + subtitle). Lookup count is in a separate info row.
    static func regularCell(webViewConfig: WKWebViewConfiguration) -> Self {
        .init(features: .regularCell, webViewConfiguration: webViewConfig,
              headerHeight: 46, cornerRadius: 12,
              titleFont: .systemFont(ofSize: 15, weight: .semibold),
              subtitleFont: .systemFont(ofSize: 12))
    }

    /// Action Extension pager pages (ActionViewController) — 64pt header, no toolbar buttons.
    static func actionExtension(webViewConfig: WKWebViewConfiguration) -> Self {
        .init(features: .actionExtension, webViewConfiguration: webViewConfig)
    }
}

// MARK: - OpenMDict Members

extension PageView {
    /// Which navigations an OpenMDict page allows, hands to the router, or refuses.
    static let linkPolicy = PageLinkPolicy(
        interceptedSchemes: ["entry", "sound"],
        resourceScheme: AppIdentifiers.ResourceScheme.scheme
    )

    static func registerJumpSearchMenuItem() {
        registerJumpSearchMenuItem(title: L10n.Articles.jumpSearch)
    }

    /// `fragment` carries the `#anchor` part of `entry://word#anchor` so the
    /// caller can scroll the target article into view at that DOM id after it
    /// loads.  nil when the URL has no fragment.
    var onEntryLinkTapped: ((_ word: String, _ fragment: String?) -> Void)? {
        get { onOpenEntry }
        set { onOpenEntry = newValue }
    }

    var onSoundLinkTapped: ((_ url: URL) -> Void)? {
        get { onInterceptedLink.map { handler in { url in handler(url, "sound") } } }
        set {
            onInterceptedLink = newValue.map { handler in
                { url, scheme in if scheme == "sound" { handler(url) } }
            }
        }
    }

    func configure(word: String, dictName: String, dictId: String, isBookmarked: Bool) {
        configure(title: word, sourceTitle: dictName, sourceID: dictId, isBookmarked: isBookmarked)
    }

    func setLookupCount(_ count: Int) {
        setOpenCount(count > 0 && UserDefaults.shared.showLookupCount ? count : nil)
    }

    /// Extract (word, fragment) from an `entry://` URL.
    ///
    /// Parses via `absoluteString` + `removingPercentEncoding` instead of
    /// `URL.host` for two reasons:
    ///
    /// 1. **Lenient grammar**: `URL(string:)` rejects unencoded spaces, so a
    ///    raw `<a href="entry://bank · n.">` that slipped through unencoded
    ///    would have `URL.host == nil`.  The absoluteString path doesn't
    ///    care about URL grammar — it just works on whatever bytes WebKit
    ///    handed us.
    /// 2. **UTF-8 percent-decoding**: `removingPercentEncoding` is explicitly
    ///    UTF-8, which is what we want for MDX keys that legitimately
    ///    contain non-ASCII chars (a `·` middle-dot homograph
    ///    disambiguator is the trigger case).
    ///
    /// Returns ("", nil) when there's nothing parseable after `entry://`.
    static func parseEntryNavigation(_ url: URL) -> (word: String, fragment: String?) {
        // Split at "#" first, then decode each part (a target may contain
        // an encoded "#").
        if let parsed = EntryLink.parse(url.absoluteString) {
            return parsed
        }
        let raw = url.absoluteString
        let stripped: String = {
            if raw.lowercased().hasPrefix("entry://") {
                return String(raw.dropFirst("entry://".count))
            }
            return raw
        }()
        let decoded = stripped.removingPercentEncoding ?? stripped
        if let hashIdx = decoded.firstIndex(of: "#") {
            let word = String(decoded[..<hashIdx])
            let frag = String(decoded[decoded.index(after: hashIdx)...])
            return (word, frag.isEmpty ? nil : frag)
        }
        return (decoded, nil)
    }
}

// MARK: - Link Router

/// OpenMDict's links: `entry://` opens the entry it names, `sound://` goes
/// to the view's sound callback, anything else the policy left is refused.
struct OpenMDictLinkRouter: PageLinkRouting {
    func route(_ url: URL, link: RoutedLink, context: PageLinkContext) -> PageLinkRoute {
        switch link {
        case .intercepted(scheme: "entry"):
            // Always parse via absoluteString + UTF-8 percent-decode — see
            // `parseEntryNavigation` for the iOS `URL.host` Latin-1 mojibake
            // gotcha.  HTML-side UTF-8 enforcement happens in
            // `loadHTMLContent` (explicit characterEncodingName:"utf-8");
            // both fixes together fix the `entry://bank · n.` round-trip.
            let (targetWord, fragment) = PageView.parseEntryNavigation(url)
            return targetWord.isEmpty ? .cancel : .openEntry(key: targetWord, fragment: fragment)
        case .intercepted:
            // "sound" — the only other intercepted scheme.
            return .notify
        case .unhandled:
            return .cancel
        }
    }
}

// MARK: - Strings

extension PageViewStrings {
    static var openMDict: PageViewStrings {
        PageViewStrings(jumpSearch: L10n.Articles.jumpSearch,
                        openCount: { L10n.Articles.lookupCount($0) },
                        loadingTitle: { L10n.Articles.loadingWord($0) },
                        loadingMessage: { L10n.Articles.loadingMessage(dictName: $0) },
                        enhanceSlider: .openMDict)
    }
}

extension EnhanceSliderStrings {
    static var openMDict: EnhanceSliderStrings {
        EnhanceSliderStrings(title: L10n.Detail.enhanceDarkModeTitle,
                             enabled: L10n.Detail.enhanceDarkModeEnabled,
                             adjustment: L10n.Detail.enhanceDarkModeAdjustment,
                             footer: L10n.Detail.enhanceDarkModeDescription,
                             minimumLabel: L10n.Detail.enhanceDim,
                             maximumLabel: L10n.Detail.enhanceBright,
                             tierName: { tier in
                                 switch tier {
                                 case .dimmest: L10n.Detail.enhanceDimmest
                                 case .dimmer: L10n.Detail.enhanceDimmer
                                 case .dim: L10n.Detail.enhanceDim
                                 case .standard: L10n.Detail.enhanceStandard
                                 case .bright: L10n.Detail.enhanceBright
                                 case .brighter: L10n.Detail.enhanceBrighter
                                 case .brightest: L10n.Detail.enhanceBrightest
                                 }
                             })
    }
}
