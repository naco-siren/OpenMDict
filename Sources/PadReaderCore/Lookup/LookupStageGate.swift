//
//  LookupStageGate.swift
//  PadReaderCore
//
//  Decides, from a row count and one threshold, whether a staged lookup
//  goes on to its next stage.
//
//  Why: a lookup answers a query in stages, cheapest first. The first stage
//  finds the rows that match the query as typed; later stages are slower
//  and only widen the answer (rows reached through a related form of the
//  query, then suggested corrections of it). When the stages run so far
//  have already found enough rows, the later ones would only add noise
//  below a list the reader is already scanning, and cost time on every
//  keystroke. "Enough" is one number, the threshold, which the app picks
//  (a faster device can afford a higher one).
//
//  The three questions an app asks at its stage boundaries are all the same
//  comparison against that number, and they must agree on which side the
//  boundary value falls: a count equal to the threshold is enough. Keeping
//  them in one type keeps them from drifting apart.
//
//  The gate knows nothing about what the stages are, and it never adds
//  counts up. The caller decides which rows count at each boundary (the
//  rows of the first stage alone, or those plus the rows of a later one)
//  and passes the total.
//

import Foundation

public struct LookupStageGate: Equatable, Sendable {

    /// The number of rows that is enough. A count below it is too few; a
    /// count equal to it or above it is enough.
    ///
    /// Any value is accepted. With a threshold of zero or less no count of
    /// rows that can occur is below it, so no further stage is ever wanted
    /// and every count settles early.
    public let threshold: Int

    public init(threshold: Int) {
        self.threshold = threshold
    }

    /// Whether `rowCount` is too few: `rowCount < threshold`. The
    /// comparison is strict, so a count equal to the threshold is not
    /// below it.
    public func isBelowThreshold(_ rowCount: Int) -> Bool {
        rowCount < threshold
    }

    /// Whether the next stage should run:
    /// `rowCount < threshold && !queryIsEmpty`.
    ///
    /// An empty query never wants a further stage, whatever the count:
    /// there is nothing to widen.
    ///
    /// - Parameters:
    ///   - rowCount: The rows found by the stages run so far, as the caller
    ///     counts them at this boundary.
    ///   - queryIsEmpty: Whether the query has no characters at all, as
    ///     `String.isEmpty` says. A query of spaces only is not empty; the
    ///     caller passes `false` for it unless it trims the query itself.
    public func wantsFurtherStage(rowCount: Int, queryIsEmpty: Bool) -> Bool {
        rowCount < threshold && !queryIsEmpty
    }

    /// Whether a lookup that is not yet marked settled should be marked so
    /// now, before its later stages have been considered:
    /// `rowCount >= threshold && !isSettled`.
    ///
    /// With enough rows the later stages will be skipped, so the lookup can
    /// stop showing progress at once instead of waiting for them to decline.
    /// The answer is `false` for a lookup that is already settled, so a
    /// caller that writes its settled state only on `true` writes it at
    /// most once per lookup and never writes it back to unsettled.
    ///
    /// - Parameters:
    ///   - rowCount: The rows of the stage that just reported.
    ///   - isSettled: Whether the lookup is already marked settled.
    public func settlesEarly(rowCount: Int, isSettled: Bool) -> Bool {
        rowCount >= threshold && !isSettled
    }
}
