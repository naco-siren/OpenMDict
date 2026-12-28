//
//  LibrarySidebarStrings.swift
//  PadReaderUI
//
//  The copy and the symbols of the library sidebar.
//
//  The framework ships no string catalog, so the defaults are plain
//  English; an app that localizes passes its own strings. The symbols have
//  no defaults, because they say what kind of thing a source is.
//

import Foundation

/// The text the sidebar shows. What it calls its destinations comes with
/// them.
public struct LibrarySidebarStrings: Sendable {
    /// The sidebar's title.
    public var title: String
    /// The title of the back button of a screen pushed over the sidebar.
    public var backButton: String
    /// The heading of the collections the user made.
    public var collectionsHeader: String
    /// The heading of the destinations.
    public var destinationsHeader: String
    /// The menu item that opens the details of a source, or of a collection
    /// the user made.
    public var editInfo: String
    /// The menu item that opens the details of the default collection.
    public var viewInfo: String
    /// The menu item that moves a collection before the previous one.
    public var moveUp: String
    /// The menu item that moves a collection after the next one.
    public var moveDown: String
    /// The menu item that deletes a collection, and the title of its
    /// confirmation.
    public var deleteCollection: String
    /// The message of that confirmation. Receives the collection's name, or
    /// nil when it has been deleted meanwhile.
    public var deleteCollectionMessage: @Sendable (_ name: String?) -> String
    /// The confirmation's button that keeps the collection.
    public var cancel: String
    /// The confirmation's destructive button, and a collection's swipe
    /// action.
    public var delete: String

    public init(
        title: String = "Library",
        backButton: String = "Library",
        collectionsHeader: String = "My Collections",
        destinationsHeader: String = "Manage",
        editInfo: String = "Edit Info",
        viewInfo: String = "View Info",
        moveUp: String = "Move Up",
        moveDown: String = "Move Down",
        deleteCollection: String = "Delete Collection",
        deleteCollectionMessage: @escaping @Sendable (_ name: String?) -> String = { name in
            "Delete \(name.map { "\u{201C}\($0)\u{201D}" } ?? "this collection")? Its sources stay in the library."
        },
        cancel: String = "Cancel",
        delete: String = "Delete"
    ) {
        self.title = title
        self.backButton = backButton
        self.collectionsHeader = collectionsHeader
        self.destinationsHeader = destinationsHeader
        self.editInfo = editInfo
        self.viewInfo = viewInfo
        self.moveUp = moveUp
        self.moveDown = moveDown
        self.deleteCollection = deleteCollection
        self.deleteCollectionMessage = deleteCollectionMessage
        self.cancel = cancel
        self.delete = delete
    }

    /// The English defaults.
    public static let english = LibrarySidebarStrings()
}

/// The SF Symbols of sources and collections. A source that failed to open
/// has a warning sign instead, whatever it is.
///
/// A source is open while it, or the collection it is listed in, is
/// selected.
public struct LibrarySidebarSymbols: Sendable {
    /// The default collection.
    public var defaultCollection: String
    /// A collection the user made.
    public var collection: String
    /// The same while it is selected.
    public var selectedCollection: String
    /// A source in the default collection.
    public var source: String
    /// The same while it is open.
    public var openSource: String
    /// A source in a collection the user made, where it is listed once more.
    public var member: String
    /// The same while it is open.
    public var openMember: String

    public init(
        defaultCollection: String,
        collection: String,
        selectedCollection: String,
        source: String,
        openSource: String,
        member: String,
        openMember: String
    ) {
        self.defaultCollection = defaultCollection
        self.collection = collection
        self.selectedCollection = selectedCollection
        self.source = source
        self.openSource = openSource
        self.member = member
        self.openMember = openMember
    }
}
