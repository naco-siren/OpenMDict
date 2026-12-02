#if os(iOS)
import Foundation
import Testing
import UIKit
import WebKit
@testable import PadReaderUI

/// Looks into a page view the way a test needs to: its subviews, its
/// overlays, its text, and when its web view has finished a load.
@MainActor
enum PageInspection {

    /// Every view below `view`, depth first, in subview order.
    static func descendants(of view: UIView) -> [UIView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    /// The overlays over the page.
    static func placeholders(_ view: PageView) -> [PagePlaceholderView] {
        descendants(of: view).compactMap { $0 as? PagePlaceholderView }
    }

    /// The text of every label below `view`, depth first.
    static func texts(_ view: UIView) -> [String] {
        descendants(of: view).compactMap { ($0 as? UILabel)?.text }
    }

    /// Waits until the web view shows an address and has stopped loading.
    static func waitForLoad(_ webView: WKWebView) async throws {
        for _ in 0..<200 {
            if webView.url != nil, !webView.isLoading { return }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        Issue.record("The web view did not finish loading")
    }
}
#endif
