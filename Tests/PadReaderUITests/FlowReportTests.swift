import Testing
import PadReaderCore
@testable import PadReaderUI

/// Pins that no part of an outcome is lost or swapped on its way to the
/// shell.
@Suite
struct FlowReportTests {

    @Test("Each outcome keeps its kind and its payload")
    func parts() {
        let slot = FlowSlot.attachments("box-letters")
        let cases: [(FlowOutcome, FlowReport.Kind, id: String, slot: FlowSlot?, message: String?)] = [
            (.sourceAdded(id: "a"), .sourceAdded, "a", nil, nil),
            (.sourceEdited(id: "b"), .sourceEdited, "b", nil, nil),
            (.sourceDeleted(id: "c"), .sourceDeleted, "c", nil, nil),
            (.collectionCreated(id: "d"), .collectionCreated, "d", nil, nil),
            (.collectionChanged(id: "e"), .collectionChanged, "e", nil, nil),
            (.collectionDeleted(id: "f"), .collectionDeleted, "f", nil, nil),
            (.prepareSecondary(slot), .prepareSecondary, "", slot, nil),
            (.showSecondary(slot), .showSecondary, "", slot, nil),
            (.workStarted(message: "Carrying"), .workStarted, "", nil, "Carrying"),
            (.workFailed(message: "Dropped"), .workFailed, "", nil, "Dropped"),
            (.workFailed(message: nil), .workFailed, "", nil, nil),
            (.dismissed, .dismissed, "", nil, nil),
        ]
        for (outcome, kind, id, slot, message) in cases {
            let report = FlowReport(outcome)
            #expect(report.kind == kind)
            #expect(report.id == id)
            #expect(report.slot == slot)
            #expect(report.message == message)
        }
    }
}
