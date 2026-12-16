import Foundation
import PadReaderUI

extension FakeReferenceDomain {
    /// The archive's wording for its list of flagged papers. Every string
    /// differs from the English defaults, so a test sees which ones the
    /// list used.
    static let savedEntryStrings = SavedEntryListStrings(
        title: "Flagged papers", sortMenu: "Arrange", bySavedDate: "Date flagged",
        byLastOpened: "Last read", byOpenCount: "Times read", ascending: "Oldest first",
        descending: "Newest first", clearAll: "Unflag everything", clearAllMessage: "Every flag goes.",
        remove: "Unflag", removeMessage: { "\($0) in \($1) loses its flag" },
        cancel: "Keep", delete: "Unflag now", emptyTitle: "Nothing flagged",
        emptyMessage: "Flag a paper to keep it here.", sourceUnavailable: "Box missing",
        dateTitle: { "when: \($0)" }, undatedTitle: "Never read")

    /// The archive's wording for its reading log. Every string differs
    /// from the English defaults, so a test sees which ones the list used.
    static let historyStrings = HistoryListStrings(
        title: "Reading log", clearAll: "Empty log", clearAllTitle: "Empty the log?",
        clearAllMessage: "Every reading goes.", delete: "Strike", cancel: "Keep",
        emptyTitle: "Nothing read", emptyMessage: "Read a paper to log it here.",
        sourceUnavailable: "Box missing", dateTitle: { "read: \($0)" })

    /// The archive's wording for its finding desk. Every string differs
    /// from the English defaults, so a test sees which ones the list used.
    static let queryListStrings = QueryListStrings(
        searchPlaceholder: "Ask the archive", backButton: "Desk", clipboardHeader: "In hand",
        pasteToSearch: "Ask for this", pasteFromClipboard: "Ask for what is in hand",
        searching: "Looking through the boxes", noResults: { "No paper for \($0)" },
        noContext: "Pick a shelf", noHistory: { "Nothing read in \($0)" },
        noHistoryMessage: "Read a paper of this shelf.", viewAllHistory: "The whole log",
        dateTitle: { "read: \($0)" })
}
