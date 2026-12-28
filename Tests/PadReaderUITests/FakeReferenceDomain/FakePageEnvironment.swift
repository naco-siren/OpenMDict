#if os(iOS)
import Combine
import Foundation
import UIKit
import WebKit
import PadReaderCore
@testable import PadReaderUI

// The fake domain's page environment: the archive's page views, documents
// and placeholders, and what it records about papers. Both note every
// request, so tests see what a page read, built and rendered.

extension FakeReferenceDomain {

    /// The page for `paper` in `box`, with `content`.
    static func page(_ paper: Paper, in box: Box, content: PageContent,
                     resolvedFrom: String? = nil) -> PageItem {
        PageItem(
            entry: EntryReference(sourceID: box.id, key: paper.key),
            sourceTitle: box.title,
            title: paper.title,
            content: content,
            resolvedFrom: resolvedFrom
        )
    }
}

/// The archive's records about papers, noting every read and every write.
/// Writes do not emit: a test sends on the subjects itself, so it decides
/// when refreshes run.
@MainActor
final class FakePageAnnotations: PageAnnotations {

    enum Read: Equatable {
        case bookmark(EntryReference)
        case openCount(EntryReference)
        case enhance(String)
    }

    enum Write: Equatable {
        case toggleBookmark(EntryReference)
        case didBookmark(EntryReference)
        case setEnhance(String, EnhanceDarkModeStrength?)
    }

    /// The three change publishers.
    enum Publisher: Hashable {
        case bookmark
        case openCount
        case enhance
    }

    var bookmarked: Set<EntryReference> = []
    /// The archive keeps no open counter, so every count is nil and the row
    /// hidden unless a test sets one.
    var openCounts: [EntryReference: Int] = [:]
    var strengths: [String: EnhanceDarkModeStrength] = [:]

    private(set) var reads: [Read] = []
    private(set) var writes: [Write] = []
    /// How many subscriptions each publisher has received.
    private(set) var subscriptions: [Publisher: Int] = [:]

    let bookmarkSubject = PassthroughSubject<Void, Never>()
    let openCountSubject = PassthroughSubject<Void, Never>()
    let enhanceSubject = PassthroughSubject<Void, Never>()

    func resetReads() {
        reads = []
    }

    func resetWrites() {
        writes = []
    }

    func isBookmarked(_ entry: EntryReference) -> Bool {
        reads.append(.bookmark(entry))
        return bookmarked.contains(entry)
    }

    func openCount(for entry: EntryReference) -> Int? {
        reads.append(.openCount(entry))
        return openCounts[entry]
    }

    func enhanceStrength(forSource sourceID: String) -> EnhanceDarkModeStrength? {
        reads.append(.enhance(sourceID))
        return strengths[sourceID]
    }

    func toggleBookmark(_ entry: EntryReference) -> Bool {
        writes.append(.toggleBookmark(entry))
        if bookmarked.insert(entry).inserted {
            return true
        }
        bookmarked.remove(entry)
        return false
    }

    func didBookmark(_ entry: EntryReference) {
        writes.append(.didBookmark(entry))
    }

    func setEnhanceStrength(_ strength: EnhanceDarkModeStrength?, forSource sourceID: String) {
        writes.append(.setEnhance(sourceID, strength))
        strengths[sourceID] = strength
    }

    var bookmarkChanges: AnyPublisher<Void, Never> { counted(bookmarkSubject, as: .bookmark) }
    var openCountChanges: AnyPublisher<Void, Never> { counted(openCountSubject, as: .openCount) }
    var enhanceStrengthChanges: AnyPublisher<Void, Never> { counted(enhanceSubject, as: .enhance) }

    /// `subject`, counting each subscription it receives. Subscribers
    /// subscribe on the main queue; `receive(on:)` downstream does not move
    /// the subscription.
    private func counted(_ subject: PassthroughSubject<Void, Never>, as publisher: Publisher) -> AnyPublisher<Void, Never> {
        subject
            .handleEvents(receiveSubscription: { [weak self] _ in
                MainActor.assumeIsolated { self?.subscriptions[publisher, default: 0] += 1 }
            })
            .eraseToAnyPublisher()
    }
}

/// The archive's page environment, noting every page view and zoom step it
/// is asked for, by collection kind, and every document it renders and
/// every address, placeholder and drag activity it is asked for, by page
/// id.
@MainActor
final class FakePageEnvironment: PageEnvironment {

    enum Render: Equatable {
        case pending(id: String, style: UIUserInterfaceStyle)
        case loaded(id: String, html: String, css: String?, style: UIUserInterfaceStyle)
        case notFound(id: String, style: UIUserInterfaceStyle)
    }

    let fakeAnnotations = FakePageAnnotations()
    /// One web view configuration per collection kind, shared by every cell
    /// of that kind.
    let collectionWebViewConfiguration = WKWebViewConfiguration()
    let pagerWebViewConfiguration = WKWebViewConfiguration()

    struct ActivityRequest: Equatable {
        let pageID: String
        let sessionID: String?
    }

    var supportsMultipleWindows = true
    /// What both page view configurations answer for `showsEnhanceControl`.
    var allowsEnhanceControl = true
    var initialZoomLevels: [PageCollectionKind: Int] = [:]

    private(set) var configurationRequests: [PageCollectionKind] = []
    private(set) var renders: [Render] = []
    private(set) var baseURLRequests: [String] = []
    private(set) var statusRequests: [String] = []
    private(set) var zoomRequests: [PageCollectionKind] = []
    private(set) var activityRequests: [ActivityRequest] = []

    func resetRecords() {
        renders = []
        baseURLRequests = []
        statusRequests = []
        zoomRequests = []
        activityRequests = []
    }

    var annotations: any PageAnnotations { fakeAnnotations }

    /// By collection kind: a page among others gets the new-window button;
    /// a pager page does not.
    func pageViewConfiguration(for kind: PageCollectionKind) -> PageView.Configuration {
        configurationRequests.append(kind)
        switch kind {
        case .grid:
            return FakeReferenceDomain.pageViewConfiguration(
                features: [.pendingOverlay, .bookmark, .openCount, .findInPage, .enhanceDarkMode,
                           .newWindowButton, .closeButton],
                routing: FakeArchiveRouting(),
                showsEnhanceControl: { [weak self] in self?.allowsEnhanceControl ?? true },
                webViewConfiguration: collectionWebViewConfiguration
            )
        case .pager:
            return FakeReferenceDomain.pageViewConfiguration(
                features: [.pendingOverlay, .bookmark, .openCount, .findInPage, .enhanceDarkMode,
                           .closeButton],
                routing: FakeArchiveRouting(),
                showsEnhanceControl: { [weak self] in self?.allowsEnhanceControl ?? true },
                webViewConfiguration: pagerWebViewConfiguration
            )
        }
    }

    func pendingHTML(for page: PageItem, traitCollection: UITraitCollection) -> String {
        renders.append(.pending(id: page.id, style: traitCollection.userInterfaceStyle))
        return "<p>Fetching \(page.title ?? page.entry.key)</p>"
    }

    func loadedHTML(_ html: String, css: String?, for page: PageItem,
                    traitCollection: UITraitCollection) -> String {
        renders.append(.loaded(id: page.id, html: html, css: css, style: traitCollection.userInterfaceStyle))
        return "<main>\(html)</main>"
    }

    func notFoundHTML(for page: PageItem, traitCollection: UITraitCollection) -> String {
        renders.append(.notFound(id: page.id, style: traitCollection.userInterfaceStyle))
        return "<p>No paper at \(page.entry.key)</p>"
    }

    /// A per-page document address, not a per-source one, so a test sees
    /// that the loader shows the page under exactly this address.
    func baseURL(for page: PageItem) -> URL? {
        baseURLRequests.append(page.id)
        return URL(string: "archive://\(page.entry.sourceID)/\(page.entry.key)")
    }

    func statusOverlay(for page: PageItem) -> PageStatusOverlay {
        statusRequests.append(page.id)
        if page.content == .loadFailed {
            return PageStatusOverlay(symbol: "exclamationmark.triangle",
                                     message: "\(page.sourceTitle) could not be opened")
        }
        return PageStatusOverlay(symbol: "archivebox", message: "\(page.sourceTitle) is not on the shelf")
    }

    /// An activity naming the box and the paper, and the desk it was
    /// dragged from when there is one.
    func activity(for page: PageItem, draggedFromSession sessionID: String?) -> NSUserActivity {
        activityRequests.append(ActivityRequest(pageID: page.id, sessionID: sessionID))
        let activity = NSUserActivity(activityType: "archive.paper.open")
        var userInfo: [AnyHashable: Any] = ["box": page.entry.sourceID, "path": page.entry.key]
        if let sessionID {
            userInfo["desk"] = sessionID
        }
        activity.userInfo = userInfo
        return activity
    }

    /// The level a test set for `kind`, else the default step.
    func initialZoomLevel(for kind: PageCollectionKind) -> Int {
        zoomRequests.append(kind)
        return initialZoomLevels[kind] ?? ZoomLevel.defaultLevel
    }
}
#endif
