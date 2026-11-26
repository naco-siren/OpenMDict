//
//  PageRepush.swift
//  PadReaderCore
//
//  Decides what happens when the reader is asked to open a page whose id
//  is already among the open pages.
//
//  Why: the request carries its own copy of the page, and that copy may
//  know less than the one already open. A request made before the content
//  could be fetched arrives still waiting, while the open page may long
//  since show its content. Taking the newcomer then would throw shown
//  content away and put a waiting page in its place.
//
//  The rule: a newcomer that is still waiting never replaces a page that
//  shows content, nor one that is itself waiting; the open page stays as
//  it is. It does replace a page that was marked
//  missing, so that the content is looked for again. A newcomer that is
//  not waiting always replaces the open page.
//
//  Whichever page is kept, when it is still waiting the caller has to make
//  sure something will resolve it: `needsResolver` says so.
//

import Foundation

public enum PageRepush {

    /// How far a page has come towards showing its content.
    public enum Phase: Sendable, Equatable {
        /// Still waiting for its content.
        case waiting
        /// Shows its content.
        case shown
        /// Its content was looked for and is not there.
        case missing
    }

    /// Which of the two pages stays among the open pages.
    public enum Choice: Sendable, Equatable {
        /// The page already open stays, as it is.
        case keepOpen
        /// The newcomer takes the open page's place.
        case takeNew
    }

    /// The outcome for one request.
    public struct Decision: Sendable, Equatable {
        /// Which page stays.
        public let choice: Choice
        /// Whether the page that stays is still waiting, so that the
        /// caller must arrange for it to be resolved. Arranging it again
        /// for a page that already has a resolver must be harmless.
        public let needsResolver: Bool

        public init(choice: Choice, needsResolver: Bool) {
            self.choice = choice
            self.needsResolver = needsResolver
        }
    }

    /// Decides between the page already open and the newcomer with the
    /// same id.
    ///
    /// | open     | new: waiting       | new: shown | new: missing |
    /// |----------|--------------------|------------|--------------|
    /// | waiting  | keep open, resolve | take new   | take new     |
    /// | shown    | keep open          | take new   | take new     |
    /// | missing  | take new, resolve  | take new   | take new     |
    public static func decide(open: Phase, new: Phase) -> Decision {
        guard new == .waiting else {
            return Decision(choice: .takeNew, needsResolver: false)
        }
        switch open {
        case .waiting:
            return Decision(choice: .keepOpen, needsResolver: true)
        case .shown:
            return Decision(choice: .keepOpen, needsResolver: false)
        case .missing:
            return Decision(choice: .takeNew, needsResolver: true)
        }
    }
}
