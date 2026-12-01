//
//  PendingPageSource.swift
//  PadReaderCore
//
//  Decides what becomes of the pages that wait on one source, each time
//  that source may have changed.
//
//  Why: a page opened before its source could serve it waits. The source
//  can then become ready, fail to open, leave the collection, or be
//  replaced by another object under the same id, and the collection may
//  be empty, or not read yet, when the page starts to wait. A page whose
//  wait nothing can end stays a waiting page for good. So the caller asks
//  again on every change it can observe, always about the source the
//  collection holds now, and every answer either ends the wait or keeps
//  it for a reason that can still change.
//
//  The type holds no state and watches nothing.
//

import Foundation

public enum PendingPageSource {

    /// How far a source that is in the collection has come.
    public enum Readiness: Sendable, Equatable {
        /// Still opening. It will become ready or fail.
        case opening
        /// Can serve content.
        case ready
        /// Opening it failed, and nothing will try again on its own.
        case failed
    }

    /// What to do with the pages that wait on the source.
    public enum Action: Sendable, Equatable {
        /// Keep them waiting, and ask again on the next change.
        case keepWaiting
        /// Look each one up now: fill it, or mark it missing.
        case resolve
        /// Mark each one as unable to load. A later request to open one
        /// of them may try again.
        case giveUp
        /// The source is not coming. End each page's wait without
        /// content: the caller takes a page out, or keeps it and shows
        /// that its source is gone. A later request to open a kept page
        /// may try again.
        case sourceGone
    }

    /// Decides for the pages waiting on one source. Every action but
    /// `keepWaiting` leaves no page waiting on it.
    ///
    /// | source in the collection | expected | action       |
    /// |--------------------------|----------|--------------|
    /// | opening                  | any      | keep waiting |
    /// | ready                    | any      | resolve      |
    /// | failed                   | any      | give up      |
    /// | none                     | yes      | keep waiting |
    /// | none                     | no       | source gone  |
    ///
    /// - Parameters:
    ///   - source: The readiness of the source the collection holds under
    ///     the pages' source id now, or `nil` when it holds none. Pass the
    ///     source held now, never one remembered from an earlier call: a
    ///     source that was replaced is a different source.
    ///   - expected: Whether a source missing from the collection may
    ///     still join it, for example because the collection has not been
    ///     read yet or because the caller's records still know it.
    ///     Ignored when `source` is not `nil`, so a caller may skip
    ///     working it out then.
    public static func decide(source: Readiness?, expected: Bool) -> Action {
        switch source {
        case .opening?: return .keepWaiting
        case .ready?: return .resolve
        case .failed?: return .giveUp
        case nil: return expected ? .keepWaiting : .sourceGone
        }
    }
}
