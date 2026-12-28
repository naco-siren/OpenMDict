#if os(iOS)
import Testing
import PadReaderCore
@testable import PadReaderUI

/// Pins what the management screens of one layout are told to show
/// together, and that each is asked for once.
@MainActor
@Suite
struct ManagementScreensTests {

    private let room = FakeReadingRoom()

    @Test("Each screen is asked for at its first use, once, for the layout it serves")
    func made() {
        let screens = ManagementScreens(flows: room, presentation: .pushed)
        #expect(room.log.take().isEmpty)
        let members = screens.members
        #expect(room.log.take() == ["make collectionMembers pushed"])
        let source = screens.source
        #expect(room.log.take() == ["make sourceInfo pushed"])
        #expect(screens.members === members)
        #expect(screens.source === source)
        #expect(room.log.take().isEmpty)
    }

    @Test("The two screens of a pair are told what belongs together, the main one first")
    func pairs() {
        let screens = ManagementScreens(flows: room, presentation: .column)
        _ = [screens.source, screens.attachments, screens.collection, screens.members]
        _ = room.log.take()

        screens.fillSourceForm(.addSource())
        #expect(room.log.take() == ["sourceInfo shows addSource", "attachments shows empty"])
        screens.fillSourceDetail("box-1")
        #expect(room.log.take() == ["sourceInfo shows sourceDetail box-1", "attachments shows attachments box-1"])
        screens.fillCollectionForm(name: "New shelf")
        #expect(room.log.take() == ["collectionInfo shows newCollection New shelf",
                                    "collectionMembers shows newCollectionMembers"])
        screens.fillCollectionDetail("shelf-1")
        #expect(room.log.take() == ["collectionInfo shows collectionDetail shelf-1",
                                    "collectionMembers shows collectionMembers shelf-1"])
        screens.fillDefaultCollectionDetail("shelf-0")
        #expect(room.log.take() == ["collectionInfo shows defaultCollectionDetail shelf-0",
                                    "collectionMembers shows collectionMemberOrder shelf-0"])
    }
}
#endif
