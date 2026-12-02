import Testing
import Foundation
@testable import PadReaderUI

// MARK: - Fixtures

/// The three accessors of `URL` that the app's navigation delegate reads,
/// as plain values, so that every combination can be built — including ones
/// `URL(string:)` would never produce.
private struct LinkAddress: CustomStringConvertible {
    var scheme: String?
    var fragment: String?
    var host: String?

    init(scheme: String?, fragment: String?, host: String?) {
        self.scheme = scheme
        self.fragment = fragment
        self.host = host
    }

    /// The same three values as Foundation reports them for a real address.
    init(_ url: URL) {
        scheme = url.scheme
        fragment = url.fragment
        host = url.host
    }

    var description: String {
        "scheme=\(scheme.map { "\"\($0)\"" } ?? "nil") "
            + "fragment=\(fragment.map { "\"\($0)\"" } ?? "nil") "
            + "host=\(host.map { "\"\($0)\"" } ?? "nil")"
    }
}

/// One call of the delegate method.
private struct LinkScenario: CustomStringConvertible {
    /// `navigationAction.request.url`
    var url: LinkAddress?
    /// `navigationAction.navigationType == .other`
    var isOther: Bool
    /// `webView.url`
    var documentURL: LinkAddress?

    var description: String {
        "url=[\(url.map { "\($0)" } ?? "nil")] other=\(isOther) "
            + "document=[\(documentURL.map { "\($0)" } ?? "nil")]"
    }
}

/// Everything observable about one call: which app handler ran, and what
/// the decision handler was given.
private enum LinkEvent: Equatable {
    case handledEntryLink, handledSoundLink
    case allowed, cancelled
}

/// The app's two own link schemes and the scheme its pages are served
/// under (`AppIdentifiers.ResourceScheme.scheme`).
private let appInterceptedSchemes: Set<String> = ["entry", "sound"]
private let appResourceScheme = "mdict"

/// Faithful transcription of the app's delegate method
/// (`d8d0e9f:Apps/iOS/OpenMDict-iOS/OpenMDict-iOS/Screens/Detail/ArticlePageView.swift`,
/// `webView(_:decidePolicyFor:decisionHandler:)`, lines 840-885, before the
/// link policy), over plain values. `.handledEntryLink` stands for
/// lines 855-858 (parse the address, call the entry handler when a target
/// was found), `.handledSoundLink` for line 862.
private func referenceDecidePolicy(_ s: LinkScenario) -> [LinkEvent] {
    var events: [LinkEvent] = []
    guard let url = s.url else {                                        // 841
        events.append(.allowed)                                         // 842
        return events
    }

    let scheme = url.scheme?.lowercased() ?? ""                         // 846

    switch scheme {                                                     // 848
    case "entry":                                                       // 849
        events.append(.handledEntryLink)                                // 855-858
        events.append(.cancelled)                                       // 859

    case "sound":                                                       // 861
        events.append(.handledSoundLink)                                // 862
        events.append(.cancelled)                                       // 863

    case "about":                                                       // 865
        events.append(.allowed)                                         // 866

    default:                                                            // 868
        if s.isOther {                                                  // 869
            events.append(.allowed)                                     // 870
        } else if scheme == appResourceScheme,                          // 871
                  url.fragment != nil,                                  // 872
                  url.host == s.documentURL?.host {                     // 873
            events.append(.allowed)                                     // 880
        } else {
            events.append(.cancelled)                                   // 882
        }
    }
    return events
}

/// The same method written the way the app is meant to call the policy.
private func policyDecidePolicy(_ s: LinkScenario) -> [LinkEvent] {
    let policy = PageLinkPolicy(interceptedSchemes: appInterceptedSchemes,
                                resourceScheme: appResourceScheme)
    var events: [LinkEvent] = []
    guard let url = s.url else {
        events.append(.allowed)
        return events
    }

    let decision = policy.decide(
        scheme: url.scheme,
        isOtherNavigation: s.isOther,
        hasFragment: url.fragment != nil,
        host: url.host,
        documentHost: s.documentURL?.host
    )
    switch decision {
    case .intercept(let scheme):
        if scheme == "entry" {
            events.append(.handledEntryLink)
        } else {
            events.append(.handledSoundLink)
        }
        events.append(.cancelled)
    case .allow:
        events.append(.allowed)
    case .unhandled:
        events.append(.cancelled)
    }
    return events
}

/// The method written the way the page view ends a navigation: through
/// `PageNavigation.outcome` with a router that records which app handler
/// would run. The router records a handled link before it looks at the
/// address, so an entry link without a key counts as handled, as it does
/// in the original.
@MainActor
private final class LinkEventSpy: PageLinkRouting {
    var events: [LinkEvent] = []

    func route(_ url: URL, link: RoutedLink, context: PageLinkContext) -> PageLinkRoute {
        switch link {
        case .intercepted(scheme: "entry"):
            events.append(.handledEntryLink)
            return .cancel
        case .intercepted:
            events.append(.handledSoundLink)
            return .notify
        case .unhandled:
            return .cancel
        }
    }
}

@MainActor
private func navigationDecidePolicy(url: URL?, isOther: Bool, documentURL: URL?) -> [LinkEvent] {
    let policy = PageLinkPolicy(interceptedSchemes: appInterceptedSchemes,
                                resourceScheme: appResourceScheme,
                                anchorRule: .sameHost)
    let spy = LinkEventSpy()
    let outcome = PageNavigation.outcome(
        for: url, isOtherNavigation: isOther, documentURL: documentURL,
        policy: policy, routing: spy, context: PageLinkContext(documentURL: documentURL)
    )
    var events = spy.events
    events.append(outcome == .allow ? .allowed : .cancelled)
    return events
}

/// Small deterministic generator (64-bit linear congruential, constant seed).
private struct LinkLCG {
    var state: UInt64

    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state >> 33
    }

    mutating func bool() -> Bool { next() % 2 == 0 }

    mutating func pick<T>(_ values: [T]) -> T {
        values[Int(next() % UInt64(values.count))]
    }

    /// The word with each letter's case chosen at random.
    mutating func mixedCase(_ word: String) -> String {
        var result = ""
        for character in word {
            result += bool() ? character.uppercased() : character.lowercased()
        }
        return result
    }
}

// MARK: - Tests

@Suite
struct PageLinkPolicyTests {

    private static let policy = PageLinkPolicy(interceptedSchemes: appInterceptedSchemes,
                                               resourceScheme: appResourceScheme)

    private static func scenario(_ url: String?, other: Bool = false, document: String? = nil) -> LinkScenario {
        LinkScenario(
            url: url.map { LinkAddress(URL(string: $0)!) },
            isOther: other,
            documentURL: document.map { LinkAddress(URL(string: $0)!) }
        )
    }

    /// Real addresses: (address, other navigation, address being shown,
    /// how the original method ends).
    private static let realAddressTable: [(String?, Bool, String?, [LinkEvent])] = {
        let page = "mdict://source-1/"
        return [
            // No address at all: decided by the app, allowed.
            (nil, false, page, [.allowed]),
            (nil, true, nil, [.allowed]),
            // The app's own schemes, in any letter case, however started.
            ("entry://word", false, page, [.handledEntryLink, .cancelled]),
            ("ENTRY://word#part", true, page, [.handledEntryLink, .cancelled]),
            ("sound://clip.mp3", false, page, [.handledSoundLink, .cancelled]),
            ("Sound://clip.mp3", true, nil, [.handledSoundLink, .cancelled]),
            // An entry link without a key still reaches the handler step.
            ("entry://", false, page, [.handledEntryLink, .cancelled]),
            // about:
            ("about:blank", false, page, [.allowed]),
            ("about:blank#part", false, nil, [.allowed]),
            // The page load itself and its frames.
            ("mdict://source-1/", true, nil, [.allowed]),
            ("https://example.com/frame", true, page, [.allowed]),
            // Anchor inside the page being shown.
            ("mdict://source-1/#part2", false, page, [.allowed]),
            ("MDICT://source-1/#part2", false, page, [.allowed]),
            ("mdict://source-1/other#part2", false, page, [.allowed]),
            // Same page, no fragment: not an anchor jump.
            ("mdict://source-1/", false, page, [.cancelled]),
            ("mdict://source-1/other", false, page, [.cancelled]),
            // Fragment, but another source's page.
            ("mdict://source-2/#part2", false, page, [.cancelled]),
            // Fragment, but nothing is shown yet (host vs nil).
            ("mdict://source-1/#part2", false, nil, [.cancelled]),
            // Neither address has a host: nil equals nil.
            ("mdict:page#part2", false, "about:blank", [.allowed]),
            ("mdict:page#part2", false, nil, [.allowed]),
            // The outside world, tapped.
            ("https://example.com/", false, page, [.cancelled]),
            ("https://example.com/#top", false, "https://example.com/", [.cancelled]),
            ("mailto:someone@example.com", false, page, [.cancelled]),
            // No scheme.
            ("#part2", false, page, [.cancelled]),
            ("#part2", true, page, [.allowed]),
        ]
    }()

    /// Addresses `URL(string:)` accepts, built from schemes, hosts, paths,
    /// queries and fragments picked by a fixed-seed generator.
    private static let generatedURLs: [URL] = {
        var rng = LinkLCG(state: 0xACE0_F_BA5E_2024)
        let schemes = ["mdict", "MDICT", "Mdict", "entry", "Entry", "sound", "about", "http", "https",
                       "file", "mdicts", ""]
        let hosts: [String?] = [nil, "", "source-1", "Source-1", "source-2", "example.com", "a b"]
        let paths = ["", "/", "/other", "/a/b", "/a%2Fb", "/dir/", "page", "blank"]
        let queries: [String?] = [nil, nil, "", "x=1"]
        let fragments: [String?] = [nil, nil, "", "part2", "a b"]
        var urls: [URL] = []
        while urls.count < 1500 {
            var text = ""
            let scheme = rng.pick(schemes)
            if !scheme.isEmpty { text += scheme + ":" }
            if let host = rng.pick(hosts) { text += "//" + host }
            text += rng.pick(paths)
            if let query = rng.pick(queries) { text += "?" + query }
            if let fragment = rng.pick(fragments) { text += "#" + fragment }
            if let url = URL(string: text) { urls.append(url) }
        }
        return urls
    }()

    // MARK: rules, one at a time

    @Test("Intercepted schemes win over everything else and are reported in lowercase")
    func interceptedSchemes() {
        for scheme in ["entry", "ENTRY", "Entry", "eNtRy"] {
            for other in [false, true] {
                for hasFragment in [false, true] {
                    let decision = Self.policy.decide(scheme: scheme, isOtherNavigation: other,
                                                      hasFragment: hasFragment, host: "a", documentHost: "b")
                    #expect(decision == .intercept(scheme: "entry"), "\(scheme) other=\(other)")
                }
            }
        }
        let sound = Self.policy.decide(scheme: "Sound", isOtherNavigation: true, hasFragment: false,
                                       host: nil, documentHost: nil)
        #expect(sound == .intercept(scheme: "sound"))
    }

    @Test("The about scheme is allowed whatever started the navigation")
    func aboutScheme() {
        for scheme in ["about", "ABOUT", "About"] {
            for other in [false, true] {
                let decision = Self.policy.decide(scheme: scheme, isOtherNavigation: other,
                                                  hasFragment: false, host: nil, documentHost: "a")
                #expect(decision == .allow, "\(scheme) other=\(other)")
            }
        }
    }

    @Test("An intercepted scheme is checked before the about rule")
    func interceptBeforeAbout() {
        let policy = PageLinkPolicy(interceptedSchemes: ["about"], resourceScheme: "reader")
        let decision = policy.decide(scheme: "About", isOtherNavigation: true, hasFragment: false,
                                     host: nil, documentHost: nil)
        #expect(decision == .intercept(scheme: "about"))
    }

    @Test("An intercepted scheme is checked before the resource scheme's anchor rule")
    func interceptBeforeResource() {
        let policy = PageLinkPolicy(interceptedSchemes: ["reader"], resourceScheme: "reader")
        let decision = policy.decide(scheme: "reader", isOtherNavigation: false, hasFragment: true,
                                     host: "a", documentHost: "a")
        #expect(decision == .intercept(scheme: "reader"))
    }

    @Test("Navigations the web view starts by itself are allowed in any other scheme")
    func otherNavigations() {
        for scheme in [nil, "", "mdict", "http", "https", "file", "tel", "x-unknown"] as [String?] {
            let decision = Self.policy.decide(scheme: scheme, isOtherNavigation: true, hasFragment: false,
                                              host: "a", documentHost: "b")
            #expect(decision == .allow, "\(scheme ?? "nil")")
        }
    }

    @Test("Anchor rule: every combination of scheme, fragment and hosts")
    func anchorTable() {
        // (scheme, hasFragment, host, documentHost, decision) — never an "other" navigation.
        let table: [(String?, Bool, String?, String?, PageLinkPolicy.Decision)] = [
            ("mdict", true, "a", "a", .allow),
            ("MDICT", true, "a", "a", .allow),
            ("MDict", true, "a", "a", .allow),
            ("mdict", true, nil, nil, .allow),
            ("mdict", true, "", "", .allow),
            ("mdict", false, "a", "a", .unhandled),
            ("mdict", false, nil, nil, .unhandled),
            ("mdict", true, "a", "b", .unhandled),
            ("mdict", true, "a", "A", .unhandled),
            ("mdict", true, "a", nil, .unhandled),
            ("mdict", true, nil, "a", .unhandled),
            ("mdict", true, "", nil, .unhandled),
            ("mdict", true, nil, "", .unhandled),
            ("http", true, "a", "a", .unhandled),
            ("https", true, "a", "a", .unhandled),
            ("file", true, nil, nil, .unhandled),
            ("mdictx", true, "a", "a", .unhandled),
            ("", true, nil, nil, .unhandled),
            (nil, true, nil, nil, .unhandled),
        ]
        for (scheme, hasFragment, host, documentHost, expected) in table {
            let decision = Self.policy.decide(scheme: scheme, isOtherNavigation: false,
                                              hasFragment: hasFragment, host: host, documentHost: documentHost)
            #expect(decision == expected,
                    "scheme=\(scheme ?? "nil") fragment=\(hasFragment) host=\(host ?? "nil") document=\(documentHost ?? "nil")")
        }
    }

    @Test("A missing scheme is the empty string: it matches an empty configured scheme")
    func missingSchemeIsEmpty() {
        let intercepting = PageLinkPolicy(interceptedSchemes: [""], resourceScheme: "reader")
        let intercepted = intercepting.decide(scheme: nil, isOtherNavigation: false, hasFragment: false,
                                              host: nil, documentHost: nil)
        #expect(intercepted == .intercept(scheme: ""))

        let serving = PageLinkPolicy(interceptedSchemes: [], resourceScheme: "")
        let anchor = serving.decide(scheme: nil, isOtherNavigation: false, hasFragment: true,
                                    host: nil, documentHost: nil)
        #expect(anchor == .allow)
    }

    @Test("Configured schemes are compared as given: ones that are not lowercase never match")
    func configuredSchemesAreNotNormalised() {
        let policy = PageLinkPolicy(interceptedSchemes: ["Entry"], resourceScheme: "Reader")
        for scheme in ["entry", "Entry", "ENTRY"] {
            let decision = policy.decide(scheme: scheme, isOtherNavigation: false, hasFragment: true,
                                         host: "a", documentHost: "a")
            #expect(decision == .unhandled, "\(scheme)")
        }
        for scheme in ["reader", "Reader", "READER"] {
            let decision = policy.decide(scheme: scheme, isOtherNavigation: false, hasFragment: true,
                                         host: "a", documentHost: "a")
            #expect(decision == .unhandled, "\(scheme)")
        }
    }

    @Test("The configuration is kept as given; the anchor rule defaults to the same host")
    func configuration() {
        let policy = PageLinkPolicy(interceptedSchemes: ["a", "b"], resourceScheme: "reader")
        #expect(policy.interceptedSchemes == ["a", "b"])
        #expect(policy.resourceScheme == "reader")
        #expect(policy.anchorRule == .sameHost)

        let sameDocument = PageLinkPolicy(interceptedSchemes: [], resourceScheme: "reader",
                                          anchorRule: .sameDocument)
        #expect(sameDocument.anchorRule == .sameDocument)
    }

    // MARK: the same-document anchor rule

    private static let archive = PageLinkPolicy(interceptedSchemes: ["cite"], resourceScheme: "archive",
                                                anchorRule: .sameDocument)

    @Test("Same document: fragment links are allowed only to the document being shown")
    func sameDocumentTable() {
        let shown = "archive://box-letters/1923/07/12-harbour.txt"
        // (address, address being shown, decision), never an "other" navigation.
        let table: [(String, String?, PageLinkPolicy.Decision)] = [
            // The document being shown.
            ("\(shown)#ps", shown, .allow),
            ("\(shown)#", shown, .allow),
            // The shown address has a fragment of its own.
            ("\(shown)#ps", "\(shown)#top", .allow),
            // The scheme in upper case, on either side.
            ("ARCHIVE://box-letters/1923/07/12-harbour.txt#ps", shown, .allow),
            ("\(shown)#ps", "Archive://box-letters/1923/07/12-harbour.txt", .allow),
            // Another document of the same source.
            ("archive://box-letters/1931/01/02-reply.txt#p2", shown, .unhandled),
            // Same path, different query.
            ("archive://box-letters/a?x=1#f", "archive://box-letters/a", .unhandled),
            ("archive://box-letters/a?#f", "archive://box-letters/a", .unhandled),
            // A trailing slash is a different path.
            ("archive://box-letters/dir/#a", "archive://box-letters/dir", .unhandled),
            // An encoded slash is not a slash.
            ("archive://box-letters/a%2Fb#x", "archive://box-letters/a/b", .unhandled),
            // No fragment.
            (shown, shown, .unhandled),
            // Another host.
            ("archive://box-ledgers/1923/07/12-harbour.txt#ps", shown, .unhandled),
            // Another port.
            ("archive://box-letters:8080/1923/07/12-harbour.txt#ps", shown, .unhandled),
            // Nothing is shown.
            ("\(shown)#ps", nil, .unhandled),
            // Not the resource scheme.
            ("https://box-letters/1923/07/12-harbour.txt#ps", "https://box-letters/1923/07/12-harbour.txt",
             .unhandled),
        ]
        for (url, document, expected) in table {
            let decision = Self.archive.decide(URL(string: url)!, isOtherNavigation: false,
                                               documentURL: document.map { URL(string: $0)! })
            #expect(decision == expected, "\(url) document=\(document ?? "nil")")
        }
    }

    @Test("Same document: rules 1-3 are unchanged")
    func sameDocumentEarlierRules() {
        let shown = URL(string: "archive://box-letters/1923/07/12-harbour.txt")!
        for other in [false, true] {
            for document in [shown, nil] as [URL?] {
                #expect(Self.archive.decide(URL(string: "CITE://box-ledgers/x#y")!, isOtherNavigation: other,
                                            documentURL: document) == .intercept(scheme: "cite"))
                #expect(Self.archive.decide(URL(string: "about:blank")!, isOtherNavigation: other,
                                            documentURL: document) == .allow)
            }
        }
        // Started by the web view: allowed whatever the documents.
        for url in ["archive://box-ledgers/other.txt", "https://example.com/", "archive://box-letters/a#b"] {
            #expect(Self.archive.decide(URL(string: url)!, isOtherNavigation: true, documentURL: nil) == .allow,
                    "\(url)")
        }
        // An intercepted scheme wins over the anchor rule.
        let intercepting = PageLinkPolicy(interceptedSchemes: ["archive"], resourceScheme: "archive",
                                          anchorRule: .sameDocument)
        #expect(intercepting.decide(URL(string: "archive://a/b#c")!, isOtherNavigation: false,
                                    documentURL: URL(string: "archive://a/b")!) == .intercept(scheme: "archive"))
    }

    @Test("Same document: the scalar form never applies the anchor rule")
    func sameDocumentScalar() {
        let decision = Self.archive.decide(scheme: "archive", isOtherNavigation: false, hasFragment: true,
                                           host: "box-letters", documentHost: "box-letters")
        #expect(decision == .unhandled)
        // Rules 1-3 still apply.
        #expect(Self.archive.decide(scheme: "Cite", isOtherNavigation: false, hasFragment: false,
                                    host: nil, documentHost: nil) == .intercept(scheme: "cite"))
        #expect(Self.archive.decide(scheme: "about", isOtherNavigation: false, hasFragment: false,
                                    host: nil, documentHost: nil) == .allow)
        #expect(Self.archive.decide(scheme: "archive", isOtherNavigation: true, hasFragment: true,
                                    host: "a", documentHost: "b") == .allow)
    }

    // MARK: the two forms of decide

    @Test("Same host: the URL form decides as the scalar form does")
    func urlFormMatchesScalarForm() {
        var urls: [URL] = Self.realAddressTable.compactMap { $0.0.flatMap(URL.init(string:)) }
        urls += Self.generatedURLs
        var documents: [URL?] = [nil]
        documents += Self.realAddressTable.compactMap { $0.2.flatMap(URL.init(string:)) }
        documents += Self.generatedURLs.prefix(40).map(Optional.some)

        var decisions: Set<String> = []
        for url in urls {
            for document in documents {
                for other in [false, true] {
                    let scalar = Self.policy.decide(
                        scheme: url.scheme, isOtherNavigation: other, hasFragment: url.fragment != nil,
                        host: url.host, documentHost: document?.host
                    )
                    let byURL = Self.policy.decide(url, isOtherNavigation: other, documentURL: document)
                    #expect(byURL == scalar, "\(url) other=\(other) document=\(document?.absoluteString ?? "nil")")
                    decisions.insert("\(scalar)")
                }
            }
        }
        #expect(decisions == ["allow", "unhandled", "intercept(scheme: \"entry\")",
                              "intercept(scheme: \"sound\")"])
    }

    // MARK: real addresses, wired the way the app wires them

    @Test("Real addresses end the way the original method ends")
    func realAddresses() {
        for (url, other, document, expected) in Self.realAddressTable {
            let s = Self.scenario(url, other: other, document: document)
            #expect(policyDecidePolicy(s) == expected, "\(s)")
            #expect(referenceDecidePolicy(s) == expected, "\(s)")
        }
    }

    @Test("Real addresses end through the page view's navigation the way the original method ends")
    @MainActor
    func realAddressesThroughNavigation() {
        for (url, other, document, expected) in Self.realAddressTable {
            let s = Self.scenario(url, other: other, document: document)
            let events = navigationDecidePolicy(url: url.map { URL(string: $0)! }, isOther: other,
                                                documentURL: document.map { URL(string: $0)! })
            #expect(events == expected, "\(s)")
            #expect(events == referenceDecidePolicy(s), "\(s)")
        }
    }

    @Test("Generated addresses end through the page view's navigation the way the original method ends")
    @MainActor
    func generatedThroughNavigation() {
        var documents: [URL?] = [nil]
        documents += Self.generatedURLs.prefix(40).map(Optional.some)
        var outcomes: Set<String> = []
        for url in Self.generatedURLs {
            for document in documents {
                for other in [false, true] {
                    let s = LinkScenario(url: LinkAddress(url), isOther: other,
                                         documentURL: document.map(LinkAddress.init))
                    let expected = referenceDecidePolicy(s)
                    #expect(navigationDecidePolicy(url: url, isOther: other, documentURL: document) == expected,
                            "\(url.absoluteString) \(s)")
                    outcomes.insert("\(expected)")
                }
            }
        }
        #expect(outcomes == [
            "\([LinkEvent.allowed])",
            "\([LinkEvent.cancelled])",
            "\([LinkEvent.handledEntryLink, .cancelled])",
            "\([LinkEvent.handledSoundLink, .cancelled])",
        ])
    }

    @Test("An address ending in # goes the same way as in the original, whatever Foundation reports")
    func emptyFragment() {
        for document in ["mdict://source-1/", "mdict://source-2/", nil] as [String?] {
            for other in [false, true] {
                let s = Self.scenario("mdict://source-1/#", other: other, document: document)
                #expect(policyDecidePolicy(s) == referenceDecidePolicy(s), "\(s)")
            }
        }
        // As plain values: an empty fragment is a fragment, a missing one is not.
        let page = LinkAddress(scheme: "mdict", fragment: nil, host: "a")
        let empty = LinkScenario(url: LinkAddress(scheme: "mdict", fragment: "", host: "a"),
                                 isOther: false, documentURL: page)
        let missing = LinkScenario(url: LinkAddress(scheme: "mdict", fragment: nil, host: "a"),
                                   isOther: false, documentURL: page)
        #expect(referenceDecidePolicy(empty) == [.allowed])
        #expect(policyDecidePolicy(empty) == [.allowed])
        #expect(referenceDecidePolicy(missing) == [.cancelled])
        #expect(policyDecidePolicy(missing) == [.cancelled])
    }

    // MARK: differential

    @Test("Differential: exhaustive over every scheme, fragment, host and navigation kind")
    func differentialExhaustive() {
        let schemes: [String?] = [
            nil, "", "entry", "ENTRY", "Entry", "sound", "SOUND", "about", "About",
            "mdict", "MDICT", "Mdict", "http", "https", "file", "entryx", "xmdict",
        ]
        let fragments: [String?] = [nil, "", "part2"]
        let hosts: [String?] = [nil, "", "a", "A", "b"]
        // What the web view shows: nothing, or an address with one of the hosts.
        var documents: [LinkAddress?] = [nil]
        for host in hosts {
            documents.append(LinkAddress(scheme: "mdict", fragment: nil, host: host))
        }

        var scenarios: [LinkScenario] = []
        for other in [false, true] {
            for document in documents {
                scenarios.append(LinkScenario(url: nil, isOther: other, documentURL: document))
                for scheme in schemes {
                    for fragment in fragments {
                        for host in hosts {
                            scenarios.append(LinkScenario(
                                url: LinkAddress(scheme: scheme, fragment: fragment, host: host),
                                isOther: other, documentURL: document
                            ))
                        }
                    }
                }
            }
        }

        var outcomes: Set<String> = []
        for s in scenarios {
            let expected = referenceDecidePolicy(s)
            #expect(policyDecidePolicy(s) == expected, "\(s)")
            outcomes.insert("\(expected)")
        }
        // 2 kinds × 6 shown addresses × (1 missing + 17 × 3 × 5 addresses)
        #expect(scenarios.count == 3072)
        #expect(outcomes.count == 4)
    }

    @Test("Differential: generated inputs match the original, event for event")
    func differentialGenerated() {
        var rng = LinkLCG(state: 0x5EED_11A2_C0DE_0042)
        let words = ["entry", "sound", "about", "mdict", "mdict", "mdict", "http", "https",
                     "file", "entries", "sounds", "abouts", "mdicts", "x"]
        let fragments: [String?] = [nil, nil, "", "part2", "a b", "#"]
        let hosts: [String?] = [nil, "", "source-1", "source-1", "Source-1", "source-2", "example.com"]
        var outcomes: Set<String> = []

        for _ in 0..<2000 {
            var url: LinkAddress?
            if rng.next() % 20 != 0 {
                var scheme: String?
                switch rng.next() % 12 {
                case 0: scheme = nil
                case 1: scheme = ""
                default: scheme = rng.mixedCase(rng.pick(words))
                }
                url = LinkAddress(scheme: scheme, fragment: rng.pick(fragments), host: rng.pick(hosts))
            }
            var document: LinkAddress?
            if rng.next() % 6 != 0 {
                document = LinkAddress(scheme: rng.pick(["mdict", "about"]), fragment: rng.pick(fragments),
                                       host: rng.pick(hosts))
            }
            let s = LinkScenario(url: url, isOther: rng.bool(), documentURL: document)

            let expected = referenceDecidePolicy(s)
            #expect(policyDecidePolicy(s) == expected, "\(s)")
            outcomes.insert("\(expected)")
        }

        // The generator reached every way the original can end.
        #expect(outcomes == [
            "\([LinkEvent.allowed])",
            "\([LinkEvent.cancelled])",
            "\([LinkEvent.handledEntryLink, .cancelled])",
            "\([LinkEvent.handledSoundLink, .cancelled])",
        ])
    }
}
