//
//  PageLookupResult.swift
//  PadReaderCore
//
//  What a source answers when asked for an entry, and how a page waiting
//  for that entry takes the answer.
//
//  Why: a source may answer under another entry than the one asked for,
//  because it matched the request loosely or keeps the entry under another
//  key. The page then shows the entry the answer names, under that entry's
//  id, and after a loose match its header says what was asked for. Keeping
//  the rule next to the page model gives every path that fills a page the
//  same renaming, and no path can fill a page with content that belongs to
//  another entry.
//

import Foundation

/// A source's answer for one entry.
public struct PageLookupResult: Hashable, Sendable {

    /// The entry the content belongs to: the entry asked for, or the entry
    /// the source answers with instead.
    public let entry: EntryReference

    /// A title the source gives the entry, when it differs from the key;
    /// `nil` shows the key.
    public let title: String?

    /// `.loaded` when the source has the content now, `.notFound` when it
    /// has no entry under the key, `.pending` when the content comes later.
    /// Which states an answer may carry is the content provider's answer
    /// contract.
    public let content: PageContent

    /// What was asked for, when the source found the entry by a loose
    /// match; `nil` otherwise. A page shows it as "asked → title".
    public let resolvedFrom: String?

    public init(entry: EntryReference, title: String? = nil, content: PageContent,
                resolvedFrom: String? = nil) {
        self.entry = entry
        self.title = title
        self.content = content
        self.resolvedFrom = resolvedFrom
    }
}

extension PageItem {

    /// This page with `result`'s content.
    ///
    /// A direct answer for this page's entry (`resolvedFrom` is `nil` and
    /// `result.entry` is `entry`) fills the page in place: its id, entry,
    /// source title, label and origin stay, the content is replaced, and a
    /// title the answer gives replaces the page's.
    ///
    /// Any other answer gives the page of `result.entry`, with the answer's
    /// title and content, labelled with `result.resolvedFrom`; the source
    /// title and origin carry over. The label, not a comparison of keys,
    /// marks a loose match, so an answer under another entry without one
    /// gives an unlabelled page. Either way the page names the entry whose
    /// content it shows. The new page may have another id, so a caller that
    /// keeps one page per id checks for a page already open under it.
    public func filled(with result: PageLookupResult) -> PageItem {
        guard result.resolvedFrom != nil || result.entry != entry else {
            var filled = self
            filled.content = result.content
            if let title = result.title { filled.title = title }
            return filled
        }
        return PageItem(entry: result.entry, sourceTitle: sourceTitle, title: result.title,
                        content: result.content, resolvedFrom: result.resolvedFrom, origin: origin)
    }
}
