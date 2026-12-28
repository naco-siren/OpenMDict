#if os(iOS)
import Foundation
import UIKit
import WebKit
@testable import PadReaderUI

// The fake domain's page view: its own wording, a router that records what
// reaches it, and the archive's link policy.

extension FakeReferenceDomain {

    /// The archive's page view text. Every string differs from the English
    /// defaults, so a test sees which ones the view used.
    static let pageViewStrings = PageViewStrings(
        jumpSearch: "Find in the archive",
        openCount: { "Read \($0) times" },
        loadingTitle: { "Fetching paper \($0)" },
        loadingMessage: { "Waiting for box \($0)" }
    )

    /// A configuration for an archive page with `features`, routed through
    /// `routing`.
    @MainActor
    static func pageViewConfiguration(
        features: PageView.Features,
        routing: (any PageLinkRouting)?,
        showsEnhanceControl: @escaping @MainActor () -> Bool = { true },
        webViewConfiguration: WKWebViewConfiguration = WKWebViewConfiguration()
    ) -> PageView.Configuration {
        PageView.Configuration(
            features: features,
            webViewConfiguration: webViewConfiguration,
            linkPolicy: archivePolicy,
            linkRouting: routing,
            strings: pageViewStrings,
            showsEnhanceControl: showsEnhanceControl,
            openCountColor: { $0 < 10 ? .label : .systemTeal }
        )
    }
}

/// A router that records every link it receives and answers with a fixed
/// route.
@MainActor
final class RecordingPageRouter: PageLinkRouting {

    struct Call: Equatable {
        let url: URL
        let link: RoutedLink
        let context: PageLinkContext
    }

    private(set) var calls: [Call] = []
    var answer: PageLinkRoute

    init(answer: PageLinkRoute = .cancel) {
        self.answer = answer
    }

    func route(_ url: URL, link: RoutedLink, context: PageLinkContext) -> PageLinkRoute {
        calls.append(Call(url: url, link: link, context: context))
        return answer
    }

    func reset() {
        calls = []
    }
}
#endif
