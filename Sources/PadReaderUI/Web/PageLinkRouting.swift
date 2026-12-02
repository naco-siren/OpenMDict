//
//  PageLinkRouting.swift
//  PadReaderUI
//
//  Gives the links a page's policy does not allow their meaning in the
//  app: open another entry, tell the app about the link, or refuse it.
//
//  Why a router apart from the policy. The policy sorts navigations the
//  same way for every app; what a link in an app's own scheme means, and
//  what to do with everything else, only the app knows. The router answers
//  that with a value instead of acting, so the page view keeps the one
//  place where a navigation ends, and one router can serve every page view
//  of a screen.
//

import Foundation

/// A link the policy did not allow. A policy `.allow` is performed by the
/// web view and never routed.
public enum RoutedLink: Equatable, Sendable {
    /// The link's scheme is one of the policy's `interceptedSchemes`.
    /// `scheme` is in lowercase, the form it has there.
    case intercepted(scheme: String)
    /// None of the policy's rules applied.
    case unhandled
}

/// What the page view does with a routed link. Every route ends the
/// navigation: the web view never performs a routed link.
public enum PageLinkRoute: Equatable, Sendable {
    /// Open the entry `key`, scrolled to `fragment` when there is one. The
    /// page view calls its `onOpenEntry` callback with both.
    case openEntry(key: String, fragment: String?)
    /// Tell the app about the link. The page view calls its
    /// `onInterceptedLink` callback with the address and its scheme.
    case notify
    /// Refuse the link; nothing else happens.
    case cancel
}

/// What the router may know about the page the link was activated in.
public struct PageLinkContext: Equatable, Sendable {
    /// Identifier of the source of the page being shown, or `nil` when
    /// the view shows no source's page.
    public var sourceID: String?
    /// The address the web view shows, or `nil` when it shows nothing.
    public var documentURL: URL?

    public init(sourceID: String? = nil, documentURL: URL? = nil) {
        self.sourceID = sourceID
        self.documentURL = documentURL
    }
}

/// Gives an app's links their meaning. A router is stateless: it returns a
/// route and never acts itself, and per-view effects go through the page
/// view's callbacks, so one instance can serve every page view.
@MainActor
public protocol PageLinkRouting {
    /// The route for one link the policy did not allow.
    ///
    /// - Parameters:
    ///   - url: Address of the link.
    ///   - link: How the policy classified it.
    ///   - context: The page the link was activated in.
    func route(_ url: URL, link: RoutedLink, context: PageLinkContext) -> PageLinkRoute
}

/// How one navigation of a page view ends: the policy's decision, and for
/// a link it does not allow, the router's route.
@MainActor
enum PageNavigation {

    /// The end of one navigation.
    enum Outcome: Equatable {
        /// The web view performs the navigation.
        case allow
        /// The web view does not navigate and nothing else happens.
        case cancel
        /// The web view does not navigate; the page view opens the entry.
        case openEntry(key: String, fragment: String?)
        /// The web view does not navigate; the page view tells the app
        /// about `url`, whose scheme is `scheme`.
        case notify(url: URL, scheme: String)
    }

    /// The outcome of one navigation.
    ///
    /// - Parameters:
    ///   - url: Address being navigated to, or `nil` when the navigation
    ///     has none.
    ///   - isOtherNavigation: The web view started the navigation by
    ///     itself (see `PageLinkPolicy.decide`).
    ///   - documentURL: Address the web view is showing.
    ///   - policy: Which navigations the web view performs.
    ///   - routing: What the others mean, or `nil` to refuse them all.
    ///   - context: Passed to the router as given.
    static func outcome(
        for url: URL?,
        isOtherNavigation: Bool,
        documentURL: URL?,
        policy: PageLinkPolicy,
        routing: (any PageLinkRouting)?,
        context: PageLinkContext
    ) -> Outcome {
        guard let url else {
            return .allow
        }

        let link: RoutedLink
        switch policy.decide(url, isOtherNavigation: isOtherNavigation, documentURL: documentURL) {
        case .allow:
            // about:, loads the web view starts itself, and jumps to an
            // anchor inside the page being shown (`href="#part2"`). A page
            // is loaded under a base address in the resource scheme, so
            // that its fonts are same-origin, and a relative anchor link
            // therefore resolves to that scheme rather than to about:blank.
            // Allowing it lets the web view scroll within the page.
            return .allow
        case .intercept(let scheme):
            link = .intercepted(scheme: scheme)
        case .unhandled:
            link = .unhandled
        }

        guard let routing else {
            return .cancel
        }

        switch routing.route(url, link: link, context: context) {
        case .openEntry(let key, let fragment):
            return .openEntry(key: key, fragment: fragment)
        case .notify:
            switch link {
            case .intercepted(let scheme):
                return .notify(url: url, scheme: scheme)
            case .unhandled:
                return .notify(url: url, scheme: url.scheme?.lowercased() ?? "")
            }
        case .cancel:
            return .cancel
        }
    }
}
