import Testing
import Foundation
import WebKit
@testable import PadReaderUI

/// Serves the same bytes for every request and remembers what it was asked.
@MainActor
final class EchoProvider: WebResourceProvider {
    var response: WebResourceResponse? = WebResourceResponse(data: Data("x".utf8))
    private(set) var requests: [(sourceID: String, path: String)] = []

    func resource(sourceID: String, path: String) -> WebResourceResponse? {
        requests.append((sourceID, path))
        return response
    }
}

@MainActor
@Suite
struct WebResourceSchemeHandlerProbeTests {

    let provider = EchoProvider()
    let webView = WKWebView()

    func serve(_ urlString: String, scheme: String = "reader") -> RecordingTask {
        let task = RecordingTask(urlString)
        WebResourceSchemeHandler(scheme: scheme, provider: provider).webView(webView, start: task)
        return task
    }

    // MARK: Source ids

    @Test("A source id round-trips: base URL → relative reference → provider", arguments: [
        "abc123", "UPPER", "MixedCase", "a_b", "a.b", "a-b", "a b", "über", "日本", "a:b", "a@b",
        "a%b", "a%20b", "a?b", "a#b", "a/b", "1.2.3.4", "[::1]", "a b/c",
    ])
    func sourceIDRoundTrip(id: String) throws {
        let handler = WebResourceSchemeHandler(scheme: "reader", provider: provider)
        guard let base = handler.baseURL(forSource: id) else {
            // No URL at all is an honest answer (the caller can tell).
            return
        }
        let resolved = try #require(URL(string: "style.css", relativeTo: base)?.absoluteURL)
        let task = RecordingTask(resolved.absoluteString)
        handler.webView(webView, start: task)
        #expect(provider.requests.last?.sourceID == id,
                "base \(base.absoluteString) → provider got \(provider.requests.last?.sourceID.debugDescription ?? "nothing"), failure \(String(describing: task.failure))")
        #expect(provider.requests.last?.path == "style.css",
                "base \(base.absoluteString) → path \(provider.requests.last?.path.debugDescription ?? "nothing")")
    }

    // MARK: Paths

    @Test("Encoded slashes and dot segments reach the provider as a path that leaves the source")
    func traversalReachesProvider() {
        _ = serve("reader://abc/..%2F..%2Fsecret.txt")
        _ = serve("reader://abc/a/../../secret.txt")
        _ = serve("reader://abc/%2E%2E/secret.txt")
        let paths = provider.requests.map(\.path)
        // Contract: "the percent-decoded path inside the source".
        for path in paths {
            #expect(!path.split(separator: "/").contains(".."), "provider was asked for \(path.debugDescription)")
        }
    }

    @Test("An encoded slash is indistinguishable from a real one")
    func encodedSlash() {
        _ = serve("reader://abc/a%2Fb.css")
        _ = serve("reader://abc/a/b.css")
        #expect(provider.requests.map(\.path) == ["a/b.css", "a/b.css"])
    }

    @Test("A double slash leaves a leading slash on the path")
    func doubleSlash() {
        _ = serve("reader://abc//x.css")
        #expect(provider.requests.first?.path == "x.css" || provider.requests.first?.path == "/x.css")
        #expect(provider.requests.first.map { !$0.path.hasPrefix("/") } ?? true,
                "path \(provider.requests.first?.path.debugDescription ?? "")")
    }

    @Test("Query strings and fragments are not part of the path or its type")
    func queryAndFragment() {
        let task = serve("reader://abc/css/a.css?v=2#top")
        #expect(provider.requests.first?.path == "css/a.css")
        #expect(task.response?.mimeType == "text/css")
    }

    @Test("A semicolon in a file name stays in the path")
    func semicolon() {
        let task = serve("reader://abc/a;b.css")
        #expect(provider.requests.first?.path == "a;b.css", "path \(provider.requests.first?.path.debugDescription ?? "nil")")
        #expect(task.response?.mimeType == "text/css")
    }

    @Test("Empty and root paths ask the provider for the empty path")
    func emptyPath() {
        _ = serve("reader://abc")
        _ = serve("reader://abc/")
        #expect(provider.requests.map(\.path) == ["", ""])
    }

    @Test("A trailing slash is dropped")
    func trailingSlash() {
        _ = serve("reader://abc/dir/")
        #expect(provider.requests.first?.path == "dir" || provider.requests.first?.path == "dir/")
    }

    @Test("Escapes that do not decode, and an encoded NUL")
    func badEscapes() {
        let bad = serve("reader://abc/a%zz.css")
        let nul = serve("reader://abc/a%00b.css")
        // Pin: what the provider is asked for, if anything.
        #expect(provider.requests.count == 2,
                "requests \(provider.requests.map(\.path)); failures \(String(describing: bad.failure)) \(String(describing: nul.failure))")
        #expect(provider.requests.first?.path.isEmpty == false,
                "a malformed escape turned into a request for \(provider.requests.first?.path.debugDescription ?? "nil")")
    }

    @Test("Unicode in paths is decoded")
    func unicodePath() {
        _ = serve("reader://abc/img/%E6%97%A5%F0%9F%93%9A.png")
        #expect(provider.requests.first?.path == "img/日📚.png")
    }

    // MARK: Responses

    @Test("A charset given by the provider is declared; the type is sent without it")
    func providerCharset() {
        provider.response = WebResourceResponse(data: Data([0xC4, 0xE3]), mimeType: "text/css; charset=gbk")
        let task = serve("reader://abc/a.css")
        #expect(task.response?.textEncodingName == "gbk",
                "mimeType \(task.response?.mimeType ?? "nil"), encoding \(task.response?.textEncodingName ?? "nil")")
        #expect(task.response?.mimeType == "text/css")
    }

    @Test("An upper-case text type from the provider is still text")
    func providerUppercaseType() {
        provider.response = WebResourceResponse(data: Data("p".utf8), mimeType: "TEXT/HTML")
        let task = serve("reader://abc/page")
        #expect(task.response?.textEncodingName == "utf-8")
    }

    @Test("An unknown extension is served as binary")
    func unknownExtension() {
        let task = serve("reader://abc/file.xyz")
        #expect(task.response?.mimeType == "application/octet-stream")
        #expect(task.finished)
    }

    @Test("An empty file is served as an empty successful response")
    func emptyFile() {
        provider.response = WebResourceResponse(data: Data())
        let task = serve("reader://abc/empty.css")
        #expect(task.finished)
        #expect(task.response?.expectedContentLength == 0)
    }

    @Test("A large payload arrives intact")
    func largePayload() {
        var big = Data(count: 64 << 20)
        big.withUnsafeMutableBytes { raw in
            let words = raw.bindMemory(to: UInt64.self)
            for index in words.indices { words[index] = UInt64(truncatingIfNeeded: index) &* 0x9E37_79B9_7F4A_7C15 }
        }
        provider.response = WebResourceResponse(data: big)
        let task = serve("reader://abc/big.bin")
        #expect(task.body.count == big.count)
        #expect(task.body == big)
        #expect(task.response?.expectedContentLength == Int64(big.count))
    }

    @Test("A handler created with an upper-case scheme still serves its scheme")
    func schemeCase() {
        // URL schemes are case-insensitive; WebKit hands the handler
        // lower-cased URLs.
        let task = serve("reader://abc/a.css", scheme: "Reader")
        #expect(task.failure == nil, "failed with \(String(describing: task.failure))")
    }

    @Test("An empty source id has no base URL")
    func emptySourceBase() {
        let base = WebResourceSchemeHandler.baseURL(scheme: "reader", sourceID: "")
        // reader:/// — the handler would reject every request against it.
        #expect(base == nil, "got \(base?.absoluteString ?? "")")
    }

    // MARK: Real web view

    func load(_ html: String, sourceID: String, provider: any WebResourceProvider) async throws -> (WKWebView, WebResourceSchemeHandler) {
        let handler = WebResourceSchemeHandler(scheme: "reader", provider: provider)
        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(handler, forURLScheme: handler.scheme)
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 240), configuration: configuration)
        let observer = LoadObserver()
        webView.navigationDelegate = observer
        webView.loadHTMLString(html, baseURL: handler.baseURL(forSource: sourceID))
        try await observer.waitForLoad()
        _ = observer
        return (webView, handler)
    }

    @Test("Through WebKit, an upper-case source id reaches the provider unchanged", .timeLimit(.minutes(1)))
    func realWebViewUppercaseHost() async throws {
        let table = TableProvider()
        table.files["SourceA|a.css"] = WebResourceResponse(data: Data("body{color:rgb(4,5,6)}".utf8))
        table.files["sourcea|a.css"] = WebResourceResponse(data: Data("body{color:rgb(4,5,6)}".utf8))
        let (webView, _) = try await load(
            "<html><head><link rel=stylesheet href=a.css></head><body>t</body></html>",
            sourceID: "SourceA", provider: table)
        let color = try await webView.evaluateJavaScript("getComputedStyle(document.body).color")
        #expect(color as? String == "rgb(4, 5, 6)")
        #expect(table.requests.map(\.sourceID) == ["SourceA"], "WebKit sent \(table.requests.map(\.sourceID))")
    }

    @Test("An id that a URL host would change has no base URL, rather than another source's",
          arguments: ["über", "日本", "a@b", "a%20b", "a/b", "a?b", "a#b", "[::1]", "a b", "a:b"])
    func idsThatCannotBeHosts(id: String) {
        // Loaded against such a base, WebKit would ask for "xn--ber-goa",
        // "b", "a b", "a" … — some other source, or none.
        #expect(WebResourceSchemeHandler.baseURL(scheme: "reader", sourceID: id) == nil)
    }

    @Test("Through WebKit, fetch cannot make the provider read outside its source", .timeLimit(.minutes(1)))
    func realWebViewTraversal() async throws {
        let table = TableProvider()
        let (webView, _) = try await load("<html><body>t</body></html>", sourceID: "abc", provider: table)
        _ = try? await webView.callAsyncJavaScript(
            "try { await fetch('..%2F..%2Fother%2Fsecret.txt'); } catch (e) {} return 1;",
            contentWorld: .page)
        _ = try? await webView.callAsyncJavaScript(
            "try { await fetch('x/..%2F..%2Fsecret2.txt'); } catch (e) {} return 1;",
            contentWorld: .page)
        let inside = try? await webView.callAsyncJavaScript(
            "try { await fetch('inside.txt'); } catch (e) {} return 1;",
            contentWorld: .page)
        _ = inside
        let paths = table.requests.map(\.path)
        #expect(paths.contains("inside.txt"), "fetch never reached the handler")
        for path in paths {
            #expect(!path.split(separator: "/").contains(".."), "a page got the provider to read \(path.debugDescription)")
        }
    }
}
