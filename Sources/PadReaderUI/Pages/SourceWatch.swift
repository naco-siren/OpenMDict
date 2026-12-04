//
//  SourceWatch.swift
//  PadReaderUI
//
//  Watches the sources that waiting pages need, and asks for a decision
//  each time one of them may have changed.
//
//  Why: a page opened before its source can serve it waits, and nothing
//  tells the page when the source becomes ready, fails, leaves the library
//  or is replaced by another instance under the same id. So for every
//  source that pages wait on, the watch listens to the provider's library
//  changes and to the changes of the instance listed now, and on each one
//  asks again about the instance listed at that moment. Changes are taken
//  a main-queue turn after they are sent, so the provider is read after
//  the change is complete.
//
//  The steps of a check keep a waiting page from being forgotten or
//  decided twice:
//  - A check first looks for a page still waiting on the source. When
//    none is left, the watch ends, so a source no page needs is not
//    watched.
//  - It then reads the source listed now. When none is listed, or the
//    instance differs from the one followed, the watch follows the
//    instance listed now: a replaced source is another source, and the
//    earlier instance's changes do not matter.
//  - A decision that ends the wait ends the watch before the owner acts
//    on it. Acting can close pages and so lead the owner to open others,
//    or leave pages waiting on content still to come; either may start a
//    watch on the same source, and that watch must outlive this one.
//  - A new watch checks once soon after it starts, not only after a
//    change, because a source that already lacks the entry, or is already
//    gone, sends no further signal.
//  - A watch started again for pages whose content the provider is still
//    fetching does not check at once, which would only ask again every
//    turn. The provider reports the arrival through the listed instance's
//    changes, so that watch follows the instance from the start.
//  - Such a watch owes the early check until it first checks. A page that
//    asks for the early check meanwhile, such as one the source already
//    lacks, gets one check a main-queue turn later; a watch that does not
//    owe it adds nothing.
//

import Combine
import Foundation
import PadReaderCore

@MainActor
final class SourceWatch {

    /// What the watch keeps for one source.
    private struct Watch {
        /// Checks after each library change.
        var library: AnyCancellable
        /// The instance followed; nil before it is first read and while
        /// none is listed.
        var instance: Int?
        /// Checks after each change of that instance.
        var instanceChanges: AnyCancellable?
        /// Whether the watch owes the early check: it is armed without it
        /// and has not checked since.
        var owesEarlyCheck: Bool
        /// The early check queued for a watch that owed it; it ends with
        /// the watch.
        var queuedChecks: Set<AnyCancellable> = []
    }

    private let provider: any PageContentProvider
    private let isWaiting: @MainActor (String) -> Bool
    private let decided: @MainActor (String, PendingPageSource.Action) -> Void
    private var watches: [String: Watch] = [:]

    /// - Parameters:
    ///   - isWaiting: Whether a page still waits on a source.
    ///   - decided: Receives every decision. A decision other than
    ///     `.keepWaiting` arrives after the watch on that source ended.
    init(provider: any PageContentProvider,
         isWaiting: @escaping @MainActor (String) -> Bool,
         decided: @escaping @MainActor (String, PendingPageSource.Action) -> Void) {
        self.provider = provider
        self.isWaiting = isWaiting
        self.decided = decided
    }

    /// Whether a watch is kept for `sourceID`.
    func isWatching(_ sourceID: String) -> Bool {
        watches[sourceID] != nil
    }

    /// Starts watching `sourceID`. With `checksAtOnce` the first check runs
    /// a main-queue turn later even when nothing changes. Without it the
    /// watch asks for no decision on its own: it follows the instance
    /// listed now, so that instance's next change, or a library change,
    /// wakes it. That is for pages whose provider has their content in hand
    /// and reports its arrival.
    ///
    /// When a watch is kept for `sourceID` already, a call with
    /// `checksAtOnce` on a watch armed without it that has not checked
    /// since queues one check a main-queue turn later; every other call
    /// adds nothing.
    func watch(_ sourceID: String, checksAtOnce: Bool = true) {
        if var kept = watches[sourceID] {
            guard checksAtOnce, kept.owesEarlyCheck else { return }
            kept.owesEarlyCheck = false
            Just(())
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.check(sourceID) }
                .store(in: &kept.queuedChecks)
            watches[sourceID] = kept
            return
        }
        let changes = checksAtOnce
            ? provider.libraryChanges.prepend(()).eraseToAnyPublisher()
            : provider.libraryChanges
        let library = changes
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.check(sourceID) }
        var watch = Watch(library: library, instance: nil, instanceChanges: nil,
                          owesEarlyCheck: !checksAtOnce)
        if !checksAtOnce, let listed = provider.listedSource(sourceID) {
            watch.instance = listed.instance
            watch.instanceChanges = followChanges(of: sourceID)
        }
        watches[sourceID] = watch
    }

    /// Ends every watch.
    func stopAll() {
        watches.removeAll()
    }

    /// Decides for the pages waiting on `sourceID`, by the steps above.
    func check(_ sourceID: String) {
        guard var watch = watches[sourceID] else { return }
        guard isWaiting(sourceID) else {
            watches.removeValue(forKey: sourceID)
            return
        }
        let listed = provider.listedSource(sourceID)
        watch.owesEarlyCheck = false
        if listed == nil || listed?.instance != watch.instance {
            watch.instance = listed?.instance
            watch.instanceChanges = listed.map { _ in followChanges(of: sourceID) }
        }
        watches[sourceID] = watch
        let action = PendingPageSource.decide(
            source: listed?.readiness,
            expected: listed == nil && provider.isSourceExpected(sourceID))
        if action != .keepWaiting {
            watches.removeValue(forKey: sourceID)
        }
        decided(sourceID, action)
    }

    /// Checks `sourceID` after each change of the instance listed now.
    private func followChanges(of sourceID: String) -> AnyCancellable {
        provider.sourceChanges(of: sourceID)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.check(sourceID) }
    }
}
