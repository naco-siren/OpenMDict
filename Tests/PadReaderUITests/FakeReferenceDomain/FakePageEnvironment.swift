#if os(iOS)
import Foundation
import UIKit
import PadReaderCore
@testable import PadReaderUI

// The fake domain's page environment: the archive's documents and
// placeholders, and what it records about papers. Both note every request,
// so tests see what a page read and rendered.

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

/// The archive's records about papers, noting every read.
@MainActor
final class FakePageAnnotations: PageAnnotations {

    enum Read: Equatable {
        case bookmark(EntryReference)
        case openCount(EntryReference)
        case enhance(String)
    }

    var bookmarked: Set<EntryReference> = []
    /// The archive keeps no open counter, so every count is nil and the row
    /// hidden unless a test sets one.
    var openCounts: [EntryReference: Int] = [:]
    var strengths: [String: EnhanceDarkModeStrength] = [:]

    private(set) var reads: [Read] = []

    func resetReads() {
        reads = []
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
}

/// The archive's page environment, noting every document it renders and
/// every address and placeholder it is asked for, by page id.
@MainActor
final class FakePageEnvironment: PageEnvironment {

    enum Render: Equatable {
        case pending(id: String, style: UIUserInterfaceStyle)
        case loaded(id: String, html: String, css: String?, style: UIUserInterfaceStyle)
        case notFound(id: String, style: UIUserInterfaceStyle)
    }

    let fakeAnnotations = FakePageAnnotations()

    private(set) var renders: [Render] = []
    private(set) var baseURLRequests: [String] = []
    private(set) var statusRequests: [String] = []

    func resetRecords() {
        renders = []
        baseURLRequests = []
        statusRequests = []
    }

    var annotations: any PageAnnotations { fakeAnnotations }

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
}
#endif
