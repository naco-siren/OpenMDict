//
//  FlowSlot.swift
//  PadReaderCore
//
//  What a management screen is asked to show.
//
//  A slot names the role of the screen it is meant for, the kind of content
//  to show and the payload that content needs. The static constructors set
//  the role together with the kind, so a slot built through them always
//  reaches the screen that can show it.
//

import Foundation

/// The content a management screen is asked to show.
public struct FlowSlot: Hashable, Sendable {

    /// What the screen shows, such as an empty state or one collection's
    /// details.
    ///
    /// Raw values identify kinds across the app and the framework, so the
    /// built-in ones never change. An app declares its own kinds as static
    /// members in an extension.
    public struct Kind: RawRepresentable, Hashable, Sendable {
        public let rawValue: String

        public init(rawValue: String) {
            self.rawValue = rawValue
        }

        public init(_ rawValue: String) {
            self.init(rawValue: rawValue)
        }

        /// The form that adds a source, optionally starting from a file.
        public static let addSource = Kind("addSource")
        /// One source's details.
        public static let sourceDetail = Kind("sourceDetail")
        /// The files that belong to one source.
        public static let attachments = Kind("attachments")
        /// The form that creates a collection.
        public static let newCollection = Kind("newCollection")
        /// One collection's details.
        public static let collectionDetail = Kind("collectionDetail")
        /// The details of the collection that holds every source.
        public static let defaultCollectionDetail = Kind("defaultCollectionDetail")
        /// The member picker for a collection that is still being created.
        public static let newCollectionMembers = Kind("newCollectionMembers")
        /// The member picker for an existing collection.
        public static let collectionMembers = Kind("collectionMembers")
        /// The member order of the collection that holds every source; its
        /// membership is fixed, so only the order changes.
        public static let collectionMemberOrder = Kind("collectionMemberOrder")
        /// The idle state of a screen with nothing selected.
        public static let empty = Kind("empty")
        /// The step that brings new content into the library.
        public static let acquireContent = Kind("acquireContent")
    }

    /// The role of the screen this slot is meant for.
    public var role: FlowRole
    /// What the screen shows.
    public var kind: Kind
    /// The identifier of the source or collection shown, if any.
    public var targetID: String?
    /// A file to start from, if any.
    public var fileURL: URL?
    /// The name a collection that is still being created starts with.
    public var pendingName: String?

    public init(
        role: FlowRole,
        kind: Kind,
        targetID: String? = nil,
        fileURL: URL? = nil,
        pendingName: String? = nil
    ) {
        self.role = role
        self.kind = kind
        self.targetID = targetID
        self.fileURL = fileURL
        self.pendingName = pendingName
    }

    // MARK: - Source info

    /// The form that adds a source, starting from `fileURL` when one is given.
    public static func addSource(fileURL: URL? = nil) -> FlowSlot {
        FlowSlot(role: .sourceInfo, kind: .addSource, fileURL: fileURL)
    }

    /// The details of the source with identifier `id`.
    public static func sourceDetail(_ id: String) -> FlowSlot {
        FlowSlot(role: .sourceInfo, kind: .sourceDetail, targetID: id)
    }

    /// The step that brings new content into the library. It belongs to the
    /// source info role because acquiring content adds sources.
    public static var acquireContent: FlowSlot {
        FlowSlot(role: .sourceInfo, kind: .acquireContent)
    }

    // MARK: - Attachments

    /// The files that belong to the source with identifier `id`.
    public static func attachments(_ id: String) -> FlowSlot {
        FlowSlot(role: .attachments, kind: .attachments, targetID: id)
    }

    // MARK: - Collection info

    /// The form that creates a collection named `pendingName`.
    public static func newCollection(pendingName: String) -> FlowSlot {
        FlowSlot(role: .collectionInfo, kind: .newCollection, pendingName: pendingName)
    }

    /// The details of the collection with identifier `id`.
    public static func collectionDetail(_ id: String) -> FlowSlot {
        FlowSlot(role: .collectionInfo, kind: .collectionDetail, targetID: id)
    }

    /// The details of the collection that holds every source, whose
    /// identifier is `id`.
    public static func defaultCollectionDetail(_ id: String) -> FlowSlot {
        FlowSlot(role: .collectionInfo, kind: .defaultCollectionDetail, targetID: id)
    }

    // MARK: - Collection members

    /// The member picker for the collection that is still being created.
    public static var newCollectionMembers: FlowSlot {
        FlowSlot(role: .collectionMembers, kind: .newCollectionMembers)
    }

    /// The member picker for the collection with identifier `id`.
    public static func collectionMembers(_ id: String) -> FlowSlot {
        FlowSlot(role: .collectionMembers, kind: .collectionMembers, targetID: id)
    }

    /// The member order of the collection that holds every source, whose
    /// identifier is `id`.
    public static func collectionMemberOrder(_ id: String) -> FlowSlot {
        FlowSlot(role: .collectionMembers, kind: .collectionMemberOrder, targetID: id)
    }

    // MARK: - Any role

    /// The idle state of the screen with `role`.
    public static func empty(_ role: FlowRole) -> FlowSlot {
        FlowSlot(role: role, kind: .empty)
    }
}
