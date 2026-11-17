//
//  SourceMetadata.swift
//  PadReaderCore
//
//  What the library knows about an installed source without opening it:
//  enough to list it, name it and tell how it got here.
//
//  Anything a particular kind of source needs beyond this — what files it
//  is made of, how it should be displayed — belongs to the app, which can
//  keep it next to these fields in the same record.
//

import Foundation

public struct SourceMetadata: Identifiable, Hashable, Sendable {

    public let id: String
    /// The name shown to the user; they may have changed it.
    public var displayName: String
    /// The name of the file the source was imported from.
    public let originalFileName: String
    public let importedAt: Date
    public var updatedAt: Date
    /// Size on disk of everything the source consists of, in kilobytes.
    public var sizeInKilobytes: Int64
    /// The app's own code for where the source stands with cloud sync.
    /// Opaque to the framework.
    public var syncStatus: Int16

    public init(
        id: String,
        displayName: String,
        originalFileName: String,
        importedAt: Date,
        updatedAt: Date,
        sizeInKilobytes: Int64 = 0,
        syncStatus: Int16 = 0
    ) {
        self.id = id
        self.displayName = displayName
        self.originalFileName = originalFileName
        self.importedAt = importedAt
        self.updatedAt = updatedAt
        self.sizeInKilobytes = sizeInKilobytes
        self.syncStatus = syncStatus
    }
}
