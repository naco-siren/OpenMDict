import Testing
import Foundation
import WebKit
@testable import PadReaderUI

/// Records what a scheme handler tells WebKit about one request.
final class RecordingTask: NSObject, WKURLSchemeTask {
    let request: URLRequest
    private(set) var response: URLResponse?
    private(set) var body = Data()
    private(set) var finished = false
    private(set) var failure: (any Error)?

    init(_ urlString: String) {
        request = URLRequest(url: URL(string: urlString)!)
    }

    func didReceive(_ response: URLResponse) { self.response = response }
    func didReceive(_ data: Data) { body.append(data) }
    func didFinish() { finished = true }
    func didFailWithError(_ error: any Error) { failure = error }
}

/// Serves a fixed table and remembers what it was asked for.
@MainActor
final class TableProvider: WebResourceProvider {
    var files: [String: WebResourceResponse] = [:]
    private(set) var requests: [(sourceID: String, path: String)] = []

    func resource(sourceID: String, path: String) -> WebResourceResponse? {
        requests.append((sourceID, path))
        return files["\(sourceID)|\(path)"]
    }
}

/// Resumes once the web view has finished (or failed) its main-frame load.
@MainActor
final class LoadObserver: NSObject, WKNavigationDelegate {
    private var continuation: CheckedContinuation<Void, any Error>?

    func waitForLoad() async throws {
        try await withCheckedThrowingContinuation { continuation = $0 }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        continuation?.resume()
        continuation = nil
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        continuation?.resume(throwing: error)
        continuation = nil
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: any Error) {
        continuation?.resume(throwing: error)
        continuation = nil
    }
}

@MainActor
@Suite
struct WebResourceSchemeHandlerTests {

    let provider = TableProvider()
    let webView = WKWebView()

    func makeHandler() -> WebResourceSchemeHandler {
        WebResourceSchemeHandler(scheme: "reader", provider: provider)
    }

    @Test("A file is served with the type of its extension and a text encoding")
    func servesTextFile() {
        provider.files["abc123|css/style.css"] = WebResourceResponse(data: Data("body{}".utf8))
        let task = RecordingTask("reader://abc123/css/style.css")

        makeHandler().webView(webView, start: task)

        #expect(task.failure == nil)
        #expect(task.finished)
        #expect(task.body == Data("body{}".utf8))
        #expect(task.response?.mimeType == "text/css")
        #expect(task.response?.textEncodingName == "utf-8")
        #expect(task.response?.expectedContentLength == 6)
    }

    @Test("Binary files declare no text encoding")
    func servesBinaryFile() {
        provider.files["abc123|img/logo.png"] = WebResourceResponse(data: Data([1, 2, 3]))
        let task = RecordingTask("reader://abc123/img/logo.png")

        makeHandler().webView(webView, start: task)

        #expect(task.finished)
        #expect(task.response?.mimeType == "image/png")
        #expect(task.response?.textEncodingName == nil)
    }

    @Test("A type supplied by the provider wins over the extension")
    func providerTypeWins() {
        provider.files["abc123|page"] = WebResourceResponse(data: Data("<p>".utf8), mimeType: "text/html")
        let task = RecordingTask("reader://abc123/page")

        makeHandler().webView(webView, start: task)

        #expect(task.response?.mimeType == "text/html")
        #expect(task.response?.textEncodingName == "utf-8")
    }

    @Test("The provider receives the host as the source and the decoded path without a leading slash")
    func providerArguments() {
        let task = RecordingTask("reader://abc123/dir/a%20b.png")

        makeHandler().webView(webView, start: task)

        #expect(provider.requests.count == 1)
        #expect(provider.requests.first?.sourceID == "abc123")
        #expect(provider.requests.first?.path == "dir/a b.png")
    }

    @Test("A file the provider does not have fails as not found")
    func missingFile() {
        let task = RecordingTask("reader://abc123/absent.png")

        makeHandler().webView(webView, start: task)

        #expect(!task.finished)
        #expect(task.response == nil)
        #expect((task.failure as? URLError)?.code == .fileDoesNotExist)
    }

    @Test("A URL of another scheme, or without a source, is rejected before reaching the provider")
    func badURLs() {
        let handler = makeHandler()
        for urlString in ["other://abc123/a.png", "reader:///a.png"] {
            let task = RecordingTask(urlString)
            handler.webView(webView, start: task)
            #expect((task.failure as? URLError)?.code == .badURL, "\(urlString)")
        }
        #expect(provider.requests.isEmpty)
    }

    @Test("A path that climbs out of the source is refused before reaching the provider", arguments: [
        "reader://abc123/..%2F..%2Fsecret.txt",        // encoded slashes survive URL normalization
        "reader://abc123/css/..%2F..%2Fsecret.txt",
        "reader://abc123/a/%2E%2E/%2E%2E/secret.txt",  // encoded dots
        "reader://abc123/..",
    ])
    func refusesParentDirectoryComponents(urlString: String) {
        let task = RecordingTask(urlString)

        makeHandler().webView(webView, start: task)

        #expect(provider.requests.isEmpty, "provider was asked for \(provider.requests.map(\.path))")
        #expect(!task.finished)
        #expect((task.failure as? URLError)?.code == .badURL)
    }

    @Test("Dots that are part of a name are not mistaken for parent-directory components", arguments: [
        ("reader://abc123/a..b.png", "a..b.png"),
        ("reader://abc123/dir/...hidden", "dir/...hidden"),
        ("reader://abc123/v1.2/..foo/x.css", "v1.2/..foo/x.css"),
        ("reader://abc123/./x.css", "./x.css"),
    ])
    func allowsDotsInNames(urlString: String, expectedPath: String) {
        let task = RecordingTask(urlString)

        makeHandler().webView(webView, start: task)

        #expect(provider.requests.map(\.path) == [expectedPath])
    }

    @Test("The base URL of a source is its origin under the handler's scheme")
    func baseURL() {
        #expect(makeHandler().baseURL(forSource: "abc123")?.absoluteString == "reader://abc123/")
    }

    /// End to end through WebKit: a page loaded against a source's base URL
    /// pulls its stylesheet and script from the provider by relative path.
    @Test("A real web view resolves a page's relative references through the handler",
          .timeLimit(.minutes(1)))
    func realWebViewLoad() async throws {
        provider.files["abc123|css/style.css"] =
            WebResourceResponse(data: Data("body { color: rgb(1, 2, 3); }".utf8))
        provider.files["abc123|app.js"] =
            WebResourceResponse(data: Data("document.title = 'script ran';".utf8))

        let handler = makeHandler()
        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(handler, forURLScheme: handler.scheme)
        let webView = WKWebView(
            frame: CGRect(x: 0, y: 0, width: 320, height: 240), configuration: configuration
        )
        let observer = LoadObserver()
        webView.navigationDelegate = observer

        webView.loadHTMLString(
            """
            <html><head><link rel="stylesheet" href="css/style.css"></head>
            <body>text<script src="app.js"></script></body></html>
            """,
            baseURL: handler.baseURL(forSource: "abc123")
        )
        try await observer.waitForLoad()

        let color = try await webView.evaluateJavaScript("getComputedStyle(document.body).color")
        let title = try await webView.evaluateJavaScript("document.title")
        #expect(color as? String == "rgb(1, 2, 3)")
        #expect(title as? String == "script ran")
        #expect(provider.requests.map(\.path).sorted() == ["app.js", "css/style.css"])
    }

    /// End to end through WebKit: however a page spells a reference that
    /// points above its source, the provider is never asked for it.
    @Test("A page cannot reach outside its source through a real web view", .timeLimit(.minutes(1)))
    func realWebViewTraversal() async throws {
        provider.files["abc123|inside.js"] =
            WebResourceResponse(data: Data("window.insideLoaded = true;".utf8))

        let handler = makeHandler()
        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(handler, forURLScheme: handler.scheme)
        let webView = WKWebView(
            frame: CGRect(x: 0, y: 0, width: 320, height: 240), configuration: configuration
        )
        let observer = LoadObserver()
        webView.navigationDelegate = observer

        webView.loadHTMLString(
            """
            <html><body>
            <script src="..%2F..%2Fsecret1.js"></script>
            <script src="sub/..%2F..%2F..%2Fsecret2.js"></script>
            <script src="../../secret3.js"></script>
            <script src="%2e%2e/%2e%2e/secret4.js"></script>
            <script src="inside.js"></script>
            </body></html>
            """,
            baseURL: handler.baseURL(forSource: "abc123")
        )
        try await observer.waitForLoad()

        let insideLoaded = try await webView.evaluateJavaScript("window.insideLoaded === true")
        #expect(insideLoaded as? Bool == true)
        #expect(provider.requests.contains { $0.path == "inside.js" })
        for request in provider.requests {
            #expect(!request.path.split(separator: "/").contains(".."), "provider was asked for \(request.path)")
        }
    }
}
