#if os(iOS)
import Foundation
import Testing
import UIKit
import WebKit
import PadReaderCore
@testable import PadReaderUI

/// Pins the page view: its configuration defaults, the header controls each
/// feature adds, the open-count row, the enhance button's visibility, reuse,
/// how a navigation is decided and routed, the markup of each load, the
/// overlays, and the jump-search action on iOS 26.
@MainActor
@Suite
struct PageViewTests {

    // MARK: - Helpers

    /// A setting the enhance-control closure reads each time.
    private final class Setting {
        var isOn = false
    }

    private static let everyHeaderFeature: PageView.Features = [
        .bookmark, .enhanceDarkMode, .findInPage, .newWindowButton, .closeButton,
    ]

    private func makeView(
        features: PageView.Features,
        routing: (any PageLinkRouting)? = nil,
        showsEnhanceControl: @escaping @MainActor () -> Bool = { true }
    ) -> PageView {
        PageView(configuration: FakeReferenceDomain.pageViewConfiguration(
            features: features, routing: routing, showsEnhanceControl: showsEnhanceControl
        ))
    }

    /// Every view below `view`, depth first, in subview order.
    private func descendants(of view: UIView) -> [UIView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    /// The SF Symbol name in an image's description, as in
    /// `symbol(system: bookmark)`.
    private func symbolName(_ image: UIImage?) -> String? {
        guard let text = image?.description,
              let start = text.range(of: "system: "),
              let end = text[start.upperBound...].firstIndex(of: ")") else { return nil }
        return String(text[start.upperBound..<end])
    }

    /// The header's buttons with the symbols they show, leading to trailing.
    private func headerSymbols(_ view: PageView) -> [String] {
        descendants(of: view.headerView)
            .compactMap { $0 as? UIButton }
            .compactMap { symbolName($0.configuration?.image) }
    }

    private func headerButton(_ view: PageView, symbol: String) throws -> UIButton {
        try #require(descendants(of: view.headerView)
            .compactMap { $0 as? UIButton }
            .first { symbolName($0.configuration?.image) == symbol })
    }

    /// The open-count label: the one label in an italic 11 pt font.
    private func openCountLabel(_ view: PageView) -> UILabel? {
        descendants(of: view)
            .compactMap { $0 as? UILabel }
            .first { $0.font == .italicSystemFont(ofSize: 11) }
    }

    private func placeholders(_ view: PageView) -> [PagePlaceholderView] {
        descendants(of: view).compactMap { $0 as? PagePlaceholderView }
    }

    private func texts(_ view: UIView) -> [String] {
        descendants(of: view).compactMap { ($0 as? UILabel)?.text }
    }

    /// Puts `view` in a window with the given appearance.
    private func host(_ view: PageView, style: UIUserInterfaceStyle) -> UIWindow {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 600))
        window.overrideUserInterfaceStyle = style
        view.frame = window.bounds
        window.addSubview(view)
        window.isHidden = false
        return window
    }

    /// Waits until the web view shows an address and has stopped loading.
    private func waitForLoad(_ webView: WKWebView) async throws {
        for _ in 0..<200 {
            if webView.url != nil, !webView.isLoading { return }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        Issue.record("The web view did not finish loading")
    }

    // MARK: - Configuration

    @Test("A configuration with only the required parts has the documented defaults")
    func configurationDefaults() {
        let config = PageView.Configuration(
            features: [],
            webViewConfiguration: WKWebViewConfiguration(),
            linkPolicy: FakeReferenceDomain.archivePolicy
        )
        #expect(config.features == [])
        #expect(config.linkPolicy.resourceScheme == "archive")
        #expect(config.linkRouting == nil)
        #expect(config.strings.jumpSearch == "Jump Search")
        #expect(config.strings.openCount(3) == "Opened 3 times")
        #expect(config.strings.loadingTitle("P") == "Loading \u{201C}P\u{201D}\u{2026}")
        #expect(config.strings.loadingMessage("B") == "The page appears once \u{201C}B\u{201D} finishes loading.")
        #expect(config.strings.enhanceSlider.title == EnhanceSliderStrings.english.title)
        #expect(config.domIDs == .standard)
        #expect(config.markup == .fragment)
        #expect(config.colorPreservingSelectors == [])
        #expect(config.showsEnhanceControl())
        #expect(config.openCountColor(15) == .systemRed)
        #expect(config.openCountColor(10) == .systemOrange)
        #expect(config.openCountColor(6) == .systemBrown)
        #expect(config.openCountColor(3) == .secondaryLabel)
        #expect(config.openCountColor(2) == .tertiaryLabel)
        #expect(config.openCountColor(0) == .tertiaryLabel)
        #expect(config.headerHeight == 64)
        #expect(config.cornerRadius == 0)
        #expect(config.backgroundColor == .secondarySystemGroupedBackground)
        #expect(config.headerBackgroundColor == .tertiarySystemFill)
        #expect(config.titleFont == .systemFont(ofSize: 17, weight: .semibold))
        #expect(config.subtitleFont == .systemFont(ofSize: 11))
    }

    // MARK: - Header

    @Test("Each header feature adds its button, in header order")
    func headerButtons() {
        let view = makeView(features: Self.everyHeaderFeature)
        #expect(headerSymbols(view) == [
            "bookmark", "moon.stars", "magnifyingglass", "rectangle.badge.plus", "xmark.circle.fill",
        ])
        #expect(headerSymbols(makeView(features: [.bookmark])) == ["bookmark"])
        #expect(headerSymbols(makeView(features: [.closeButton])) == ["xmark.circle.fill"])
    }

    @Test("Without features the header has no buttons")
    func noHeaderButtons() {
        #expect(headerSymbols(makeView(features: [])).isEmpty)
        #expect(descendants(of: makeView(features: []).headerView).compactMap { $0 as? UIButton }.isEmpty)
    }

    @Test("configure sets the title, the source title, the source and the bookmark")
    func configure() throws {
        let paper = FakeReferenceDomain.letters.papers[0]
        let view = makeView(features: [.bookmark])
        view.configure(title: paper.title, sourceTitle: FakeReferenceDomain.letters.title,
                       sourceID: FakeReferenceDomain.letters.id, isBookmarked: true)
        #expect(view.titleLabel.text == paper.title)
        #expect(view.subtitleLabel.text == FakeReferenceDomain.letters.title)
        #expect(view.currentSourceID == FakeReferenceDomain.letters.id)
        #expect(view.isBookmarked)
        #expect(headerSymbols(view) == ["bookmark.fill"])

        view.setBookmarked(false)
        #expect(!view.isBookmarked)
        #expect(headerSymbols(view) == ["bookmark"])
    }

    // MARK: - Open count

    @Test("setOpenCount shows the row with the injected text and colour; nil hides it")
    func openCount() throws {
        let view = makeView(features: [.openCount])
        let label = try #require(openCountLabel(view))
        let row = try #require(label.superview)
        #expect(label.isHidden && row.isHidden)

        view.setOpenCount(5)
        #expect(label.text == "Read 5 times")
        #expect(label.textColor == .secondaryLabel)
        #expect(!label.isHidden && !row.isHidden)

        view.setOpenCount(15)
        #expect(label.text == "Read 15 times")
        #expect(label.textColor == .systemRed)

        view.setOpenCount(nil)
        #expect(label.isHidden && row.isHidden)
    }

    @Test("Without the open-count feature there is no row to show")
    func openCountWithoutFeature() {
        let view = makeView(features: Self.everyHeaderFeature)
        view.setOpenCount(5)
        #expect(openCountLabel(view) == nil)
        #expect(!texts(view).contains("Read 5 times"))
    }

    // MARK: - Enhance button

    @Test("The enhance button shows only in dark appearance, outside the grid, while allowed")
    func enhanceButtonVisibility() throws {
        let dark = makeView(features: [.enhanceDarkMode])
        let darkWindow = host(dark, style: .dark)
        try #require(dark.traitCollection.userInterfaceStyle == .dark)
        dark.setDarkModeEnhance(strength: .standard)
        dark.updateEnhanceDarkModeButtonVisibility()
        let darkButton = try headerButton(dark, symbol: "moon.stars.fill")
        #expect(!darkButton.isHidden)

        dark.setGridLayout(true)
        #expect(darkButton.isHidden)
        dark.setGridLayout(false)
        #expect(!darkButton.isHidden)

        let light = makeView(features: [.enhanceDarkMode])
        let lightWindow = host(light, style: .light)
        try #require(light.traitCollection.userInterfaceStyle == .light)
        light.setDarkModeEnhance(strength: .standard)
        light.updateEnhanceDarkModeButtonVisibility()
        #expect(try headerButton(light, symbol: "moon.stars.fill").isHidden)

        let setting = Setting()
        let disallowed = makeView(features: [.enhanceDarkMode], showsEnhanceControl: { setting.isOn })
        let disallowedWindow = host(disallowed, style: .dark)
        try #require(disallowed.traitCollection.userInterfaceStyle == .dark)
        disallowed.setDarkModeEnhance(strength: nil)
        disallowed.updateEnhanceDarkModeButtonVisibility()
        let disallowedButton = try headerButton(disallowed, symbol: "moon.stars")
        #expect(disallowedButton.isHidden)
        setting.isOn = true
        disallowed.updateEnhanceDarkModeButtonVisibility()
        #expect(!disallowedButton.isHidden)

        _ = (darkWindow, lightWindow, disallowedWindow)
    }

    // MARK: - Reuse

    @Test("prepareForReuse clears every callback, the open-count row and the source")
    func prepareForReuse() throws {
        let view = makeView(features: [.openCount, .bookmark])
        view.onOpenEntry = { _, _ in }
        view.onInterceptedLink = { _, _ in }
        view.onBookmarkTapped = { _ in }
        view.onFindTapped = {}
        view.onNewWindowTapped = {}
        view.onCloseTapped = {}
        view.onEnhanceDarkModeStrengthChanged = { _ in }
        view.onDragItemRequested = { nil }
        view.onJumpSearch = { _ in }
        view.configure(title: "t", sourceTitle: "s", sourceID: "box-letters", isBookmarked: true)
        view.setOpenCount(4)

        view.prepareForReuse()

        #expect(view.onOpenEntry == nil)
        #expect(view.onInterceptedLink == nil)
        #expect(view.onBookmarkTapped == nil)
        #expect(view.onFindTapped == nil)
        #expect(view.onNewWindowTapped == nil)
        #expect(view.onCloseTapped == nil)
        #expect(view.onEnhanceDarkModeStrengthChanged == nil)
        #expect(view.onDragItemRequested == nil)
        #expect(view.onJumpSearch == nil)
        let label = try #require(openCountLabel(view))
        #expect(label.isHidden && label.superview?.isHidden == true)
        #expect(view.currentSourceID == "")
        #expect(!view.isBookmarked)
    }

    // MARK: - Navigation

    @Test("A route to open an entry calls onOpenEntry and cancels the navigation")
    func openEntryRoute() throws {
        let router = RecordingPageRouter(answer: .openEntry(key: "1931/01/02-reply.txt", fragment: "p2"))
        let view = makeView(features: [], routing: router)
        var events: [String] = []
        view.onOpenEntry = { key, fragment in events.append("open \(key) \(fragment ?? "-")") }
        view.onInterceptedLink = { _, _ in events.append("notify") }

        let url = try #require(URL(string: "archive://box-letters/1931/01/02-reply.txt#p2"))
        #expect(view.navigationPolicy(for: url, isOtherNavigation: false) == .cancel)
        #expect(events == ["open 1931/01/02-reply.txt p2"])
        #expect(router.calls.map(\.link) == [.unhandled])
    }

    @Test("A route to notify calls onInterceptedLink with the scheme and cancels")
    func notifyRoute() throws {
        let router = RecordingPageRouter(answer: .notify)
        let view = makeView(features: [], routing: router)
        var notified: [String] = []
        view.onOpenEntry = { _, _ in notified.append("open") }
        view.onInterceptedLink = { url, scheme in notified.append("\(scheme) \(url.absoluteString)") }

        let url = try #require(URL(string: "CITE://box-letters/note-4"))
        #expect(view.navigationPolicy(for: url, isOtherNavigation: false) == .cancel)
        #expect(notified == ["cite CITE://box-letters/note-4"])
        #expect(router.calls.map(\.link) == [.intercepted(scheme: "cite")])
    }

    @Test("A cancel route ends the navigation without a callback")
    func cancelRoute() throws {
        let router = RecordingPageRouter(answer: .cancel)
        let view = makeView(features: [], routing: router)
        var called = false
        view.onOpenEntry = { _, _ in called = true }
        view.onInterceptedLink = { _, _ in called = true }
        let url = try #require(URL(string: "https://example.com/"))
        #expect(view.navigationPolicy(for: url, isOtherNavigation: false) == .cancel)
        #expect(!called)
        #expect(router.calls.count == 1)
    }

    @Test("about:blank and a navigation without an address are allowed without the router")
    func allowedNavigations() throws {
        let router = RecordingPageRouter(answer: .notify)
        let view = makeView(features: [], routing: router)
        #expect(view.navigationPolicy(for: try #require(URL(string: "about:blank")), isOtherNavigation: false) == .allow)
        #expect(view.navigationPolicy(for: nil, isOtherNavigation: false) == .allow)
        #expect(router.calls.isEmpty)
    }

    @Test("Without a router every link the policy does not allow is cancelled")
    func noRouter() throws {
        let view = makeView(features: [], routing: nil)
        var called = false
        view.onOpenEntry = { _, _ in called = true }
        view.onInterceptedLink = { _, _ in called = true }
        #expect(view.linkRouting == nil)
        #expect(view.navigationPolicy(for: try #require(URL(string: "cite://box-letters/note-4")),
                                      isOtherNavigation: false) == .cancel)
        #expect(view.navigationPolicy(for: try #require(URL(string: "https://example.com/")),
                                      isOtherNavigation: false) == .cancel)
        #expect(!called)
    }

    @Test("The router's context carries the source, or nil without one")
    func contextSource() throws {
        let router = RecordingPageRouter()
        let view = makeView(features: [], routing: router)
        let url = try #require(URL(string: "cite://box-letters/note-4"))

        _ = view.navigationPolicy(for: url, isOtherNavigation: false)
        view.configure(title: "t", sourceTitle: "s", sourceID: "box-letters", isBookmarked: false)
        _ = view.navigationPolicy(for: url, isOtherNavigation: false)

        #expect(router.calls.map(\.context) == [
            PageLinkContext(sourceID: nil, documentURL: nil),
            PageLinkContext(sourceID: "box-letters", documentURL: nil),
        ])
    }

    @Test("The router's context and the anchor rule see the address the web view shows")
    func contextDocument() async throws {
        let router = RecordingPageRouter(answer: .openEntry(key: "k", fragment: nil))
        let view = makeView(features: [], routing: router)
        let document = try #require(URL(string: "archive://box-letters/1923/07/12-harbour.txt"))
        view.loadHTMLContent("<p>From the Harbour Office</p>", baseURL: document)
        try await waitForLoad(view.webView)
        let shown = try #require(view.webView.url)
        router.reset()

        // A fragment link to the paper being shown is a jump within it.
        let jump = try #require(URL(string: "archive://box-letters/1923/07/12-harbour.txt#ps"))
        #expect(view.navigationPolicy(for: jump, isOtherNavigation: false) == .allow)
        #expect(router.calls.isEmpty)

        // A fragment link to another paper of the box reaches the router.
        let other = try #require(URL(string: "archive://box-letters/1931/01/02-reply.txt#p2"))
        #expect(view.navigationPolicy(for: other, isOtherNavigation: false) == .cancel)
        #expect(router.calls == [
            RecordingPageRouter.Call(url: other, link: .unhandled,
                                     context: PageLinkContext(sourceID: nil, documentURL: shown)),
        ])
    }

    @Test("The web view reports to the view's navigation delegate, which applies the zoom after a load")
    func navigationDelegateWired() async throws {
        let view = makeView(features: [])
        let delegate = try #require(view.webView.navigationDelegate)
        #expect(!(delegate is PageView))
        view.setZoomLevel(150)
        view.loadHTMLContent("<p>a</p>")
        try await waitForLoad(view.webView)
        var fontSize: String?
        for _ in 0..<100 {
            fontSize = try await view.webView.evaluateJavaScript("document.body.style.fontSize") as? String
            if fontSize == "150%" { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        #expect(fontSize == "150%")
    }

    // MARK: - Markup

    @Test("Each load records its markup, or the configuration's without one")
    func markupPerLoad() {
        let view = makeView(features: [])
        #expect(view.currentMarkup == .fragment)
        view.loadHTMLContent("<main>a</main>", markup: .document(rootSelector: "main"))
        #expect(view.currentMarkup == .document(rootSelector: "main"))
        view.loadHTMLContent("<p>b</p>")
        #expect(view.currentMarkup == .fragment)

        var config = FakeReferenceDomain.pageViewConfiguration(features: [], routing: nil)
        config.markup = .document(rootSelector: "")
        let documentView = PageView(configuration: config)
        #expect(documentView.currentMarkup == .document(rootSelector: ""))
        documentView.loadHTMLContent("<p>c</p>")
        #expect(documentView.currentMarkup == .document(rootSelector: ""))
    }

    // MARK: - Overlays

    @Test("The pending overlay shows the injected loading text, only with its feature")
    func pendingOverlay() throws {
        let view = makeView(features: [.pendingOverlay])
        view.showPendingOverlay(title: "From the Harbour Office", sourceTitle: "Letters")
        let overlay = try #require(placeholders(view).first)
        #expect(placeholders(view).count == 1)
        #expect(texts(overlay) == ["Fetching paper From the Harbour Office", "Waiting for box Letters"])

        // A second call keeps the overlay already shown.
        view.showPendingOverlay(title: "Other", sourceTitle: "Other")
        #expect(placeholders(view) == [overlay])

        let without = makeView(features: [])
        without.showPendingOverlay(title: "t", sourceTitle: "s")
        without.showStatusOverlay(symbol: "questionmark.folder", title: "Missing", message: "Gone")
        #expect(placeholders(without).isEmpty)
    }

    @Test("A status overlay replaces the pending one, and removal clears it")
    func statusOverlay() throws {
        let view = makeView(features: [.pendingOverlay])
        view.showPendingOverlay(title: "t", sourceTitle: "s")
        view.showStatusOverlay(symbol: "questionmark.folder", title: "Missing", message: "The paper is gone")
        let overlay = try #require(placeholders(view).first)
        #expect(placeholders(view).count == 1)
        #expect(texts(overlay) == ["Missing", "The paper is gone"])

        view.removePendingOverlay()
        #expect(placeholders(view).isEmpty)
    }

    // MARK: - Jump search

    @Test("On iOS 26 the jump-search action is left to the edit menu")
    func jumpSearchOnIOS26() throws {
        guard #available(iOS 26, *) else { return }
        let view = makeView(features: [.jumpSearch])
        view.onJumpSearch = { _ in }
        #expect(!view.canPerformAction(#selector(PageView.jumpSearchAction(_:)), withSender: nil))
    }
}
#endif
