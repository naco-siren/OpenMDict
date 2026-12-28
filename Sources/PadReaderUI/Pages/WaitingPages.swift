//
//  WaitingPages.swift
//  PadReaderUI
//
//  What becomes of the open pages that wait for their content once their
//  source has been judged: filled from the source's answers, marked as
//  unable to load, marked as having no source, or taken out.
//
//  Why: each outcome has its own rule for which waiting pages it touches.
//  Kept apart from the screen, the rules can be checked on their own, and
//  the fill reads every answer before the list changes, so the list is
//  never held while the provider runs.
//

import Foundation
import PadReaderCore

enum WaitingPages {

    typealias Outcome = PendingPageResolution.Outcome<PageItem>
    typealias Step = PendingPageResolution.Step<PageItem>

    /// Whether `page` still waits for its content.
    static func isWaiting(_ page: PageItem) -> Bool {
        page.content == .pending
    }

    /// What one answer does to a waiting page. Loaded content fills it by
    /// `PageItem.filled(with:)`, which may give it another id. `.notFound`
    /// marks it as having no entry, under the id it waited under. Any other
    /// answer, or none, leaves it waiting.
    static func outcome(for page: PageItem, answer: PageLookupResult?) -> Outcome? {
        guard let answer else { return nil }
        switch answer.content {
        case .loaded:
            return .found(page.filled(with: answer))
        case .notFound:
            var missing = page
            missing.content = .notFound
            return .missing(missing)
        case .pending, .unavailable, .loadFailed:
            return nil
        }
    }

    /// The answers for the waiting pages of `pages`, front to back, one per
    /// waiting page: nil for a page `isEligible` rejects, which is not asked
    /// about, and for an answer that leaves its page waiting. Changes
    /// nothing.
    @MainActor
    static func answers(for pages: [PageItem], where isEligible: (PageItem) -> Bool,
                        provider: any PageContentProvider) -> [Outcome?] {
        pages.filter(isWaiting).map { page in
            guard isEligible(page) else { return nil }
            return outcome(for: page, answer: provider.pageContent(for: page.entry))
        }
    }

    /// Applies `answers`, read by `answers(for:where:provider:)` from this
    /// list as it is, in one resolve pass. Returns whether any page changed.
    /// `onStep` runs while the list is being changed: it must not read or
    /// change the list, so it only collects what it is told, and the caller
    /// acts on that after the call returns.
    static func fill(_ pages: inout OpenPages<PageItem>, with answers: [Outcome?],
                     onStep: (Step) -> Void) -> Bool {
        // The pass visits the waiting pages front to back, once each: the
        // order the answers were read in.
        var next = 0
        return pages.resolvePending(
            id: { $0.id },
            isPending: isWaiting,
            resolve: { _ in
                defer { next += 1 }
                return next < answers.count ? answers[next] : nil
            },
            onStep: onStep)
    }

    /// Marks every page waiting on `sourceID` as unable to load, whatever
    /// its origin, and reports each, front to back. Returns whether any
    /// page changed. `onMarked` runs while the list is being changed, as
    /// `onStep` does in `fill`.
    static func markLoadFailed(_ pages: inout OpenPages<PageItem>, sourceID: String,
                               onMarked: (PageItem) -> Void) -> Bool {
        pages.resolvePending(
            id: { $0.id },
            isPending: isWaiting,
            resolve: { page in
                guard page.entry.sourceID == sourceID else { return nil }
                var failed = page
                failed.content = .loadFailed
                return .missing(failed)
            },
            onStep: { step in
                if let page = markedPage(step) { onMarked(page) }
            })
    }

    /// Marks the pages waiting on `sourceID` that the user opened as having
    /// no source, and reports each: the user asked for them, so they stay
    /// and say why they are empty. Restored pages keep waiting, for
    /// `removeOrphans`. Returns whether any page changed. `onMarked` runs
    /// while the list is being changed, as `onStep` does in `fill`.
    static func markSourceGone(_ pages: inout OpenPages<PageItem>, sourceID: String,
                               onMarked: (PageItem) -> Void) -> Bool {
        pages.resolvePending(
            id: { $0.id },
            isPending: isWaiting,
            resolve: { page in
                guard page.entry.sourceID == sourceID, page.origin == .opened else { return nil }
                var gone = page
                gone.content = .unavailable
                return .missing(gone)
            },
            onStep: { step in
                if let page = markedPage(step) { onMarked(page) }
            })
    }

    /// Takes out every page still waiting on `sourceID` and returns them
    /// front to back.
    static func removeOrphans(_ pages: inout OpenPages<PageItem>, sourceID: String) -> [PageItem] {
        pages.removePages { $0.entry.sourceID == sourceID && isWaiting($0) }
    }

    /// The waiting page a step marked as missing, nil for other steps.
    /// Matching stays in this nonisolated helper: the same match written
    /// inline in main-actor code crashes the Swift 6.3.2 optimizer in
    /// Release builds.
    static func markedPage(_ step: Step) -> PageItem? {
        if case .markedMissing(_, let pending) = step { return pending }
        return nil
    }

    /// A fill step as a log line.
    static func describe(_ step: Step) -> String {
        switch step {
        case .dropped(_, let pending, let resolved):
            return "Waiting page \(pending.entry.key) found \(resolved.entry.key), already shown; dropped"
        case .filled(_, let pending, _):
            return "Loaded waiting page: \(pending.entry.key) from \(pending.entry.sourceID)"
        case .markedMissing(_, let pending):
            return "Key not found: \(pending.entry.key) in \(pending.entry.sourceID)"
        }
    }
}
