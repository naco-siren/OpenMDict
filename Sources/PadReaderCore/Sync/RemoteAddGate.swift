//
//  RemoteAddGate.swift
//  PadReaderCore
//
//  Decides what to do with a content source that another device announced
//  (its metadata row has synced) but that is not loaded on this device:
//  load what is already on disk, fetch it from the cloud, or leave it alone
//  for now.
//
//  Why two steps. A folder on disk normally means "installed, just load
//  it". A folder that is incomplete is either an import still in progress
//  (leave it alone) or the leftovers of one that was killed half way. Such
//  leftovers would count as "installed" forever and block the fetch, so
//  they have to be cleared — and they are cleared whether or not a fetch
//  can start right now, which is why the local question (`local`) is asked
//  and acted on before the fetch question (`fetch`).
//
//  Why three fetch guards. A source whose originating device has not
//  finished uploading has no cloud record yet, so asking for it only
//  produces "record not found" errors. A source that is already being
//  transferred must not be fetched twice. A source whose last fetch failed
//  is retried only after its backoff has elapsed, so a persistent failure
//  does not turn every remote-change pass into another attempt.
//
//  Every predicate after the first is an autoclosure: it may touch the file
//  system or shared state, so it is evaluated only when the answer depends
//  on it, at most once, in the documented order.
//

import Foundation

public enum RemoteAddGate {

    // MARK: - Step 1: what is on disk

    /// What the local folder of a not-yet-loaded source calls for.
    public enum LocalDecision: Equatable, Sendable {
        /// The folder holds a complete source: load it. Nothing is fetched.
        case loadLocal
        /// The folder is incomplete and abandoned: remove it, then ask
        /// `fetch(...)` whether to fetch the source now.
        case clearLeftoversThenConsiderFetch
        /// Nothing is on disk: ask `fetch(...)` whether to fetch the source
        /// now.
        case considerFetch
        /// The folder is incomplete but may still be written to (an import
        /// in progress): do nothing in this pass.
        case skip

        /// `true` when the caller should go on to `fetch(...)`.
        public var considersFetch: Bool {
            switch self {
            case .clearLeftoversThenConsiderFetch, .considerFetch: return true
            case .loadLocal, .skip: return false
            }
        }
    }

    /// Classifies the local state of a source that has a metadata row but is
    /// not loaded.
    ///
    /// Evaluation order: `folderExists` is already known; `isComplete` is
    /// evaluated only when the folder exists; `isAbandoned` only when the
    /// folder exists and is not complete. Each is evaluated at most once.
    ///
    /// - Parameters:
    ///   - folderExists: The source's folder exists on this device.
    ///   - isComplete: The folder holds everything needed to load the source.
    ///   - isAbandoned: The incomplete folder has been untouched for long
    ///     enough that no import can still be writing to it.
    public static func local(
        folderExists: Bool,
        isComplete: @autoclosure () -> Bool,
        isAbandoned: @autoclosure () -> Bool
    ) -> LocalDecision {
        guard folderExists else { return .considerFetch }
        if isComplete() { return .loadLocal }
        return isAbandoned() ? .clearLeftoversThenConsiderFetch : .skip
    }

    // MARK: - Step 2: whether to fetch now

    /// Whether a source with nothing usable on disk should be fetched now.
    public enum FetchDecision: Equatable, Sendable {
        /// Start the fetch.
        case fetch
        /// The cloud has no copy yet (the originating device has not
        /// finished uploading, or the upload failed or was never possible).
        case notUploadedYet
        /// A transfer of this source is already running.
        case transferInFlight
        /// The last fetch failed and its retry time has not come yet.
        case backingOff
    }

    /// Decides whether to fetch a source that `local(...)` said to consider
    /// fetching.
    ///
    /// Evaluation order: `isRecoverableFromCloud` is already known;
    /// `transferInFlight` is evaluated only when the source is recoverable;
    /// `backingOff` only when it is recoverable and no transfer is in
    /// flight. Each is evaluated at most once.
    ///
    /// - Parameters:
    ///   - isRecoverableFromCloud: The source's sync status says its files
    ///     are in the cloud. A source with no known status is not.
    ///   - transferInFlight: A fetch of this source is already running.
    ///   - backingOff: A previous fetch failed and must not be retried yet
    ///     (see `isBackingOff(retryAfter:now:)`).
    public static func fetch(
        isRecoverableFromCloud: Bool,
        transferInFlight: @autoclosure () -> Bool,
        backingOff: @autoclosure () -> Bool
    ) -> FetchDecision {
        guard isRecoverableFromCloud else { return .notUploadedYet }
        guard !transferInFlight() else { return .transferInFlight }
        if backingOff() { return .backingOff }
        return .fetch
    }

    /// Whether a failed fetch is still inside its backoff window.
    ///
    /// The window is open strictly before `retryAfter`: at exactly
    /// `retryAfter` the fetch may be retried. A source with no recorded
    /// failure (`nil`) is never backing off.
    ///
    /// - Parameters:
    ///   - retryAfter: Earliest time the next attempt is allowed, if a
    ///     failure is recorded.
    ///   - now: Current time (injected for tests).
    public static func isBackingOff(retryAfter: Date?, now: Date) -> Bool {
        guard let retryAfter else { return false }
        return retryAfter > now
    }
}
