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
//  view cannot scroll within the page. The rule compares the scheme, the
//  host and the presence of a fragment, not the path: a link with a
//  fragment to another path under the same host is allowed too. A
//  resource-scheme link without a fragment, or to another host, is left to
//  the app.
//
//  The policy takes plain values rather than web view types, so it can be
//  tested without a web view. A navigation that has no address at all
//  never reaches it: the app decides that case before asking.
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

    /// - Parameters:
    ///   - interceptedSchemes: Lowercase schemes whose links the app
    ///     handles itself.
    ///   - resourceScheme: Lowercase scheme under which pages and their
    ///     files are served.
    public init(interceptedSchemes: Set<String>, resourceScheme: String) {
        self.interceptedSchemes = interceptedSchemes
        self.resourceScheme = resourceScheme
    }

    /// Decides one navigation. The rules are tried in this order and the
    /// first that applies gives the result:
    ///
    /// 1. The scheme, lowercased, is in `interceptedSchemes`:
    ///    `.intercept` with the lowercased scheme.
    /// 2. The scheme, lowercased, is `about`: `.allow`.
    /// 3. `isOtherNavigation` is `true`: `.allow`.
    /// 4. The scheme, lowercased, equals `resourceScheme`, `hasFragment`
    ///    is `true`, and `host` equals `documentHost`: `.allow`.
    /// 5. Otherwise `.unhandled`.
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

        if interceptedSchemes.contains(scheme) {
            return .intercept(scheme: scheme)
        }
        if scheme == "about" {
            return .allow
        }
        if isOtherNavigation {
            return .allow
        }
        if scheme == resourceScheme, hasFragment, host == documentHost {
            return .allow
        }
        return .unhandled
    }
}
