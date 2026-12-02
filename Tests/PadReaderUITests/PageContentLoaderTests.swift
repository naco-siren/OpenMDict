#if os(iOS)
import Foundation
import Testing
import UIKit
import WebKit
import PadReaderCore
@testable import PadReaderUI

/// Pins the content loader: the document each state of a page renders and
/// the address it is shown under, the overlay over it, and what the
/// environment is asked for.
@MainActor
@Suite
struct PageContentLoaderTests {

    // MARK: - Helpers

    private static let box = FakeReferenceDomain.letters
    private static let paper = FakeReferenceDomain.letters.papers[2]

    private static let light = UITraitCollection(userInterfaceStyle: .light)
    private static let dark = UITraitCollection(userInterfaceStyle: .dark)

    private static let loadingTexts = ["Fetching paper A Reply in Winter", "Waiting for box Letters, 1920–1931"]

    private func makePage(_ content: PageContent, resolvedFrom: String? = nil) -> PageItem {
        FakeReferenceDomain.page(Self.paper, in: Self.box, content: content, resolvedFrom: resolvedFrom)
    }

    private func makeView(features: PageView.Features = [.pendingOverlay]) -> PageView {
        PageView(configuration: FakeReferenceDomain.pageViewConfiguration(features: features, routing: nil))
    }

    private func load(_ page: PageItem, into view: PageView, environment: FakePageEnvironment,
                      traitCollection: UITraitCollection = light) {
        PageContentLoader.load(page, into: view, traitCollection: traitCollection, environment: environment)
    }

    private func shownAddress(_ view: PageView) async throws -> String? {
        try await PageInspection.waitForLoad(view.webView)
        return view.webView.url?.absoluteString
    }

    // MARK: - Pending

    @Test("A pending page shows the pending document under the loading overlay, titled with the title")
    func pending() async throws {
        let view = makeView()
        let environment = FakePageEnvironment()
        let page = makePage(.pending)
        load(page, into: view, environment: environment)

        #expect(environment.renders == [.pending(id: page.id, style: .light)])
        let overlays = PageInspection.placeholders(view)
        #expect(overlays.count == 1)
        let overlay = try #require(overlays.first)
        #expect(PageInspection.texts(overlay) == Self.loadingTexts)
        #expect(try await shownAddress(view) == "about:blank")
        #expect(environment.baseURLRequests.isEmpty)
        #expect(environment.statusRequests.isEmpty)
    }

    @Test("A page that waits again replaces a status overlay with the loading one")
    func pendingOverStatus() throws {
        let view = makeView()
        let environment = FakePageEnvironment()
        load(makePage(.unavailable), into: view, environment: environment)
        load(makePage(.pending), into: view, environment: environment)

        let overlays = PageInspection.placeholders(view)
        #expect(overlays.count == 1)
        let overlay = try #require(overlays.first)
        #expect(PageInspection.texts(overlay) == Self.loadingTexts)
    }

    // MARK: - Loaded

    @Test("Loaded content is rendered by the environment and shown under its address")
    func loaded() async throws {
        let view = makeView()
        let environment = FakePageEnvironment()
        let page = makePage(.loaded(html: "Dear sir", css: nil))
        view.showPendingOverlay(title: "t", sourceTitle: "s")
        load(page, into: view, environment: environment)

        #expect(PageInspection.placeholders(view).isEmpty)
        #expect(environment.renders == [.loaded(id: page.id, html: "Dear sir", css: nil, style: .light)])
        #expect(environment.baseURLRequests == [page.id])
        #expect(environment.statusRequests.isEmpty)
        #expect(try await shownAddress(view) == "archive://box-letters/1931/01/02-reply.txt")
        let body = try await view.webView.evaluateJavaScript("document.querySelector('main').innerHTML") as? String
        #expect(body == "Dear sir")
    }

    @Test("The page's own style sheet reaches the environment")
    func loadedWithStyleSheet() {
        let view = makeView()
        let environment = FakePageEnvironment()
        let page = makePage(.loaded(html: "Dear sir", css: "p { margin: 0 }"))
        load(page, into: view, environment: environment)

        #expect(environment.renders == [
            .loaded(id: page.id, html: "Dear sir", css: "p { margin: 0 }", style: .light),
        ])
    }

    // MARK: - Not found

    @Test("A page with no entry under its key shows the not-found document without an overlay")
    func notFound() async throws {
        let view = makeView()
        let environment = FakePageEnvironment()
        let page = makePage(.notFound)
        view.showPendingOverlay(title: "t", sourceTitle: "s")
        load(page, into: view, environment: environment)

        #expect(PageInspection.placeholders(view).isEmpty)
        #expect(environment.renders == [.notFound(id: page.id, style: .light)])
        #expect(environment.baseURLRequests.isEmpty)
        #expect(try await shownAddress(view) == "about:blank")
    }

    // MARK: - Status

    @Test("A missing or broken source shows the pending document under the environment's status overlay",
          arguments: [
              (PageContent.unavailable, "archivebox", "Letters, 1920–1931 is not on the shelf"),
              (PageContent.loadFailed, "exclamationmark.triangle", "Letters, 1920–1931 could not be opened"),
          ])
    func status(content: PageContent, symbol: String, message: String) async throws {
        let view = makeView()
        let environment = FakePageEnvironment()
        let page = makePage(content)
        view.showPendingOverlay(title: "t", sourceTitle: "s")
        load(page, into: view, environment: environment)

        #expect(environment.renders == [.pending(id: page.id, style: .light)])
        #expect(environment.statusRequests == [page.id])
        #expect(environment.baseURLRequests.isEmpty)
        let overlays = PageInspection.placeholders(view)
        #expect(overlays.count == 1)
        let overlay = try #require(overlays.first)
        #expect(PageInspection.texts(overlay) == ["A Reply in Winter", message])
        let image = try #require(PageInspection.descendants(of: overlay).compactMap { $0 as? UIImageView }.first)
        #expect(image.image?.description.contains(symbol) == true)
        #expect(try await shownAddress(view) == "about:blank")
    }

    // MARK: - Titles

    @Test("A page without a title names its key in both overlays")
    func untitled() throws {
        var page = makePage(.pending)
        page.title = nil
        let environment = FakePageEnvironment()

        let pendingView = makeView()
        load(page, into: pendingView, environment: environment)
        let loading = try #require(PageInspection.placeholders(pendingView).first)
        #expect(PageInspection.texts(loading).first == "Fetching paper 1931/01/02-reply.txt")

        page.content = .unavailable
        let statusView = makeView()
        load(page, into: statusView, environment: environment)
        let status = try #require(PageInspection.placeholders(statusView).first)
        #expect(PageInspection.texts(status).first == "1931/01/02-reply.txt")
    }

    @Test("A page found under another key names its title in both overlays, without the key asked for")
    func resolved() throws {
        let environment = FakePageEnvironment()

        let pendingView = makeView()
        load(makePage(.pending, resolvedFrom: "1931-reply"), into: pendingView, environment: environment)
        let loading = try #require(PageInspection.placeholders(pendingView).first)
        #expect(PageInspection.texts(loading) == Self.loadingTexts)

        let statusView = makeView()
        load(makePage(.loadFailed, resolvedFrom: "1931-reply"), into: statusView, environment: environment)
        let status = try #require(PageInspection.placeholders(statusView).first)
        #expect(PageInspection.texts(status).first == "A Reply in Winter")
        #expect(PageContentLoader.overlayTitle(of: makePage(.pending, resolvedFrom: "1931-reply")) == "A Reply in Winter")
    }

    // MARK: - Appearance

    @Test("The environment renders for the trait collection it is given")
    func darkAppearance() {
        let environment = FakePageEnvironment()
        let pending = makePage(.pending)
        let loaded = makePage(.loaded(html: "Dear sir", css: nil))
        let notFound = makePage(.notFound)
        load(pending, into: makeView(), environment: environment, traitCollection: Self.dark)
        load(loaded, into: makeView(), environment: environment, traitCollection: Self.dark)
        load(notFound, into: makeView(), environment: environment, traitCollection: Self.dark)
        load(makePage(.unavailable), into: makeView(), environment: environment, traitCollection: Self.dark)

        #expect(environment.renders == [
            .pending(id: pending.id, style: .dark),
            .loaded(id: loaded.id, html: "Dear sir", css: nil, style: .dark),
            .notFound(id: notFound.id, style: .dark),
            .pending(id: pending.id, style: .dark),
        ])
    }

    // MARK: - Without overlays

    @Test("Without the overlay feature every document is still rendered and loaded",
          arguments: [
              PageContent.pending, .loaded(html: "Dear sir", css: nil), .notFound, .unavailable, .loadFailed,
          ])
    func withoutOverlays(content: PageContent) async throws {
        let view = makeView(features: [])
        let environment = FakePageEnvironment()
        let page = makePage(content)
        load(page, into: view, environment: environment)

        #expect(PageInspection.placeholders(view).isEmpty)
        #expect(environment.renders.count == 1)
        let expected = content == .loaded(html: "Dear sir", css: nil)
            ? "archive://box-letters/1931/01/02-reply.txt"
            : "about:blank"
        #expect(try await shownAddress(view) == expected)
    }
}
#endif
