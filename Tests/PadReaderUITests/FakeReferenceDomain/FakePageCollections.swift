#if os(iOS)
import Foundation
import PadReaderCore
@testable import PadReaderUI

// The fake domain's open pages and the delegates that note what the page
// collections report.

extension FakeReferenceDomain {

    /// Four open papers from both boxes, each with `content`. Their ids
    /// differ: two letters share a key, so only one of them is open.
    static func openPages(content: PageContent = .loaded(html: "Dear sir", css: nil)) -> [PageItem] {
        [
            page(letters.papers[2], in: letters, content: content),
            page(letters.papers[0], in: letters, content: content),
            page(ledgers.papers[0], in: ledgers, content: content),
            page(ledgers.papers[1], in: ledgers, content: content),
        ]
    }
}

/// Notes every call the page grid makes to its delegate, in order.
@MainActor
final class FakePageGridDelegate: PageGridViewControllerDelegate {

    enum Call: Equatable {
        case close(PageItem)
        case focus(PageItem)
        case search(selection: String, sourceID: String)
        case newWindow(PageItem)
        case followLink(key: String, fragment: String?, sourceID: String)
        case interceptedLink(url: URL, scheme: String, pageID: String)
    }

    private(set) var calls: [Call] = []

    func reset() {
        calls = []
    }

    func pageGrid(_ grid: PageGridViewController, didClose page: PageItem) {
        calls.append(.close(page))
    }

    func pageGrid(_ grid: PageGridViewController, didRequestFocusOn page: PageItem) {
        calls.append(.focus(page))
    }

    func pageGrid(_ grid: PageGridViewController, didRequestSearchFor selection: String, inSource sourceID: String) {
        calls.append(.search(selection: selection, sourceID: sourceID))
    }

    func pageGrid(_ grid: PageGridViewController, didRequestNewWindowFor page: PageItem) {
        calls.append(.newWindow(page))
    }

    func pageGrid(_ grid: PageGridViewController, didFollowLinkToEntry key: String, fragment: String?, inSource sourceID: String) {
        calls.append(.followLink(key: key, fragment: fragment, sourceID: sourceID))
    }

    func pageGrid(_ grid: PageGridViewController, didInterceptLink url: URL, scheme: String, on page: PageItem) {
        calls.append(.interceptedLink(url: url, scheme: scheme, pageID: page.id))
    }
}
#endif
