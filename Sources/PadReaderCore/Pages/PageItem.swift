//
//  PageItem.swift
//  PadReaderCore
//
//  One open page: the entry it shows, the state of its content, and the
//  bookkeeping the open-page list needs.
//
//  The page is plain data. Equality is what the open-page list relies on
//  to close a page or refuse a duplicate, so it covers what the page shows
//  and leaves out what is only bookkeeping or display decoration.
//

import Foundation

/// How far a page has come towards showing its content.
public enum PageContent: Hashable, Sendable {
    /// The source is not ready yet; the content comes later.
    case pending
    /// The content is available.
    case loaded(html: String, css: String?)
    /// The source is ready but has no entry under the key.
    case notFound
    /// The source is not present on this device.
    case unavailable
    /// The source could not be opened.
    case loadFailed

    /// The page body when the content is loaded, otherwise `nil`.
    public var html: String? {
        if case .loaded(let html, _) = self { return html }
        return nil
    }

    /// The page's own style sheet when the content is loaded and has one,
    /// otherwise `nil`.
    public var css: String? {
        if case .loaded(_, let css) = self { return css }
        return nil
    }
}

/// Why a page is open. Only the rule for a source that is not present
/// reads it: a page the user opened in this session stays to say so,
/// while one read back from saved state closes.
public enum PageOrigin: Hashable, Sendable {
    /// Opened by the user in this session, from any entry point.
    case opened
    /// Read back from saved state at launch.
    case restored
}

/// One open page.
public struct PageItem: Identifiable, Hashable, Sendable {

    /// Fixed at init from the entry; see `pageID(sourceID:key:)`.
    public let id: String

    /// The entry the page is of. Saved state and per-entry records are kept
    /// under its key.
    public let entry: EntryReference

    /// The display name of the source the entry belongs to.
    public let sourceTitle: String

    /// A title the source gives the entry, when it differs from the key.
    /// `nil` shows the key. Left out of `==`; see there.
    public var title: String?

    /// How far the page has come towards showing its content.
    public var content: PageContent

    /// What was asked for when the source found this page under another
    /// key; `nil` for a direct hit. Shown as "asked → title" in the header.
    public let resolvedFrom: String?

    /// Why the page is open. Left out of `==`; see there.
    public var origin: PageOrigin

    public init(
        entry: EntryReference,
        sourceTitle: String,
        title: String? = nil,
        content: PageContent = .pending,
        resolvedFrom: String? = nil,
        origin: PageOrigin = .opened
    ) {
        self.id = Self.pageID(sourceID: entry.sourceID, key: entry.key)
        self.entry = entry
        self.sourceTitle = sourceTitle
        self.title = title
        self.content = content
        self.resolvedFrom = resolvedFrom
        self.origin = origin
    }

    /// The id of the page for `key` in the source `sourceID`. Saved state
    /// and continuation records carry it, so its format never changes.
    public static func pageID(sourceID: String, key: String) -> String {
        "\(sourceID):\(key)"
    }

    /// The header title: the title or else the key, prefixed with
    /// "asked → " when the page was found under another key.
    public var displayTitle: String {
        resolvedFrom.map { "\($0) → \(title ?? entry.key)" } ?? (title ?? entry.key)
    }

    // Equality and hashing leave out `origin` and `title`. The origin is
    // bookkeeping: it says why a page is open, not what it shows. The title
    // is display data derived from the source for the same entry. Lookups
    // by equality must still find a copy made before either changed: a view
    // that refreshes its copy of a page only when the content changes, and
    // closing a page or refusing a duplicate preload, compare in every
    // other field.
    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id && lhs.entry == rhs.entry && lhs.sourceTitle == rhs.sourceTitle
            && lhs.content == rhs.content && lhs.resolvedFrom == rhs.resolvedFrom
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(entry)
        hasher.combine(sourceTitle)
        hasher.combine(content)
        hasher.combine(resolvedFrom)
    }
}
