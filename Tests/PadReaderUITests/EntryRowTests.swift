import Foundation
import PadReaderCore
import PadReaderUI
import Testing

/// Pins that list rows compare by entry alone, so a row keeps its place in
/// a list when anything else about it changes.
@Suite
struct EntryRowTests {

    typealias Domain = FakeReferenceDomain

    static let entry = EntryReference(sourceID: Domain.ledgers.id, key: Domain.ledgers.papers[1].key)
    static let other = EntryReference(sourceID: Domain.ledgers.id, key: Domain.ledgers.papers[0].key)

    @Test("Rows for one entry are equal and hash alike, whatever else they carry")
    func sameEntryIsEqual() {
        let first = EntryRow(
            entry: Self.entry,
            title: "Stock Taken at Midsummer",
            date: Date(timeIntervalSince1970: 1_700_000_000),
            sourceTitle: "Shop Ledgers",
            isSourceAvailable: true,
            recordID: "first"
        )
        let second = EntryRow(
            entry: Self.entry,
            title: nil,
            date: nil,
            sourceTitle: "",
            isSourceAvailable: false,
            recordID: 42
        )
        #expect(first == second)
        #expect(first.hashValue == second.hashValue)
    }

    @Test("Rows for different entries differ")
    func differentEntriesDiffer() {
        let first = EntryRow(entry: Self.entry, date: nil, sourceTitle: "Shop Ledgers", isSourceAvailable: true)
        let second = EntryRow(entry: Self.other, date: nil, sourceTitle: "Shop Ledgers", isSourceAvailable: true)
        #expect(first != second)

        let sameKeyElsewhere = EntryRow(
            entry: EntryReference(sourceID: Domain.lostBoxID, key: Self.entry.key),
            date: nil, sourceTitle: "Shop Ledgers", isSourceAvailable: true
        )
        #expect(first != sameKeyElsewhere)
    }

    @Test("A set keeps one row per entry")
    func setKeepsOnePerEntry() {
        let rows: Set<EntryRow> = [
            Domain.row(Domain.letters.papers[0], in: Domain.letters, date: nil),
            Domain.row(Domain.letters.papers[1], in: Domain.letters, date: Date()),
            Domain.row(Domain.letters.papers[2], in: Domain.letters, date: nil),
            Domain.row(Domain.ledgers.papers[0], in: Domain.ledgers, date: nil),
        ]
        #expect(rows.count == 3)
    }

    @Test("Title and record id default to nil")
    func defaults() {
        let row = EntryRow(entry: Self.entry, date: nil, sourceTitle: "Shop Ledgers", isSourceAvailable: true)
        #expect(row.title == nil)
        #expect(row.recordID == nil)
        #expect(row.entry == Self.entry)
        #expect(row.date == nil)
        #expect(row.sourceTitle == "Shop Ledgers")
        #expect(row.isSourceAvailable)
    }

    @Test("A string record id casts back")
    func stringRecordID() {
        let row = Domain.row(Domain.ledgers.papers[1], in: Domain.ledgers, date: nil)
        #expect(row.recordID as? String == "box-ledgers/ledger-b/folio-117.txt")
        #expect(row.title == "Stock Taken at Midsummer")
    }

    @Test("Usage values compare by both fields")
    func usageEquality() {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        #expect(EntryUsage(lastOpenedAt: date, openCount: 2) == EntryUsage(lastOpenedAt: date, openCount: 2))
        #expect(EntryUsage(lastOpenedAt: date, openCount: 2) != EntryUsage(lastOpenedAt: date, openCount: 3))
        #expect(EntryUsage(lastOpenedAt: date, openCount: 2).lastOpenedAt == date)
    }
}
