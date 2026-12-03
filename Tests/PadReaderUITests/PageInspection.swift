#if os(iOS)
import Foundation
import Testing
import UIKit
import WebKit
@testable import PadReaderUI

/// Looks into a page view the way a test needs to: its subviews, its
/// overlays, its text, its header controls, and when its web view has
/// finished a load. Also hosts a view or a controller in a window of a
/// given appearance, taps buttons and waits for a condition.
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

    /// The SF Symbol name in an image's description, as in
    /// `symbol(system: bookmark)`.
    static func symbolName(_ image: UIImage?) -> String? {
        guard let text = image?.description,
              let start = text.range(of: "system: "),
              let end = text[start.upperBound...].firstIndex(of: ")") else { return nil }
        return String(text[start.upperBound..<end])
    }

    /// The header button showing `symbol`.
    static func headerButton(_ view: PageView, symbol: String) throws -> UIButton {
        try #require(descendants(of: view.headerView)
            .compactMap { $0 as? UIButton }
            .first { symbolName($0.configuration?.image) == symbol })
    }

    /// The open-count label: the one label in an italic 11 pt font.
    static func openCountLabel(_ view: PageView) -> UILabel? {
        descendants(of: view)
            .compactMap { $0 as? UILabel }
            .first { $0.font == .italicSystemFont(ofSize: 11) }
    }

    /// Puts `view` in a window with the given appearance.
    static func host(_ view: UIView, style: UIUserInterfaceStyle) -> UIWindow {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 600))
        window.overrideUserInterfaceStyle = style
        view.frame = window.bounds
        window.addSubview(view)
        window.isHidden = false
        return window
    }

    /// Makes `controller` the root of a shown window of `size` with the
    /// given appearance, and lays it out.
    static func hostController(_ controller: UIViewController,
                               size: CGSize = CGSize(width: 1024, height: 768),
                               style: UIUserInterfaceStyle = .light) -> UIWindow {
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        window.overrideUserInterfaceStyle = style
        window.rootViewController = controller
        window.isHidden = false
        window.layoutIfNeeded()
        return window
    }

    /// Gives a hosting window, and its root view, a new size and lays it
    /// out.
    static func resize(_ window: UIWindow, to size: CGSize) {
        window.frame = CGRect(origin: .zero, size: size)
        window.rootViewController?.view.frame = window.bounds
        window.layoutIfNeeded()
    }

    /// The first collection view below `view`.
    static func collectionView(in view: UIView) -> UICollectionView? {
        descendants(of: view).lazy.compactMap { $0 as? UICollectionView }.first
    }

    /// Performs the button's touch-up actions directly. `sendActions(for:)`
    /// routes through the shared application, which a package test bundle
    /// does not have, so the actions would never run.
    static func tap(_ button: UIButton) {
        for target in button.allTargets {
            for action in button.actions(forTarget: target, forControlEvent: .touchUpInside) ?? [] {
                _ = (target as NSObject).perform(Selector(action))
            }
        }
    }

    /// Waits until `condition` holds, checking every 50 ms for up to 4 s.
    static func waitUntil(_ condition: @MainActor () -> Bool) async throws {
        for _ in 0..<80 {
            if condition() { return }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        if !condition() {
            Issue.record("The condition did not hold within 4 s")
        }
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
