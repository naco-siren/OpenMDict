//
//  SourceSummary.swift
//  PadReaderCore
//
//  What a list shows of one source in the library: its title and how far
//  it has come.
//

import Foundation

/// The title and phase of one source, as a list row shows them.
public struct SourceSummary: Sendable, Equatable {
    public let title: String
    public let phase: SourcePhase

    public init(title: String, phase: SourcePhase) {
        self.title = title
        self.phase = phase
    }
}
