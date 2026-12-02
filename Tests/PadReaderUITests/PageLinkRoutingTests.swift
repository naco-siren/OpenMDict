import Testing
import Foundation
@testable import PadReaderUI

/// A router that records every call and answers with a fixed route.
@MainActor
private final class SpyRouting: PageLinkRouting {
    struct Call: Equatable {
        var url: URL
        var link: RoutedLink
        var context: PageLinkContext
    }

    var calls: [Call] = []
    var answer: PageLinkRoute

    init(answer: PageLinkRoute = .cancel) {
        self.answer = answer
    }

    func route(_ url: URL, link: RoutedLink, context: PageLinkContext) -> PageLinkRoute {
        calls.append(Call(url: url, link: link, context: context))
        return answer
    }
}

@MainActor
@Suite
struct PageLinkRoutingTests {

    private static let policy = PageLinkPolicy(interceptedSchemes: ["cite", "play"], resourceScheme: "reader")
    private static let shown = URL(string: "reader://source-1/")!
    private static let context = PageLinkContext(sourceID: "source-1", documentURL: shown)

    private func outcome(
        _ address: String?,
        other: Bool = false,
        document: URL? = Self.shown,
        policy: PageLinkPolicy = Self.policy,
        routing: (any PageLinkRouting)?,
        context: PageLinkContext = Self.context
    ) -> PageNavigation.Outcome {
        PageNavigation.outcome(
            for: address.map { URL(string: $0)! }, isOtherNavigation: other, documentURL: document,
            policy: policy, routing: routing, context: context
        )
    }

    // MARK: what reaches the router

    @Test("A navigation without an address is allowed and never routed")
    func missingAddress() {
        let spy = SpyRouting(answer: .notify)
        #expect(outcome(nil, routing: spy) == .allow)
        #expect(outcome(nil, other: true, document: nil, routing: spy) == .allow)
        #expect(spy.calls.isEmpty)
    }

    @Test("Navigations the policy allows never reach the router")
    func allowedNavigations() {
        let spy = SpyRouting(answer: .openEntry(key: "k", fragment: nil))
        // about:
        #expect(outcome("about:blank", routing: spy) == .allow)
        // Loads the web view starts by itself.
        #expect(outcome("reader://source-1/", other: true, routing: spy) == .allow)
        #expect(outcome("https://example.com/frame", other: true, routing: spy) == .allow)
        // A jump to an anchor inside the page being shown.
        #expect(outcome("reader://source-1/#part2", routing: spy) == .allow)
        #expect(spy.calls.isEmpty)
    }

    @Test("An intercepted link reaches the router with its scheme in lowercase and the given context")
    func interceptedLink() {
        let spy = SpyRouting()
        #expect(outcome("CITE://source-2/note-4", routing: spy) == .cancel)
        #expect(outcome("Play://clip.mp3", other: true, document: nil, routing: spy,
                        context: PageLinkContext()) == .cancel)
        #expect(spy.calls == [
            SpyRouting.Call(url: URL(string: "CITE://source-2/note-4")!, link: .intercepted(scheme: "cite"),
                            context: Self.context),
            SpyRouting.Call(url: URL(string: "Play://clip.mp3")!, link: .intercepted(scheme: "play"),
                            context: PageLinkContext()),
        ])
    }

    @Test("An unhandled link reaches the router as unhandled with the given context")
    func unhandledLink() {
        let spy = SpyRouting()
        let context = PageLinkContext(sourceID: nil, documentURL: URL(string: "reader://other/")!)
        #expect(outcome("https://example.com/", routing: spy, context: context) == .cancel)
        #expect(outcome("reader://source-2/#part2", routing: spy, context: context) == .cancel)
        #expect(spy.calls == [
            SpyRouting.Call(url: URL(string: "https://example.com/")!, link: .unhandled, context: context),
            SpyRouting.Call(url: URL(string: "reader://source-2/#part2")!, link: .unhandled, context: context),
        ])
    }

    // MARK: routes to outcomes

    @Test("An entry route opens the entry")
    func openEntryRoute() {
        let spy = SpyRouting(answer: .openEntry(key: "a/b.txt", fragment: "p2"))
        #expect(outcome("cite://x", routing: spy) == .openEntry(key: "a/b.txt", fragment: "p2"))
        spy.answer = .openEntry(key: "", fragment: nil)
        #expect(outcome("https://example.com/", routing: spy) == .openEntry(key: "", fragment: nil))
    }

    @Test("A notify route carries the address and the intercepted scheme")
    func notifyIntercepted() {
        let spy = SpyRouting(answer: .notify)
        let url = URL(string: "PLAY://clip.mp3")!
        #expect(outcome(url.absoluteString, routing: spy) == .notify(url: url, scheme: "play"))
    }

    @Test("A notify route for an unhandled link carries the address's scheme in lowercase, or none")
    func notifyUnhandled() {
        let spy = SpyRouting(answer: .notify)
        let web = URL(string: "HTTPS://example.com/")!
        #expect(outcome(web.absoluteString, routing: spy) == .notify(url: web, scheme: "https"))
        let relative = URL(string: "#part2")!
        #expect(outcome(relative.absoluteString, routing: spy) == .notify(url: relative, scheme: ""))
    }

    @Test("A cancel route cancels")
    func cancelRoute() {
        let spy = SpyRouting(answer: .cancel)
        #expect(outcome("cite://x", routing: spy) == .cancel)
        #expect(outcome("https://example.com/", routing: spy) == .cancel)
        #expect(spy.calls.count == 2)
    }

    @Test("Without a router every link the policy does not allow is cancelled")
    func noRouter() {
        #expect(outcome("cite://x", routing: nil) == .cancel)
        #expect(outcome("https://example.com/", routing: nil) == .cancel)
        #expect(outcome("about:blank", routing: nil) == .allow)
        #expect(outcome("reader://source-1/#part2", routing: nil) == .allow)
    }

    // MARK: a second domain

    private static let harbour = URL(string: "archive://box-letters/1923/07/12-harbour.txt")!

    private func archiveOutcome(_ address: String, document: URL? = Self.harbour) -> PageNavigation.Outcome {
        PageNavigation.outcome(
            for: URL(string: address)!, isOtherNavigation: false, documentURL: document,
            policy: FakeReferenceDomain.archivePolicy, routing: FakeArchiveRouting(),
            context: PageLinkContext(sourceID: FakeReferenceDomain.letters.id, documentURL: document)
        )
    }

    @Test("Archive: a fragment link within the paper being shown is a jump in the page")
    func archiveJumpInPage() {
        #expect(archiveOutcome("archive://box-letters/1923/07/12-harbour.txt#ps") == .allow)
    }

    @Test("Archive: a fragment link to another paper of the box opens it by its path")
    func archiveOtherPaper() {
        let reply = FakeReferenceDomain.letters.papers[2]
        let outcome = archiveOutcome("archive://box-letters/1931/01/02-reply.txt#p2")
        #expect(outcome == .openEntry(key: "1931/01/02-reply.txt", fragment: "p2"))
        #expect(outcome == .openEntry(key: reply.key, fragment: reply.fragment))
        #expect(outcome != .openEntry(key: reply.title, fragment: reply.fragment))
    }

    @Test("Archive: a link into another box is refused")
    func archiveOtherBox() {
        #expect(archiveOutcome("archive://box-ledgers/ledger-b/folio-117.txt#x") == .cancel)
    }

    @Test("Archive: a citation goes to the app")
    func archiveCitation() {
        let url = URL(string: "cite://box-ledgers/ledger-a/folio-003.txt")!
        #expect(archiveOutcome(url.absoluteString) == .notify(url: url, scheme: "cite"))
    }
}
