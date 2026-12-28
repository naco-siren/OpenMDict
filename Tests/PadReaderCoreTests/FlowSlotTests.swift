import Testing
import Foundation
import PadReaderCore

/// Shells route slots and outcomes by role and kind, and apps declare their
/// own roles and kinds next to the built-in ones, so the raw values and the
/// role each constructor sets must stay exactly as they are.
@Suite
struct FlowSlotTests {

    // MARK: - Raw values

    @Test("Built-in roles keep their raw values")
    func roleRawValues() {
        #expect(FlowRole.sourceInfo.rawValue == "sourceInfo")
        #expect(FlowRole.attachments.rawValue == "attachments")
        #expect(FlowRole.collectionInfo.rawValue == "collectionInfo")
        #expect(FlowRole.collectionMembers.rawValue == "collectionMembers")
    }

    static let builtInKinds: [(FlowSlot.Kind, String)] = [
        (.addSource, "addSource"),
        (.sourceDetail, "sourceDetail"),
        (.attachments, "attachments"),
        (.newCollection, "newCollection"),
        (.collectionDetail, "collectionDetail"),
        (.defaultCollectionDetail, "defaultCollectionDetail"),
        (.newCollectionMembers, "newCollectionMembers"),
        (.collectionMembers, "collectionMembers"),
        (.collectionMemberOrder, "collectionMemberOrder"),
        (.empty, "empty"),
        (.acquireContent, "acquireContent"),
    ]

    @Test("Built-in kinds keep their raw values")
    func kindRawValues() {
        for (kind, rawValue) in Self.builtInKinds {
            #expect(kind.rawValue == rawValue)
        }
        #expect(Set(Self.builtInKinds.map(\.0)).count == Self.builtInKinds.count)
    }

    // MARK: - Constructors

    @Test("Source constructors set the source info role")
    func sourceConstructors() {
        let file = URL(fileURLWithPath: "/tmp/incoming/file.bin")

        #expect(FlowSlot.addSource() == FlowSlot(role: .sourceInfo, kind: .addSource))
        #expect(FlowSlot.addSource(fileURL: file)
            == FlowSlot(role: .sourceInfo, kind: .addSource, fileURL: file))
        #expect(FlowSlot.sourceDetail("s1")
            == FlowSlot(role: .sourceInfo, kind: .sourceDetail, targetID: "s1"))
        #expect(FlowSlot.acquireContent == FlowSlot(role: .sourceInfo, kind: .acquireContent))
    }

    @Test("The attachments constructor sets the attachments role")
    func attachmentsConstructor() {
        #expect(FlowSlot.attachments("s1")
            == FlowSlot(role: .attachments, kind: .attachments, targetID: "s1"))
    }

    @Test("Collection info constructors set the collection info role")
    func collectionInfoConstructors() {
        #expect(FlowSlot.newCollection(pendingName: "Reading")
            == FlowSlot(role: .collectionInfo, kind: .newCollection, pendingName: "Reading"))
        #expect(FlowSlot.collectionDetail("c1")
            == FlowSlot(role: .collectionInfo, kind: .collectionDetail, targetID: "c1"))
        #expect(FlowSlot.defaultCollectionDetail("c0")
            == FlowSlot(role: .collectionInfo, kind: .defaultCollectionDetail, targetID: "c0"))
    }

    @Test("Collection member constructors set the collection members role")
    func collectionMemberConstructors() {
        #expect(FlowSlot.newCollectionMembers
            == FlowSlot(role: .collectionMembers, kind: .newCollectionMembers))
        #expect(FlowSlot.collectionMembers("c1")
            == FlowSlot(role: .collectionMembers, kind: .collectionMembers, targetID: "c1"))
        #expect(FlowSlot.collectionMemberOrder("c0")
            == FlowSlot(role: .collectionMembers, kind: .collectionMemberOrder, targetID: "c0"))
    }

    @Test("The empty slot keeps the role it is given",
          arguments: [FlowRole.sourceInfo, .attachments, .collectionInfo, .collectionMembers, FlowRole("appRole")])
    func emptyKeepsRole(role: FlowRole) {
        let slot = FlowSlot.empty(role)
        #expect(slot == FlowSlot(role: role, kind: .empty))
        #expect(slot.targetID == nil)
        #expect(slot.fileURL == nil)
        #expect(slot.pendingName == nil)
    }

    @Test("The memberwise init leaves the later fields nil")
    func memberwiseDefaults() {
        let slot = FlowSlot(role: .collectionInfo, kind: .collectionDetail)
        #expect(slot.role == .collectionInfo)
        #expect(slot.kind == .collectionDetail)
        #expect(slot.targetID == nil)
        #expect(slot.fileURL == nil)
        #expect(slot.pendingName == nil)
    }

    // MARK: - App-declared values

    @Test("An app-declared role and kind round-trip and differ from every built-in")
    func appDeclaredValues() {
        let role = FlowRole("appRole")
        #expect(FlowRole(rawValue: role.rawValue) == role)
        #expect(FlowRole(rawValue: "appRole") == FlowRole("appRole"))
        #expect(![FlowRole.sourceInfo, .attachments, .collectionInfo, .collectionMembers].contains(role))

        let kind = FlowSlot.Kind("appKind")
        #expect(FlowSlot.Kind(rawValue: kind.rawValue) == kind)
        #expect(FlowSlot.Kind(rawValue: "appKind") == FlowSlot.Kind("appKind"))
        #expect(!Self.builtInKinds.map(\.0).contains(kind))

        let slot = FlowSlot(role: role, kind: kind, targetID: "x")
        #expect(slot.role == role)
        #expect(slot.kind == kind)
        #expect(slot.targetID == "x")
    }

    // MARK: - Outcomes

    @Test("Preparing the other column differs from showing it")
    func prepareDiffersFromShow() {
        let slot = FlowSlot.collectionMembers("c1")
        #expect(FlowOutcome.prepareSecondary(slot) != FlowOutcome.showSecondary(slot))
        #expect(FlowOutcome.prepareSecondary(slot) == FlowOutcome.prepareSecondary(slot))
        #expect(FlowOutcome.showSecondary(slot) == FlowOutcome.showSecondary(slot))
    }
}
