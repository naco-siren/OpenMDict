//
//  PageLinkPolicy.swift
//  PadReaderUI
//
//  Decides what a web view showing a page should do with a navigation: let
//  the web view perform it, hand it to the app, or leave it to the app to
//  refuse.
//
//  Why a policy. A page is HTML supplied by a content source, not a web
//  site. Its links fall into a few kinds: links in schemes the app has
//  given its own meaning (go to another entry, play a sound), loads the
//  web view starts by itself (the page, its frames), jumps to an anchor
//  inside the page being shown, and everything else. Only the app knows
//  what its own schemes mean and what "everything else" should do, but
//  telling the kinds apart is the same for every app, and the order of the
//  checks matters, so that part lives here.
//
//  Why the anchor rule. A page is loaded under a base address in the
//  resource scheme (`<scheme>://<source id>/`), so that its fonts and
//  other files are same-origin. A link written as `href="#part2"` then
//  resolves to an address in that scheme. It must be allowed, or the web
//  view cannot scroll within the page. There are two rules. `.sameHost`
//  compares the scheme, the host and the presence of a fragment, not the
//  path, so a link with a fragment to another path under the same host is
//  allowed too. `.sameDocument` allows a fragment link only to the
//  document being shown, compared without fragments, so a fragment link
//  to another document of the same source reaches the app, which can open
//  it as a page. Under either rule a resource-scheme link without a
//  fragment, or to another host, is left to the app.
//
//  The policy takes plain values rather than web view types, so it can be
//  tested without a web view. A navigation that has no address at all
//  never reaches it: the caller decides that case before asking.
//

import Foundation

public struct PageLinkPolicy: Sendable {

    /// What to do with one navigation.
    public enum Decision: Equatable, Sendable {
        /// Let the web view perform the navigation.
        case allow
        /// The address is in one of the app's own schemes. The app handles
        /// it and the web view must not navigate. `scheme` is the address's
        /// scheme in lowercase, which is the form it has in
        /// `interceptedSchemes`.
        case intercept(scheme: String)
        /// None of the rules applies. The app chooses what this means, for
        /// example refusing the navigation or opening the address
        /// elsewhere.
        case unhandled
    }

    /// Which resource-scheme links with a fragment the web view performs
    /// itself, as jumps within the page being shown.
    public enum AnchorRule: Sendable, Equatable {
        /// The link's host equals the host of the address being shown. The
        /// path is not compared.
        case sameHost
        /// The link and the address being shown are the same document:
        /// they agree in scheme, host, port, path and query, compared
        /// without their fragments. Only the URL form of `decide` can
        /// compare documents.
        case sameDocument
    }

    /// Schemes whose links the app handles itself.
    ///
    /// An address's scheme is lowercased before it is looked up here, and
    /// the members are compared as given, so a member that is not all
    /// lowercase never matches.
    public let interceptedSchemes: Set<String>

    /// Scheme under which pages and their files are served.
    ///
    /// An address's scheme is lowercased before it is compared with this
    /// value, and the value is compared as given, so a value that is not
    /// all lowercase never matches.
    public let resourceScheme: String

    /// Which resource-scheme links with a fragment are jumps within the
    /// page being shown.
    public let anchorRule: AnchorRule

    /// - Parameters:
    ///   - interceptedSchemes: Lowercase schemes whose links the app
    ///     handles itself.
    ///   - resourceScheme: Lowercase scheme under which pages and their
    ///     files are served.
    ///   - anchorRule: Which resource-scheme links with a fragment the web
    ///     view performs itself.
    public init(interceptedSchemes: Set<String>, resourceScheme: String,
                anchorRule: AnchorRule = .sameHost) {
        self.interceptedSchemes = interceptedSchemes
        self.resourceScheme = resourceScheme
        self.anchorRule = anchorRule
    }

    /// Decides one navigation. The rules are tried in this order and the
    /// first that applies gives the result:
    ///
    /// 1. The scheme, lowercased, is in `interceptedSchemes`:
    ///    `.intercept` with the lowercased scheme.
    /// 2. The scheme, lowercased, is `about`: `.allow`.
    /// 3. `isOtherNavigation` is `true`: `.allow`.
    /// 4. Under `.sameHost` only: the scheme, lowercased, equals
    ///    `resourceScheme`, `hasFragment` is `true`, and `host` equals
    ///    `documentHost`: `.allow`.
    /// 5. Otherwise `.unhandled`.
    ///
    /// These values cannot tell whether two addresses are the same
    /// document, so under `.sameDocument` rule 4 never applies here and a
    /// resource-scheme link with a fragment is `.unhandled`. Callers with
    /// that rule use `decide(_:isOtherNavigation:documentURL:)`.
    ///
    /// A missing scheme (`nil`) is treated as the empty string. Rules 1
    /// and 2 do not look at any other parameter, so a link in an
    /// intercepted scheme is intercepted even when the web view started
    /// the navigation by itself.
    ///
    /// - Parameters:
    ///   - scheme: Scheme of the address being navigated to, in any
    ///     letter case, or `nil` when the address has none.
    ///   - isOtherNavigation: The navigation was not started by the user
    ///     activating a link, submitting a form, going back or forward, or
    ///     reloading. Loading a page into the web view and loading its
    ///     frames are navigations of this kind.
    ///   - hasFragment: The address has a fragment part. An address that
    ///     ends in `#` has one (an empty one) and counts; an address with
    ///     no `#` does not.
    ///   - host: Host of the address being navigated to, or `nil` when it
    ///     has none.
    ///   - documentHost: Host of the address the web view is showing, or
    ///     `nil` when it shows nothing or that address has no host. The
    ///     two hosts are compared exactly, letter case included, and two
    ///     `nil` hosts count as equal.
    public func decide(
        scheme: String?,
        isOtherNavigation: Bool,
        hasFragment: Bool,
        host: String?,
        documentHost: String?
    ) -> Decision {
        let scheme = scheme?.lowercased() ?? ""

        if let decision = decisionBeforeAnchorRule(scheme: scheme, isOtherNavigation: isOtherNavigation) {
            return decision
        }
        if anchorRule == .sameHost, scheme == resourceScheme, hasFragment, host == documentHost {
            return .allow
        }
        return .unhandled
    }

    /// Decides one navigation from the two addresses. Rules 1-3 and 5 are
    /// those of `decide(scheme:isOtherNavigation:hasFragment:host:documentHost:)`,
    /// applied to `url.scheme`. Rule 4 depends on `anchorRule`:
    ///
    /// - `.sameHost`: the result is exactly that of the other form given
    ///   `url.scheme`, whether `url.fragment` is non-nil, `url.host` and
    ///   `documentURL?.host`.
    /// - `.sameDocument`: `.allow` when the scheme, lowercased, equals
    ///   `resourceScheme`, `url` has a fragment, and `url` and
    ///   `documentURL` are the same document. They are when both can be
    ///   split into components and agree in lowercased scheme,
    ///   percent-encoded host, port, percent-encoded path and
    ///   percent-encoded query, where a missing query differs from an
    ///   empty one. Fragments are not compared. A `nil` `documentURL` is
    ///   never the same document.
    ///
    /// - Parameters:
    ///   - url: Address being navigated to.
    ///   - isOtherNavigation: As in the other form.
    ///   - documentURL: Address the web view is showing, or `nil` when it
    ///     shows nothing.
    public func decide(_ url: URL, isOtherNavigation: Bool, documentURL: URL?) -> Decision {
        switch anchorRule {
        case .sameHost:
            return decide(
                scheme: url.scheme,
                isOtherNavigation: isOtherNavigation,
                hasFragment: url.fragment != nil,
                host: url.host,
                documentHost: documentURL?.host
            )
        case .sameDocument:
            let scheme = url.scheme?.lowercased() ?? ""
            if let decision = decisionBeforeAnchorRule(scheme: scheme, isOtherNavigation: isOtherNavigation) {
                return decision
            }
            if scheme == resourceScheme, url.fragment != nil,
               let documentURL, Self.isSameDocument(url, documentURL) {
                return .allow
            }
            return .unhandled
        }
    }

    /// Rules 1-3, for a scheme already lowercased; `nil` when none applies.
    private func decisionBeforeAnchorRule(scheme: String, isOtherNavigation: Bool) -> Decision? {
        if interceptedSchemes.contains(scheme) {
            return .intercept(scheme: scheme)
        }
        if scheme == "about" {
            return .allow
        }
        if isOtherNavigation {
            return .allow
        }
        return nil
    }

    /// Whether two addresses name the same document, fragments aside.
    /// Percent-encoded forms are compared, so an encoded `/` in a path
    /// differs from a plain one.
    private static func isSameDocument(_ a: URL, _ b: URL) -> Bool {
        guard let a = URLComponents(url: a, resolvingAgainstBaseURL: false),
              let b = URLComponents(url: b, resolvingAgainstBaseURL: false) else {
            return false
        }
        return a.scheme?.lowercased() == b.scheme?.lowercased()
            && a.percentEncodedHost == b.percentEncodedHost
            && a.port == b.port
            && a.percentEncodedPath == b.percentEncodedPath
            && a.percentEncodedQuery == b.percentEncodedQuery
    }
}
