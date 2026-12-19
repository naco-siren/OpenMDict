#if os(iOS)
import Foundation
import Testing
@testable import PadReaderUI

/// Pins the collection screens' default copy, which every app that does not
/// localize it shows as it is.
@Suite
struct CollectionManagementStringsTests {

    @Test("The default strings are plain English")
    func defaultStrings() {
        let strings = CollectionManagementStrings()
        #expect(strings.title == "Collection")
        #expect(strings.newCollection == "New Collection")
        #expect(strings.defaultCollectionTitle == "All Sources")
        #expect(strings.defaultNameHeader == "Collection Name")
        #expect(strings.nameHeader == "Custom Name")
        #expect(strings.untitled == "Untitled Collection")
        #expect(strings.emptyName == "Name cannot be empty")
        #expect(strings.nameTaken == "Name already taken")
        #expect(strings.membersHeader == "Members")
        #expect(strings.addMembersPrompt == "Tap to add sources")
        #expect(strings.needsMembers == "Add at least one source")
        #expect(strings.reorderMembers == "Reorder Sources")
        #expect(strings.detailsHeader == "Collection Info")
        #expect(strings.created == "Created")
        #expect(strings.modified == "Modified")
        #expect(strings.deleteCollection == "Delete Collection")
        #expect(strings.discardNewTitle == "Discard New Collection?")
        #expect(strings.discardNewMessage == "The new collection will not be saved.")
        #expect(strings.discardChangesTitle == "Discard Changes?")
        #expect(strings.discardChangesMessage == "Your changes will be lost.")
        #expect(strings.keepEditing == "Keep Editing")
        #expect(strings.discard == "Discard")
        #expect(strings.cancel == "Cancel")
        #expect(strings.delete == "Delete")
        #expect(strings.membersTitle == "Sources")
        #expect(strings.noSelectionTitle == "No Selection")
        #expect(strings.noSelectionMessage == "Select a collection to manage its sources")
        #expect(strings.inCollectionHeader == "In This Collection")
        #expect(strings.availableHeader == "Available")
        #expect(strings.noMembers == "No sources in this collection")
        #expect(strings.allAdded == "All sources added")
        #expect(strings.orderHeader == "Sources")
        #expect(strings.noSources == "No sources")
    }

    @Test("The default member count and deletion message read naturally")
    func defaultClosures() {
        let strings = CollectionManagementStrings()
        #expect(strings.memberCount(1) == "1 source")
        #expect(strings.memberCount(0) == "0 sources")
        #expect(strings.memberCount(12) == "12 sources")
        #expect(strings.deleteCollectionMessage("Maps") == "Delete \u{201C}Maps\u{201D}? Its sources stay in the library.")
        #expect(strings.deleteCollectionMessage(nil) == "Delete this collection? Its sources stay in the library.")
    }

    @Test("The default date has the locale's medium date and short time")
    @MainActor
    func defaultDate() {
        let date = Date(timeIntervalSince1970: 0)
        #expect(CollectionManagementStrings().date(date)
            == DateFormatter.localizedString(from: date, dateStyle: .medium, timeStyle: .short))
    }

    @Test("An app's strings and symbols arrive as given")
    @MainActor
    func ownStrings() {
        let strings = FakeReferenceDomain.shelfStrings
        #expect(strings.title == "Shelf")
        #expect(strings.memberCount(3) == "3 box(es)")
        #expect(strings.deleteCollectionMessage(nil) == "a lost shelf comes down")
        #expect(strings.noSources == "No boxes")
        #expect(strings.date(Date(timeIntervalSince1970: 3 * 86_400)) == "day 3")
        let symbols = FakeReferenceDomain.shelfSymbols
        #expect(symbols.members == "archivebox")
        #expect(symbols.member == "shippingbox.fill")
        #expect(symbols.candidate == "shippingbox")
    }
}
#endif
