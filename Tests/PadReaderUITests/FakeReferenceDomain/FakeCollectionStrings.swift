import Foundation
import PadReaderUI

extension FakeReferenceDomain {
    /// The archive's grid and pager wording. Every string differs from the
    /// English defaults, so a test sees which ones a screen used.
    static let collectionStrings = PageCollectionStrings(
        emptyMessage: "Pick a paper from a box", bookmark: "Flag paper", removeBookmark: "Unflag paper",
        enhanceDarkMode: "Darken paper", findInPage: "Search paper", openInNewWindow: "Open on another desk",
        close: "Put back", removeBookmarkTitle: "Unflag?",
        removeBookmarkMessage: { "\($0) in \($1) loses its flag" },
        cancel: "Keep flag", delete: "Unflag")
    static let collectionSymbols = PageCollectionSymbols(empty: "archivebox", preview: "doc.richtext")
}
