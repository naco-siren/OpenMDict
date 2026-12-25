//
//  FlowRole.swift
//  PadReaderCore
//
//  The job a management screen does for the shell.
//
//  A shell keeps one cached screen per role and routes every outcome by the
//  role of the screen that sent it. The framework declares the roles its
//  shells use; an app declares its own roles as static members in an
//  extension. Roles compare by raw value, so an app role needs a raw value
//  that no built-in role uses.
//

import Foundation

/// The job a management screen does, such as editing a source's details or
/// a collection's members.
///
/// Raw values identify roles across the app and the framework, so the
/// built-in ones never change.
public struct FlowRole: RawRepresentable, Hashable, Sendable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public init(_ rawValue: String) {
        self.init(rawValue: rawValue)
    }

    /// Adds a source or shows one source's details.
    public static let sourceInfo = FlowRole("sourceInfo")
    /// Shows and edits the files that belong to one source, beside its
    /// details. The shell asks for this screen in any case, so an app whose
    /// sources have no such files makes a blank one for it.
    public static let attachments = FlowRole("attachments")
    /// Creates a collection or shows one collection's details.
    public static let collectionInfo = FlowRole("collectionInfo")
    /// Picks or orders the sources that belong to a collection.
    public static let collectionMembers = FlowRole("collectionMembers")
}
