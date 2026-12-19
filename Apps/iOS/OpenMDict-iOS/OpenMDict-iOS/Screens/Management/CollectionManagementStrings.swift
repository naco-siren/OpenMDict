//
//  CollectionManagementStrings.swift
//  OpenMDict-iOS
//
//  The copy and the symbols of the collection info screen and the members
//  editor.
//

import Foundation

/// The text the collection info screen and the members editor show.
struct CollectionManagementStrings: Sendable {

    // MARK: Info screen

    /// The title when no collection is shown, or the shown one is gone.
    var title: String
    /// The title while a collection is created, the name a new collection
    /// starts with when the slot names none, and the name it is saved
    /// under when the name it was given is blank.
    var newCollection: String
    /// The title of the default collection when it is gone.
    var defaultCollectionTitle: String
    /// The heading of the default collection's name.
    var defaultNameHeader: String
    /// The heading of the name of a collection the user made.
    var nameHeader: String
    /// The name shown for a collection whose name is empty.
    var untitled: String
    /// The heading while the edited name is empty.
    var emptyName: String
    /// The heading while the edited name is taken by another collection.
    var nameTaken: String
    /// The heading of the members row.
    var membersHeader: String
    /// The members row: the number of members.
    var memberCount: @Sendable (Int) -> String
    /// The members row of a collection without members, where a tap opens
    /// the members editor.
    var addMembersPrompt: String
    /// The members row of a collection without members, where it cannot be
    /// tapped.
    var needsMembers: String
    /// The members row of the default collection, where a tap opens the
    /// order of its members.
    var reorderMembers: String
    /// The heading of the dates and counts.
    var detailsHeader: String
    /// The label of the date the collection was made.
    var created: String
    /// The label of the date the collection last changed.
    var modified: String
    /// A date the details show.
    var date: @MainActor @Sendable (Date) -> String
    /// The button that deletes the collection, and the title of its
    /// confirmation.
    var deleteCollection: String
    /// The message of that confirmation. Receives the collection's name, or
    /// nil when it has been deleted meanwhile.
    var deleteCollectionMessage: @Sendable (_ name: String?) -> String
    /// The title of the question before a new collection is dropped.
    var discardNewTitle: String
    /// Its message.
    var discardNewMessage: String
    /// The title of the question before edits are dropped.
    var discardChangesTitle: String
    /// Its message.
    var discardChangesMessage: String
    /// The button of both questions that goes back to editing.
    var keepEditing: String
    /// The button of both questions that drops the collection or the edits.
    var discard: String
    /// The confirmation's button that keeps the collection.
    var cancel: String
    /// The confirmation's destructive button.
    var delete: String

    // MARK: Members editor

    /// The editor's title.
    var membersTitle: String
    /// The title when no collection is shown.
    var noSelectionTitle: String
    /// The message when no collection is shown.
    var noSelectionMessage: String
    /// The heading of the members.
    var inCollectionHeader: String
    /// The heading of the sources that can be added.
    var availableHeader: String
    /// The row shown when the collection has no members.
    var noMembers: String
    /// The row shown when every source is a member.
    var allAdded: String
    /// The heading of the members whose order is edited.
    var orderHeader: String
    /// The row shown when there are no members to order.
    var noSources: String

    init(
        title: String,
        newCollection: String,
        defaultCollectionTitle: String,
        defaultNameHeader: String,
        nameHeader: String,
        untitled: String,
        emptyName: String,
        nameTaken: String,
        membersHeader: String,
        memberCount: @escaping @Sendable (Int) -> String,
        addMembersPrompt: String,
        needsMembers: String,
        reorderMembers: String,
        detailsHeader: String,
        created: String,
        modified: String,
        date: @escaping @MainActor @Sendable (Date) -> String,
        deleteCollection: String,
        deleteCollectionMessage: @escaping @Sendable (_ name: String?) -> String,
        discardNewTitle: String,
        discardNewMessage: String,
        discardChangesTitle: String,
        discardChangesMessage: String,
        keepEditing: String,
        discard: String,
        cancel: String,
        delete: String,
        membersTitle: String,
        noSelectionTitle: String,
        noSelectionMessage: String,
        inCollectionHeader: String,
        availableHeader: String,
        noMembers: String,
        allAdded: String,
        orderHeader: String,
        noSources: String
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
struct CollectionManagementSymbols: Sendable {
    /// The members row of the info screen, and the editor when no
    /// collection is shown.
    var members: String
    /// A member in the editor.
    var member: String
    /// A source that can be added.
    var candidate: String

    init(members: String, member: String, candidate: String) {
        self.members = members
        self.member = member
        self.candidate = candidate
    }
}
