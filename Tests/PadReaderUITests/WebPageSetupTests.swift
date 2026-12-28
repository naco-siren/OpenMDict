import Testing
import Foundation
import WebKit
@testable import PadReaderUI

// MARK: - Oracles

/// Faithful transcription of the app's shared web view configuration
/// (`d8d0e9f:Apps/iOS/OpenMDict-iOS/OpenMDict-iOS/Screens/Detail/ArticleCell.swift`
/// lines 39-44 and `d8d0e9f:Apps/iOS/OpenMDict-iOS/OpenMDict-iOS/Screens/Detail/CompactArticleCell.swift`
/// lines 34-39, which are identical), with the app's handler singleton and scheme
/// constant passed in. `dataDetectorTypes` does not exist on macOS, where
/// this package is also tested, so that line is compiled for iOS only.
@MainActor
private func referenceSharedConfiguration(
    handler: any WKURLSchemeHandler, scheme: String
) -> WKWebViewConfiguration {
    let config = WKWebViewConfiguration()                               // 40 / 35
    #if os(iOS)
    config.dataDetectorTypes = []                                       // 41 / 36
    #endif
    config.setURLSchemeHandler(handler, forURLScheme: scheme)           // 42 / 37
    return config                                                       // 43 / 38
}

/// The arguments of one `load(_:mimeType:characterEncodingName:baseURL:)`.
private struct SetupLoadCall: Equatable {
    var data: Data
    var mimeType: String
    var characterEncodingName: String
    var baseURL: URL
}

/// Faithful transcription of the app's HTML load
/// (`d8d0e9f:Apps/iOS/OpenMDict-iOS/OpenMDict-iOS/Screens/Detail/ArticlePageView.swift`,
/// `loadHTMLContent(_:baseURL:)`, lines 572-588). `load` stands for
/// `webView.load`; line 573 resets a flag of the view and stays in the app.
private func referenceLoadHTMLContent(
    _ html: String, baseURL: URL? = nil,
    load: (Data, String, String, URL) -> Void
) {
    let data = html.data(using: .utf8) ?? Data()                        // 581
    load(                                                               // 582
        data,                                                           // 583
        "text/html",                                                    // 584
        "utf-8",                                                        // 585
        baseURL ?? URL(string: "about:blank")!                          // 586
    )
}

private func referenceLoadCall(_ html: String, baseURL: URL?) -> SetupLoadCall? {
    var call: SetupLoadCall?
    referenceLoadHTMLContent(html, baseURL: baseURL) { data, mimeType, encoding, base in
        call = SetupLoadCall(data: data, mimeType: mimeType, characterEncodingName: encoding, baseURL: base)
    }
    return call
}

// MARK: - Fixtures

/// Small deterministic generator (64-bit linear congruential, constant seed).
private struct SetupLCG {
    var state: UInt64

    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state >> 33
    }

    mutating func pick<T>(_ values: [T]) -> T {
        values[Int(next() % UInt64(values.count))]
    }

    /// A valid custom scheme name: a letter, then letters, digits, `+`, `-`
    /// or `.`. Always starts with `x` and has a digit second, so it cannot
    /// be a scheme WebKit handles itself.
    mutating func scheme() -> String {
        let tail = Array("abcdefghijklmnopqrstuvwxyz0123456789+-.")
        var name = "x\(next() % 10)"
        for _ in 0..<(1 + Int(next() % 12)) { name.append(pick(tail)) }
        return name
    }

    mutating func html() -> String {
        let pieces = [
            "<html>", "<head>", "<meta charset=\"utf-8\">", "<meta charset=\"shift_jis\">",
            "<meta http-equiv=\"Content-Type\" content=\"text/html; charset=iso-8859-1\">",
            "</head>", "<body>", "<p>", "</p>", "bank · n.", "naïve", "日本語", "한국어", "Ελληνικά",
            "\u{1F600}", "e\u{301}", "\u{FEFF}", "\u{0}", "\r\n", "\n", " ", "&amp;", "<a href=\"entry://x\">x</a>",
            "<link rel=\"stylesheet\" href=\"style.css\">", "<img src=\"a b.png\">", "plain ascii",
            "\u{FFFD}", "\u{2028}", "</body>", "</html>", "",
        ]
        var text = ""
        for _ in 0..<Int(next() % 14) { text += pick(pieces) }
        return text
    }

    mutating func baseURL() -> URL? {
        let candidates: [URL?] = [
            nil,
            URL(string: "about:blank"),
            URL(string: "reader://abc123/"),
            URL(string: "reader://UPPER/"),
            URL(string: "reader://abc123/dir/page.html"),
            URL(string: "reader://abc123/?q=1#frag"),
            URL(string: "x-other://id/"),
            URL(string: "https://example.invalid/a/b"),
            URL(fileURLWithPath: "/tmp/pages/"),
            URL(string: "relative/path"),
        ]
        return pick(candidates)
    }
}

/// Everything about a configuration that `makeConfiguration()` could have
/// changed, as text, so that two configurations can be compared and a
/// difference names the property.
@MainActor
private func setupSnapshot(_ c: WKWebViewConfiguration) -> [String: String] {
    var s: [String: String] = [
        "websiteDataStore.isPersistent": "\(c.websiteDataStore.isPersistent)",
        "websiteDataStore.isDefault": "\(c.websiteDataStore === WKWebsiteDataStore.default())",
        "userScripts": "\(c.userContentController.userScripts.count)",
        "suppressesIncrementalRendering": "\(c.suppressesIncrementalRendering)",
        "applicationNameForUserAgent": "\(c.applicationNameForUserAgent ?? "nil")",
        "allowsAirPlayForMediaPlayback": "\(c.allowsAirPlayForMediaPlayback)",
        "mediaTypesRequiringUserActionForPlayback": "\(c.mediaTypesRequiringUserActionForPlayback.rawValue)",
        "limitsNavigationsToAppBoundDomains": "\(c.limitsNavigationsToAppBoundDomains)",
        "upgradeKnownHostsToHTTPS": "\(c.upgradeKnownHostsToHTTPS)",
        "allowsContentJavaScript": "\(c.defaultWebpagePreferences.allowsContentJavaScript)",
        "preferredContentMode": "\(c.defaultWebpagePreferences.preferredContentMode.rawValue)",
        "javaScriptCanOpenWindowsAutomatically": "\(c.preferences.javaScriptCanOpenWindowsAutomatically)",
        "minimumFontSize": "\(c.preferences.minimumFontSize)",
        "isFraudulentWebsiteWarningEnabled": "\(c.preferences.isFraudulentWebsiteWarningEnabled)",
    ]
    #if os(iOS)
    s["dataDetectorTypes"] = "\(c.dataDetectorTypes.rawValue)"
    s["allowsInlineMediaPlayback"] = "\(c.allowsInlineMediaPlayback)"
    s["allowsPictureInPictureMediaPlayback"] = "\(c.allowsPictureInPictureMediaPlayback)"
    s["ignoresViewportScaleLimits"] = "\(c.ignoresViewportScaleLimits)"
    #endif
    return s
}

/// What a loaded page says about itself: the encoding it was decoded with,
/// its URL, what its relative references resolve against, and its text.
private struct SetupPageFacts: Equatable, CustomStringConvertible {
    var characterSet: String
    var url: String
    var baseURI: String
    var text: String

    var description: String { "charset=\(characterSet) url=\(url) base=\(baseURI) text=\(text.debugDescription)" }
}

@MainActor
private func setupPageFacts(of webView: WKWebView) async throws -> SetupPageFacts {
    let script = """
    JSON.stringify([document.characterSet, document.URL, document.baseURI,
                    document.body ? document.body.textContent : ""])
    """
    let json: String = try await withCheckedThrowingContinuation { continuation in
        webView.evaluateJavaScript(script) { value, error in
            if let error {
                continuation.resume(throwing: error)
            } else {
                continuation.resume(returning: (value as? String) ?? "[]")
            }
        }
    }
    let fields = try JSONDecoder().decode([String].self, from: Data(json.utf8))
    try #require(fields.count == 4, "\(json)")
    return SetupPageFacts(characterSet: fields[0], url: fields[1], baseURI: fields[2], text: fields[3])
}

// MARK: - Tests

@MainActor
@Suite
struct WebPageSetupTests {

    let provider = TableProvider()

    func makeHandler(scheme: String = "reader") -> WebResourceSchemeHandler {
        WebResourceSchemeHandler(scheme: scheme, provider: provider)
    }

    // MARK: makeConfiguration

    @Test("The handler is registered for its own scheme")
    func handlerIsRegistered() {
        let handler = makeHandler()
        let configuration = handler.makeConfiguration()
        #expect(configuration.urlSchemeHandler(forURLScheme: "reader") === handler)
        #expect(configuration.urlSchemeHandler(forURLScheme: handler.scheme) === handler)
    }

    @Test("No other scheme is registered")
    func nothingElseIsRegistered() {
        let configuration = makeHandler().makeConfiguration()
        for other in ["reader2", "reade", "x-reader", "entry", "sound"] {
            #expect(configuration.urlSchemeHandler(forURLScheme: other) == nil, "\(other)")
        }
    }

    @Test("Apart from the handler (and, on iOS, data detectors) the configuration is the system default")
    func nothingMoreIsChanged() {
        let made = setupSnapshot(makeHandler().makeConfiguration())
        let fresh = setupSnapshot(WKWebViewConfiguration())
        #expect(made == fresh)
    }

    #if os(iOS)
    @Test("iOS: data detectors are off")
    func dataDetectorsAreOff() {
        let configuration = makeHandler().makeConfiguration()
        #expect(configuration.dataDetectorTypes == [])
        #expect(configuration.dataDetectorTypes.rawValue == 0)
    }
    #endif

    @Test("Every call returns a separate configuration with the same handler")
    func separateConfigurations() {
        let handler = makeHandler()
        let first = handler.makeConfiguration()
        let second = handler.makeConfiguration()
        #expect(first !== second)
        #expect(first.urlSchemeHandler(forURLScheme: "reader") === handler)
        #expect(second.urlSchemeHandler(forURLScheme: "reader") === handler)
    }

    @Test("Two handlers get a configuration each, under their own scheme")
    func twoHandlers() {
        let a = makeHandler(scheme: "x-one")
        let b = makeHandler(scheme: "x-two")
        let ca = a.makeConfiguration()
        let cb = b.makeConfiguration()
        #expect(ca.urlSchemeHandler(forURLScheme: "x-one") === a)
        #expect(ca.urlSchemeHandler(forURLScheme: "x-two") == nil)
        #expect(cb.urlSchemeHandler(forURLScheme: "x-two") === b)
        #expect(cb.urlSchemeHandler(forURLScheme: "x-one") == nil)
    }

    @Test("Differential: the configuration matches the app's original for random scheme names")
    func configurationDifferential() {
        var rng = SetupLCG(state: 0x5EED_0001)
        for _ in 0..<200 {
            let scheme = rng.scheme()
            let handler = makeHandler(scheme: scheme)
            let made = handler.makeConfiguration()
            let reference = referenceSharedConfiguration(handler: handler, scheme: scheme)

            #expect(setupSnapshot(made) == setupSnapshot(reference), "\(scheme)")
            #expect(made.urlSchemeHandler(forURLScheme: scheme) === handler, "\(scheme)")
            #expect(reference.urlSchemeHandler(forURLScheme: scheme) === handler, "\(scheme)")
            // Whatever spelling WebKit accepts for a lookup, both agree.
            for probe in [scheme.uppercased(), scheme + "x", String(scheme.dropLast())] {
                let madeHit = made.urlSchemeHandler(forURLScheme: probe) != nil
                let referenceHit = reference.urlSchemeHandler(forURLScheme: probe) != nil
                #expect(madeHit == referenceHit, "\(scheme) probed as \(probe)")
            }
        }
    }

    // MARK: loadPage — what is handed to the web view

    @Test("The page is handed over as UTF-8 bytes, typed text/html, encoding utf-8")
    func requestFixed() throws {
        let base = try #require(URL(string: "reader://abc123/"))
        let request = PageLoadRequest(html: "<p>bank · n.</p>", baseURL: base)
        #expect(request.data == Data("<p>bank · n.</p>".utf8))
        #expect(request.data.count == 17)   // the middle dot is two bytes
        #expect(request.mimeType == "text/html")
        #expect(request.characterEncodingName == "utf-8")
        #expect(request.baseURL == base)
    }

    @Test("Without a base URL the page is loaded against about:blank")
    func requestWithoutBase() {
        let request = PageLoadRequest(html: "x", baseURL: nil)
        #expect(request.baseURL.absoluteString == "about:blank")
    }

    @Test("A base URL is used as given")
    func requestKeepsBase() throws {
        for text in ["reader://abc123/", "reader://abc123/dir/page.html?q=1#frag", "about:blank",
                     "https://example.invalid/a", "relative/path"] {
            let base = try #require(URL(string: text))
            #expect(PageLoadRequest(html: "", baseURL: base).baseURL == base, "\(text)")
            #expect(PageLoadRequest(html: "", baseURL: base).baseURL.absoluteString == text, "\(text)")
        }
    }

    @Test("An empty page is zero bytes")
    func requestEmpty() {
        #expect(PageLoadRequest(html: "", baseURL: nil).data.isEmpty)
    }

    @Test("Differential: the hand-over matches the app's original for random pages and base URLs")
    func requestDifferential() throws {
        var rng = SetupLCG(state: 0x5EED_0002)
        for _ in 0..<2_000 {
            let html = rng.html()
            let base = rng.baseURL()
            let request = PageLoadRequest(html: html, baseURL: base)
            let reference = try #require(referenceLoadCall(html, baseURL: base))
            let label = "\(html.debugDescription) base=\(base?.absoluteString ?? "nil")"
            #expect(request.data == reference.data, "\(label)")
            #expect(request.mimeType == reference.mimeType, "\(label)")
            #expect(request.characterEncodingName == reference.characterEncodingName, "\(label)")
            #expect(request.baseURL == reference.baseURL, "\(label)")
            #expect(request.baseURL.absoluteString == reference.baseURL.absoluteString, "\(label)")
        }
    }

    // MARK: loadPage — through WebKit

    /// Loads `html` twice into web views of the same configuration — once
    /// with `loadPage`, once with the transcribed original — and returns what
    /// each page says about itself.
    private func loadBothWays(
        _ html: String, baseURL: URL?, configuration: WKWebViewConfiguration
    ) async throws -> (made: SetupPageFacts, reference: SetupPageFacts) {
        let frame = CGRect(x: 0, y: 0, width: 320, height: 240)

        let madeView = WKWebView(frame: frame, configuration: configuration)
        let madeObserver = LoadObserver()
        madeView.navigationDelegate = madeObserver
        madeView.loadPage(html: html, baseURL: baseURL)
        try await madeObserver.waitForLoad()
        let made = try await setupPageFacts(of: madeView)

        let referenceView = WKWebView(frame: frame, configuration: configuration)
        let referenceObserver = LoadObserver()
        referenceView.navigationDelegate = referenceObserver
        referenceLoadHTMLContent(html, baseURL: baseURL) { data, mimeType, encoding, base in
            referenceView.load(data, mimeType: mimeType, characterEncodingName: encoding, baseURL: base)
        }
        try await referenceObserver.waitForLoad()
        let reference = try await setupPageFacts(of: referenceView)

        return (made, reference)
    }

    @Test("Through WebKit, a page without a charset declaration is decoded as UTF-8", .timeLimit(.minutes(1)))
    func realWebViewDecodesUTF8() async throws {
        let handler = makeHandler()
        let html = "<html><body>bank · n. 日本語 naïve</body></html>"
        let facts = try await loadBothWays(
            html, baseURL: handler.baseURL(forSource: "abc123"), configuration: handler.makeConfiguration()
        )
        #expect(facts.made.characterSet == "UTF-8")
        #expect(facts.made.text == "bank · n. 日本語 naïve")
        #expect(facts.made.baseURI == "reader://abc123/")
        #expect(facts.made == facts.reference)
    }

    @Test("Through WebKit, a page loaded without a base URL sits on about:blank", .timeLimit(.minutes(1)))
    func realWebViewWithoutBase() async throws {
        let facts = try await loadBothWays(
            "<html><body>plain</body></html>", baseURL: nil, configuration: makeHandler().makeConfiguration()
        )
        #expect(facts.made.url == "about:blank")
        #expect(facts.made.baseURI == "about:blank")
        #expect(facts.made.text == "plain")
        #expect(facts.made == facts.reference)
    }

    @Test("Through WebKit, both ways of loading give the same page", .timeLimit(.minutes(2)), arguments: [
        "<html><head><meta charset=\"utf-8\"></head><body>é · 한국어</body></html>",
        "<html><head><meta charset=\"iso-8859-1\"></head><body>é · Ελληνικά</body></html>",
        "<html><head><meta charset=\"shift_jis\"></head><body>日本語</body></html>",
        "<p>no html element \u{1F600}</p>",
        "",
    ])
    func realWebViewDifferential(html: String) async throws {
        let handler = makeHandler()
        let configuration = handler.makeConfiguration()
        for base in [handler.baseURL(forSource: "abc123"), nil] {
            let facts = try await loadBothWays(html, baseURL: base, configuration: configuration)
            #expect(facts.made == facts.reference, "\(html.debugDescription) base=\(base?.absoluteString ?? "nil")")
        }
    }

    @Test("Through WebKit, a page set up with both helpers gets its relative resources from the provider",
          .timeLimit(.minutes(1)))
    func realWebViewServesRelativeResources() async throws {
        provider.files["abc123|css/style.css"] = WebResourceResponse(data: Data("body{color:rgb(4,5,6)}".utf8))
        let handler = makeHandler()
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 240),
                                configuration: handler.makeConfiguration())
        let observer = LoadObserver()
        webView.navigationDelegate = observer

        webView.loadPage(
            html: "<html><head><link rel=\"stylesheet\" href=\"css/style.css\"></head><body>·</body></html>",
            baseURL: handler.baseURL(forSource: "abc123")
        )
        try await observer.waitForLoad()

        #expect(provider.requests.contains { $0.sourceID == "abc123" && $0.path == "css/style.css" })
        let color: String = try await withCheckedThrowingContinuation { continuation in
            webView.evaluateJavaScript("getComputedStyle(document.body).color") { value, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: (value as? String) ?? "")
                }
            }
        }
        #expect(color == "rgb(4, 5, 6)")
    }
}
