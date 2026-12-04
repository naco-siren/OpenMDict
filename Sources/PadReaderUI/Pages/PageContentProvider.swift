//
//  PageContentProvider.swift
//  PadReaderUI
//
//  Where pages get their content: the sources the library lists now,
//  whether a source it does not list may still join it, an entry's
//  content, and the entry a selection in a page leads to.
//
//  Why: every path that opens a page asks the same questions, so one
//  object the app supplies answers them, and the page is built here once.
//  Answers are synchronous on the main actor, so an open stays one step:
//  the page is in the list before the caller records or shows anything. A
//  source that fetches content later answers `.pending`, and the page
//  waits until the provider reports the content's arrival and a resolver
//  asks again.
//

import Combine
import Foundation
import PadReaderCore

/// A source the library lists now: what opening a page and watching a
/// waiting page read about it.
public struct ListedSource: Hashable, Sendable {

    /// The source's display name, as its pages show it.
    public let title: String

    /// Which instance of the source is listed: the same value on every
    /// call while the same instance stays listed, and a new value whenever
    /// a different instance is listed. A change to the same instance, such
    /// as reopening it in place, is reported through
    /// `PageContentProvider.sourceChanges(of:)` instead. Values compare only
    /// within one provider.
    public let instance: Int

    /// How far the listed instance has come towards serving content.
    public let readiness: PendingPageSource.Readiness

    public init(title: String, instance: Int, readiness: PendingPageSource.Readiness) {
        self.title = title
        self.instance = instance
        self.readiness = readiness
    }
}

/// The app's content, as the paths that open pages ask for it.
///
/// Answers are read synchronously on the main actor, so they should be
/// cheap. The answer contract:
/// - An answer's content is `.loaded`, `.pending` or `.notFound`.
///   `.unavailable` and `.loadFailed` are never answers: they describe a
///   source, and whatever decides waiting pages (`PendingPageSource`) gives
///   them.
/// - `nil` means the source cannot answer now; whatever decides waiting
///   pages decides this page too. `.pending` means the provider has the
///   request in hand and reports, through `sourceChanges(of:)`, when the
///   content is there; a later call then answers with it. Asked again for
///   an entry it is already fetching, it answers `.pending` without
///   starting a second fetch: every check and every arrival asks again for
///   every waiting page of the source. The page waits: on each change the
///   caller observes, `PendingPageSource` decides the waiting pages, and
///   when it says `.resolve` the caller asks for the content again; an
///   answer still `.pending` keeps the page waiting.
/// - An answer may start fetching content, but it must not change the open
///   pages or notify observers synchronously.
/// - A direct answer carries the entry asked for. An answer that carries
///   another entry opens that entry's page, labelled with `resolvedFrom`
///   after a loose match and unlabelled otherwise.
/// - A `.notFound` answer from `pageContent(for:)` is direct: it carries
///   the entry asked for and no `resolvedFrom`, so a resolver that fills
///   the waiting page with it through `PageItem.filled(with:)` keeps the
///   page's id, and a missing page never appears under another id.
///
/// `listedSource(_:)` gives what `PendingPageSource` decides from, the
/// listed instance's readiness, and `isSourceExpected(_:)` gives its
/// `expected` for a source that is not listed.
@MainActor
public protocol PageContentProvider {

    /// The source listed under `sourceID` now, or nil when none is.
    func listedSource(_ sourceID: String) -> ListedSource?

    /// Whether a source the library does not list may still join it, for
    /// example before the library has been read. Asked only about a source
    /// that is not listed.
    func isSourceExpected(_ sourceID: String) -> Bool

    /// Emits after each change that can list, unlist or replace a source,
    /// or change whether a source that is not listed is expected. Never on
    /// subscription. It may emit before the change can be read: a page
    /// container receives it a main-queue turn later and asks again then.
    var libraryChanges: AnyPublisher<Void, Never> { get }

    /// Emits after each change of the instance listed under `sourceID` when
    /// this is called: its readiness, or the arrival of content it answered
    /// `.pending` for. Never on subscription. It may emit before the change
    /// can be read; a page container receives it a main-queue turn later.
    /// It may go on emitting after another instance is listed; a page
    /// container then rereads the listing and follows the new instance.
    /// When nothing is listed, it returns a publisher that never emits.
    /// Report the arrival of content from the main actor, after the answer
    /// that said `.pending` returned.
    func sourceChanges(of sourceID: String) -> AnyPublisher<Void, Never>

    /// The content of `entry`, by the answer contract above. After a loose
    /// match the answer carries the entry found and `resolvedFrom` set to
    /// `entry.key`.
    func pageContent(for entry: EntryReference) -> PageLookupResult?

    /// The entry that `text`, selected in a page of `sourceID`, leads to in
    /// that source, or nil when it leads nowhere there. The answer carries
    /// the entry found; `resolvedFrom` is `text` when the source matched it
    /// loosely.
    func resolveSelection(_ text: String, inSource sourceID: String) -> PageLookupResult?
}

@MainActor
extension PageContentProvider {

    /// The page to open for `entry`, of the source titled `sourceTitle`.
    ///
    /// Content the source has now (`.loaded`) fills the page through
    /// `PageItem.filled(with:)`: a direct answer fills it in place, and an
    /// answer under another entry gives that entry's page, labelled with
    /// `resolvedFrom` after a loose match.
    ///
    /// Any other answer leaves the page waiting under `entry`'s id. A
    /// `.pending` direct answer still gives the page its title. A `.pending`
    /// answer under another entry is not taken: it would put a waiting page
    /// under another id, where a caller that follows links puts it in place
    /// of the page open under that id without weighing the two. A
    /// `.notFound` answer leaves the page waiting too, so that a missing page
    /// is decided in one place: the caller arranges a resolver, which must
    /// check the page once soon after it is arranged, not only on a later
    /// change, because a source that already has no entry gives no further
    /// signal.
    public func page(for entry: EntryReference, sourceTitle: String) -> PageItem {
        var waiting = PageItem(entry: entry, sourceTitle: sourceTitle)
        guard let answer = pageContent(for: entry) else { return waiting }
        // `html` is non-nil exactly for loaded content; the content is not
        // matched inline in main-actor code.
        if answer.content.html != nil {
            return waiting.filled(with: answer)
        }
        if answer.content == .pending, answer.resolvedFrom == nil, answer.entry == entry {
            waiting.title = answer.title
        }
        return waiting
    }

    /// The page that `text`, selected in a page of `sourceID`, leads to: the
    /// entry the answer carries, with the answer's title, content and label,
    /// under the listed source's title. nil when the source is not listed
    /// (it is then not asked), the selection leads nowhere, or the answer is
    /// `.notFound`.
    public func page(forSelection text: String, inSource sourceID: String) -> PageItem? {
        guard let source = listedSource(sourceID),
              let answer = resolveSelection(text, inSource: sourceID),
              answer.content != .notFound else { return nil }
        return PageItem(entry: answer.entry, sourceTitle: source.title, title: answer.title,
                        content: answer.content, resolvedFrom: answer.resolvedFrom)
    }
}
