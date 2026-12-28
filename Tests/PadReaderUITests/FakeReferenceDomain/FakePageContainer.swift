#if os(iOS)
import Foundation
import UIKit
import PadReaderCore
@testable import PadReaderUI

// The fake domain's page container, which notes what its open hooks are
// asked to do, and the hosting a container test needs: a plain parent that
// forces the width the container sees, in a window of its own.

/// A page container that notes every call to its open hooks, in order,
/// and every diagnostic it writes. Each hook only notes its call. Its grid
/// notes the list paging the container asks of it, and a test can give it
/// a scene session id.
@MainActor
final class RecordingPageContainer: PageContainerViewController {

    struct Opened: Equatable {
        let pageID: String
        let sourceID: String
        let scope: LookupScope?
    }

    struct Intercepted: Equatable {
        let url: URL
        let scheme: String
        let pageID: String
    }

    private(set) var opened: [Opened] = []
    private(set) var storedAppearances: [AppearanceMode] = []
    private(set) var storedZoomLevels: [Int] = []
    /// The pages asked to open in a new window, by id.
    private(set) var newWindowPages: [String] = []
    /// What `openInNewWindow(_:)` answers.
    var opensNewWindows = true
    private(set) var interceptedLinks: [Intercepted] = []
    /// Every diagnostic, in order.
    private(set) var logLines: [String] = []

    override init(provider: any PageContentProvider, environment: any PageEnvironment,
         pageLimit: Int = 10, appearance: AppearanceMode = .system,
         strings: PageContainerStrings = .english,
         servesCompactLayout: Bool = false) {
        super.init(provider: provider, environment: environment, pageLimit: pageLimit,
                   appearance: appearance, strings: strings,
                   servesCompactLayout: servesCompactLayout)
        log = { [weak self] message, _, _ in self?.logLines.append(message) }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// The diagnostics that end with `suffix`. A container's own lines
    /// start with its random instance id, so tests match the rest.
    func logLines(endingWith suffix: String) -> [String] {
        logLines.filter { $0.hasSuffix(suffix) }
    }

    override func recordOpenedFromPage(_ page: PageItem, inSource sourceID: String, scope: LookupScope?) {
        opened.append(Opened(pageID: page.id, sourceID: sourceID, scope: scope))
    }

    override func persistAppearance(_ mode: AppearanceMode) {
        storedAppearances.append(mode)
    }

    override func persistZoomLevel(_ level: Int) {
        storedZoomLevels.append(level)
    }

    override func openInNewWindow(_ page: PageItem) -> Bool {
        newWindowPages.append(page.id)
        return opensNewWindows
    }

    override func handleInterceptedLink(_ url: URL, scheme: String, on page: PageItem) {
        interceptedLinks.append(Intercepted(url: url, scheme: scheme, pageID: page.id))
    }

    /// The scene session id the container reads in place of its window's;
    /// nil reads the window's. A test window has no scene.
    var sessionID: String?

    override var sceneSessionID: String? {
        sessionID ?? super.sceneSessionID
    }

    /// The grid, which notes the list paging asked of it.
    override func makeGrid(environment: any PageEnvironment) -> PageGridViewController {
        RecordingPageGrid(environment: environment)
    }

    /// Every list-paging call the container made on its grid, in order.
    var listPagingCalls: [RecordingPageGrid.ListPaging] {
        (grid as? RecordingPageGrid)?.listPagingCalls ?? []
    }
}

/// A grid that notes every `scrollListPage(by:count:animated:)` call and
/// then scrolls as the grid does. A package test bundle runs no scroll
/// animations, so the call is what a test can see of an animated scroll.
@MainActor
final class RecordingPageGrid: PageGridViewController {

    struct ListPaging: Equatable {
        let direction: Int
        let count: Int
        let animated: Bool
    }

    private(set) var listPagingCalls: [ListPaging] = []

    override func scrollListPage(by direction: Int, count: Int, animated: Bool = true) {
        listPagingCalls.append(ListPaging(direction: direction, count: count, animated: animated))
        super.scrollListPage(by: direction, count: count, animated: animated)
    }
}

/// Shows `container` as the child of a plain parent that forces its width,
/// compact or regular, so the result does not depend on the device; the
/// parent is the root of a shown window of `size` with the given
/// appearance.
@MainActor
func hostContainer(_ container: PageContainerViewController, compact: Bool,
                   size: CGSize = CGSize(width: 1024, height: 768),
                   style: UIUserInterfaceStyle = .light) -> (window: UIWindow, parent: UIViewController) {
    let parent = UIViewController()
    parent.addChild(container)
    parent.setOverrideTraitCollection(
        UITraitCollection(horizontalSizeClass: compact ? .compact : .regular), forChild: container)
    container.view.frame = parent.view.bounds
    container.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    parent.view.addSubview(container.view)
    container.didMove(toParent: parent)
    let window = PageInspection.hostController(parent, size: size, style: style)
    return (window, parent)
}

/// Forces the width `container` sees to compact or regular and lays the
/// window out.
@MainActor
func setWidth(compact: Bool, of container: PageContainerViewController, in parent: UIViewController) {
    parent.setOverrideTraitCollection(
        UITraitCollection(horizontalSizeClass: compact ? .compact : .regular), forChild: container)
    container.view.setNeedsLayout()
    parent.view.window?.layoutIfNeeded()
}

/// Hides each window and lets go of what it shows.
@MainActor
func tearDown(_ windows: UIWindow...) {
    for window in windows {
        window.isHidden = true
        window.rootViewController = nil
    }
}
#endif
