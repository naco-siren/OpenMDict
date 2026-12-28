import Testing
import PadReaderCore
@testable import PadReaderUI

/// Pins the placeholder's copy, which tells a developer what is not
/// registered.
@Suite
struct PlaceholderStringsTests {

    @Test("The default titles are plain English")
    func defaultTitles() {
        let strings = PlaceholderStrings()
        #expect(strings.title == "Not Available")
        #expect(strings.close == "Close")
        #expect(strings.continueTitle == "Continue")
    }

    @Test("The default message names the role and the kind by raw value", arguments: [
        (FlowRole.sourceInfo, FlowSlot.Kind.addSource),
        (FlowRole.collectionInfo, FlowSlot.Kind.newCollection),
        (FlowRole.collectionMembers, FlowSlot.Kind.empty),
        (FlowRole("appDeclared"), FlowSlot.Kind("appKind")),
    ])
    func defaultMessage(role: FlowRole, kind: FlowSlot.Kind) {
        let strings = PlaceholderStrings()
        #expect(strings.message(role, kind)
            == "No implementation is registered for \(role.rawValue) (\(kind.rawValue)).")
    }

    @Test("The default message adds no words beyond the fixed sentence")
    func defaultMessageWording() {
        let message = PlaceholderStrings().message(.collectionInfo, .collectionDetail)
        #expect(message == "No implementation is registered for collectionInfo (collectionDetail).")
    }

    @Test("Any part of the copy can be replaced")
    func customCopy() {
        let strings = PlaceholderStrings(
            title: "T",
            message: { role, kind in "\(kind.rawValue)@\(role.rawValue)" },
            close: "C",
            continueTitle: "N"
        )
        #expect(strings.title == "T")
        #expect(strings.message(.sourceInfo, .sourceDetail) == "sourceDetail@sourceInfo")
        #expect(strings.close == "C")
        #expect(strings.continueTitle == "N")
    }
}
