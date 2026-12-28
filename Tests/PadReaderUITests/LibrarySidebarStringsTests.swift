import Foundation
import Testing
@testable import PadReaderUI

/// Pins the sidebar's default copy, which every app that does not localize
/// it shows as it is.
@Suite
struct LibrarySidebarStringsTests {

    @Test("The default strings are plain English")
    func defaultStrings() {
        let strings = LibrarySidebarStrings.english
        #expect(strings.title == "Library")
        #expect(strings.backButton == "Library")
        #expect(strings.collectionsHeader == "My Collections")
        #expect(strings.destinationsHeader == "Manage")
        #expect(strings.editInfo == "Edit Info")
        #expect(strings.viewInfo == "View Info")
        #expect(strings.moveUp == "Move Up")
        #expect(strings.moveDown == "Move Down")
        #expect(strings.deleteCollection == "Delete Collection")
        #expect(strings.cancel == "Cancel")
        #expect(strings.delete == "Delete")
    }

    @Test("The default deletion message names the collection when it can")
    func deletionMessage() {
        let message = LibrarySidebarStrings.english.deleteCollectionMessage
        #expect(message("Maps") == "Delete \u{201C}Maps\u{201D}? Its sources stay in the library.")
        #expect(message(nil) == "Delete this collection? Its sources stay in the library.")
    }

    @Test("An app's strings and symbols arrive as given")
    func ownStrings() {
        let strings = FakeReferenceDomain.sidebarStrings
        #expect(strings.title == "Archive")
        #expect(strings.backButton == "Shelves")
        #expect(strings.collectionsHeader == "Own shelves")
        #expect(strings.destinationsHeader == "Reading room")
        #expect(strings.editInfo == "Relabel")
        #expect(strings.viewInfo == "Read label")
        #expect(strings.moveUp == "Shelve higher")
        #expect(strings.moveDown == "Shelve lower")
        #expect(strings.deleteCollection == "Dismantle shelf")
        #expect(strings.deleteCollectionMessage("X") == "X comes down")
        #expect(strings.cancel == "Leave it")
        #expect(strings.delete == "Dismantle")
        let symbols = FakeReferenceDomain.sidebarSymbols
        #expect(symbols.defaultCollection == "building.columns")
        #expect(symbols.collection == "tray")
        #expect(symbols.selectedCollection == "tray.fill")
        #expect(symbols.source == "archivebox")
        #expect(symbols.openSource == "archivebox.fill")
        #expect(symbols.member == "doc")
        #expect(symbols.openMember == "doc.fill")
    }
}
