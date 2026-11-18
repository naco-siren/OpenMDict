//
//  ResourceAddDecision.swift
//  PadReaderCore
//
//  Decides whether a file the reader picked may be added to a content
//  source as one more resource of a given kind (for example a style sheet,
//  a script or a font), given the resources of that kind the source
//  already lists.
//
//  Why two refusals. Each listed resource has a file name and a digest of
//  its bytes. Adding the same bytes a second time gains nothing, under
//  whatever name they arrive, so that is refused first. A file with new
//  bytes but a name that is already taken cannot be stored next to the
//  listed one, so it is refused separately: the caller can tell
//  the two apart and, for a taken name, knows which stored content is in
//  the way.
//
//  Why the order matters. A file that matches a listed resource in both
//  name and content is a duplicate, not a name conflict. A file whose
//  content matches one listed resource and whose name matches another is
//  also a duplicate. The content question is always asked first.
//
//  The decision reads the list it is given and nothing else. Loading that
//  list, computing the digest, copying the file and recording the new
//  resource stay with the caller.
//

import Foundation

/// What to do with a file offered as a new resource of one kind.
public enum ResourceAddDecision: Equatable, Sendable {
    /// No listed resource has the incoming digest or the incoming name:
    /// the file may be copied in and listed.
    case accept
    /// A listed resource already has the incoming digest. Its name may or
    /// may not be the incoming name.
    case duplicateContent
    /// No listed resource has the incoming digest, but one has the
    /// incoming name. `existingHash` is the digest of the first listed
    /// resource with that name.
    case nameConflict(existingHash: String)

    /// Decides whether a file may be added next to the listed resources.
    ///
    /// The checks run in this order and the first that applies wins:
    ///
    /// 1. If any element of `existing` has a `hash` equal to
    ///    `incomingHash`, the result is `.duplicateContent`.
    /// 2. Otherwise, if any element of `existing` has a `fileName` equal to
    ///    `incomingName`, the result is `.nameConflict`, carrying the
    ///    `hash` of the first such element in list order.
    /// 3. Otherwise the result is `.accept`.
    ///
    /// Both comparisons are `String` equality: case-sensitive, and two
    /// strings that differ only in how an accented character is composed
    /// are equal. Nothing is trimmed, lowercased or otherwise normalised,
    /// and an empty string is compared like any other, so an empty
    /// `incomingHash` is a duplicate of a listed resource whose `hash` is
    /// empty.
    ///
    /// `existing` may hold several elements with the same name or the same
    /// digest; only the first match of each check is looked at.
    ///
    /// - Parameters:
    ///   - existing: The resources of this kind the source already lists,
    ///     in list order.
    ///   - incomingName: File name the new resource would be stored under.
    ///   - incomingHash: Digest of the new file's bytes, in the same form
    ///     as the listed ones.
    public static func decide(
        existing: [(fileName: String, hash: String)],
        incomingName: String,
        incomingHash: String
    ) -> ResourceAddDecision {
        if existing.contains(where: { $0.hash == incomingHash }) {
            return .duplicateContent
        }
        if let sameName = existing.first(where: { $0.fileName == incomingName }) {
            return .nameConflict(existingHash: sameName.hash)
        }
        return .accept
    }
}
