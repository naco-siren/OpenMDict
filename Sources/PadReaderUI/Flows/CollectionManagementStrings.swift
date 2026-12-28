//
//  CollectionManagementStrings.swift
//  PadReaderUI
//
//  The copy and the symbols of the collection info screen and the members
//  editor.
//
//  The framework ships no string catalog, so the defaults are plain
//  English; an app that localizes passes its own strings. The symbols have
//  no defaults, because they say what kind of thing a source is.
//

import Foundation

/// The text the collection info screen and the members editor show.
public struct CollectionManagementStrings: Sendable {

    // MARK: Info screen

    /// The title when no collection is shown, or the shown one is gone.
    public var title: String
    /// The title while a collection is created, the name a new collection
    /// starts with when the slot names none, and the name it is saved
    /// under when the name it was given is blank.
    public var newCollection: String
    /// The title of the default collection when it is gone.
    public var defaultCollectionTitle: String
    /// The heading of the default collection's name.
    public var defaultNameHeader: String
    /// The heading of the name of a collection the user made.
    public var nameHeader: String
    /// The name shown for a collection whose name is empty.
    public var untitled: String
    /// The heading while the edited name is empty.
    public var emptyName: String
    /// The heading while the edited name is taken by another collection.
    public var nameTaken: String
    /// The heading of the members row.
    public var membersHeader: String
    /// The members row: the number of members.
    public var memberCount: @Sendable (Int) -> String
    /// The members row of a collection without members, where a tap opens
    /// the members editor.
    public var addMembersPrompt: String
    /// The members row of a collection without members, where it cannot be
    /// tapped.
    public var needsMembers: String
    /// The members row of the default collection, where a tap opens the
    /// order of its members.
    public var reorderMembers: String
    /// The heading of the dates and counts.
    public var detailsHeader: String
    /// The label of the date the collection was made.
    public var created: String
    /// The label of the date the collection last changed.
    public var modified: String
    /// A date the details show.
    public var date: @MainActor @Sendable (Date) -> String
    /// The button that deletes the collection, and the title of its
    /// confirmation.
    public var deleteCollection: String
    /// The message of that confirmation. Receives the collection's name, or
    /// nil when it has been deleted meanwhile.
    public var deleteCollectionMessage: @Sendable (_ name: String?) -> String
    /// The title of the question before a new collection is dropped.
    public var discardNewTitle: String
    /// Its message.
    public var discardNewMessage: String
    /// The title of the question before edits are dropped.
    public var discardChangesTitle: String
    /// Its message.
    public var discardChangesMessage: String
    /// The button of both questions that goes back to editing.
    public var keepEditing: String
    /// The button of both questions that drops the collection or the edits.
    public var discard: String
    /// The confirmation's button that keeps the collection.
    public var cancel: String
    /// The confirmation's destructive button.
    public var delete: String

    // MARK: Members editor

    /// The editor's title.
    public var membersTitle: String
    /// The heading of the empty state when no collection is shown.
    public var noSelectionTitle: String
    /// Its message.
    public var noSelectionMessage: String
    /// The heading of the members.
    public var inCollectionHeader: String
    /// The heading of the sources that can be added.
    public var availableHeader: String
    /// The row shown when the collection has no members.
    public var noMembers: String
    /// The row shown when every source is a member.
    public var allAdded: String
    /// The heading of the members whose order is edited.
    public var orderHeader: String
    /// The row shown when there are no members to order.
    public var noSources: String

    public init(
        title: String = "Collection",
        newCollection: String = "New Collection",
        defaultCollectionTitle: String = "All Sources",
        defaultNameHeader: String = "Collection Name",
        nameHeader: String = "Custom Name",
        untitled: String = "Untitled Collection",
        emptyName: String = "Name cannot be empty",
        nameTaken: String = "Name already taken",
        membersHeader: String = "Members",
        memberCount: @escaping @Sendable (Int) -> String = { $0 == 1 ? "1 source" : "\($0) sources" },
        addMembersPrompt: String = "Tap to add sources",
        needsMembers: String = "Add at least one source",
        reorderMembers: String = "Reorder Sources",
        detailsHeader: String = "Collection Info",
        created: String = "Created",
        modified: String = "Modified",
        date: @escaping @MainActor @Sendable (Date) -> String = {
            DateFormatter.localizedString(from: $0, dateStyle: .medium, timeStyle: .short)
        },
        deleteCollection: String = "Delete Collection",
        deleteCollectionMessage: @escaping @Sendable (_ name: String?) -> String = { name in
            "Delete \(name.map { "\u{201C}\($0)\u{201D}" } ?? "this collection")? Its sources stay in the library."
        },
        discardNewTitle: String = "Discard New Collection?",
        discardNewMessage: String = "The new collection will not be saved.",
        discardChangesTitle: String = "Discard Changes?",
        discardChangesMessage: String = "Your changes will be lost.",
        keepEditing: String = "Keep Editing",
        discard: String = "Discard",
        cancel: String = "Cancel",
        delete: String = "Delete",
        membersTitle: String = "Sources",
        noSelectionTitle: String = "No Selection",
        noSelectionMessage: String = "Select a collection to manage its sources",
        inCollectionHeader: String = "In This Collection",
        availableHeader: String = "Available",
        noMembers: String = "No sources in this collection",
        allAdded: String = "All sources added",
        orderHeader: String = "Sources",
        noSources: String = "No sources"
    ) {
        self.title = title
        self.newCollection = newCollection
        self.defaultCollectionTitle = defaultCollectionTitle
        self.defaultNameHeader = defaultNameHeader
        self.nameHeader = nameHeader
        self.untitled = untitled
        self.emptyName = emptyName
        self.nameTaken = nameTaken
        self.membersHeader = membersHeader
        self.memberCount = memberCount
        self.addMembersPrompt = addMembersPrompt
        self.needsMembers = needsMembers
        self.reorderMembers = reorderMembers
        self.detailsHeader = detailsHeader
        self.created = created
        self.modified = modified
        self.date = date
        self.deleteCollection = deleteCollection
        self.deleteCollectionMessage = deleteCollectionMessage
        self.discardNewTitle = discardNewTitle
        self.discardNewMessage = discardNewMessage
        self.discardChangesTitle = discardChangesTitle
        self.discardChangesMessage = discardChangesMessage
        self.keepEditing = keepEditing
        self.discard = discard
        self.cancel = cancel
        self.delete = delete
        self.membersTitle = membersTitle
        self.noSelectionTitle = noSelectionTitle
        self.noSelectionMessage = noSelectionMessage
        self.inCollectionHeader = inCollectionHeader
        self.availableHeader = availableHeader
        self.noMembers = noMembers
        self.allAdded = allAdded
        self.orderHeader = orderHeader
        self.noSources = noSources
    }
}

/// The SF Symbols that say what the members of a collection are.
public struct CollectionManagementSymbols: Sendable {
    /// The members row of the info screen, and the editor when no
    /// collection is shown.
    public var members: String
    /// A member in the editor.
    public var member: String
    /// A source that can be added.
    public var candidate: String

    public init(members: String, member: String, candidate: String) {
        self.members = members
        self.member = member
        self.candidate = candidate
    }
}
