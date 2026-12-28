//
//  SourcePhase.swift
//  PadReaderCore
//
//  How far a source in the library has come, as lists of sources show it.
//
//  Why not `PendingPageSource.Readiness`: a page that waits only needs to
//  know whether its wait can end, so everything before ready is one case
//  there. A list draws the steps apart: a source that is being opened has a
//  spinner, and one whose description is known already offers its details.
//

import Foundation

/// How far a source in the library has come towards serving content.
public enum SourcePhase: Sendable, Equatable {
    /// It is not open.
    case unloaded
    /// It is being opened.
    case loading
    /// Its description has been read, so it has its name. It serves no
    /// content yet.
    case described
    /// It serves content.
    case ready
    /// Opening it failed.
    case failed
}
