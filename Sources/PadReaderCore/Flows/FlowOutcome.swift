//
//  FlowOutcome.swift
//  PadReaderCore
//
//  What a management screen reports back to the shell.
//
//  A screen never navigates the shell itself. It reports an outcome, and the
//  shell handles it by the role of the screen that sent it, so each layout
//  can respond in its own way.
//

import Foundation

/// An event a management screen reports to the shell that shows it.
public enum FlowOutcome: Hashable, Sendable {
    /// A source with identifier `id` was added to the library, which ends
    /// the work that `workStarted` began. The shell goes on once its sign of
    /// that work is gone, so a screen reports `workStarted` first even when
    /// adding takes no time; without it nothing follows.
    case sourceAdded(id: String)
    /// The details of the source with identifier `id` were saved.
    case sourceEdited(id: String)
    /// The source with identifier `id` was removed from the library.
    case sourceDeleted(id: String)

    /// A collection with identifier `id` was created.
    case collectionCreated(id: String)
    /// The collection with identifier `id` changed and stays on screen.
    case collectionChanged(id: String)
    /// The collection with identifier `id` was deleted.
    case collectionDeleted(id: String)

    /// Sets up the other column with the slot without navigating to it.
    case prepareSecondary(FlowSlot)
    /// Sets up the other column and navigates to it. The shell decides
    /// whether to present the slot, because the other column may already
    /// show it.
    case showSecondary(FlowSlot)

    /// Long-running work started; the shell shows `message` while it runs.
    case workStarted(message: String)
    /// Long-running work failed; `message` describes why, when known. The
    /// shell only stops showing the work. The screen that reports this tells
    /// the user why.
    case workFailed(message: String?)

    /// The screen is done and asks the shell to leave it.
    case dismissed
}
