import Combine
import Foundation
import PadReaderCore
import PadReaderUI

// The fake domain's saved papers and reading log, as rows the lists show,
// and providers that note what the lists ask of them.

extension FakeReferenceDomain {

    /// A box the archive no longer holds.
    static let lostBoxID = "box-lost"

    /// A row for `paper` in `box`: titled, from an available box, with a
    /// record id naming the paper.
    static func row(_ paper: Paper, in box: Box, date: Date?) -> EntryRow {
        EntryRow(
            entry: EntryReference(sourceID: box.id, key: paper.key),
            title: paper.title,
            date: date,
            sourceTitle: box.title,
            isSourceAvailable: true,
            recordID: "\(box.id)/\(paper.key)"
        )
    }

    /// A row for a paper in the lost box: no title, so a list shows its key,
    /// and its box unavailable.
    static func lostRow(key: String, date: Date?, sourceTitle: String = "") -> EntryRow {
        EntryRow(
            entry: EntryReference(sourceID: lostBoxID, key: key),
            title: nil,
            date: date,
            sourceTitle: sourceTitle,
            isSourceAvailable: false,
            recordID: "\(lostBoxID)/\(key)"
        )
    }
}

/// Saved papers held in memory. Notes every call a list makes.
@MainActor
final class FakeSavedEntries: SavedEntryListProvider {

    var rows: [EntryRow]
    var usage: [EntryReference: EntryUsage]

    private(set) var savedEntriesCalls = 0
    private(set) var removed: [EntryRow] = []
    private(set) var removeAllCount = 0

    private let subject = PassthroughSubject<Void, Never>()

    init(rows: [EntryRow] = [], usage: [EntryReference: EntryUsage] = [:]) {
        self.rows = rows
        self.usage = usage
    }

    var changes: AnyPublisher<Void, Never> {
        subject.eraseToAnyPublisher()
    }

    /// Emits on `changes`, as a store does before its change can be read.
    func send() {
        subject.send()
    }

    func savedEntries() -> [EntryRow] {
        savedEntriesCalls += 1
        return rows
    }

    func usage(of entries: [EntryReference]) -> [EntryReference: EntryUsage] {
        let wanted = Set(entries)
        return usage.filter { wanted.contains($0.key) }
    }

    /// Drops the first row read from the same record as `row`.
    func remove(_ row: EntryRow) {
        removed.append(row)
        let recordID = row.recordID as? String
        if let index = rows.firstIndex(where: { $0.entry == row.entry && ($0.recordID as? String) == recordID }) {
            rows.remove(at: index)
        }
    }

    func removeAll() {
        removeAllCount += 1
        rows = []
    }
}

/// A reading log held in memory. Notes every call a list makes.
@MainActor
final class FakeHistory: HistoryListProvider, QueryHistoryProvider {

    var rows: [EntryRow]
    /// The rows of one shelf or box, in place of `rows`.
    var scopedRows: [LookupScope: [EntryRow]] = [:]
    /// The scopes a query list asked for, in order.
    private(set) var scopesRead: [LookupScope?] = []

    private(set) var historyEntriesCalls = 0
    private(set) var removed: [EntryRow] = []
    private(set) var removeAllCount = 0

    private let subject = PassthroughSubject<Void, Never>()

    init(rows: [EntryRow] = []) {
        self.rows = rows
    }

    var changes: AnyPublisher<Void, Never> {
        subject.eraseToAnyPublisher()
    }

    /// Emits on `changes`, as a store does before its change can be read.
    func send() {
        subject.send()
    }

    func historyEntries() -> [EntryRow] {
        historyEntriesCalls += 1
        return rows
    }

    func entries(openedIn scope: LookupScope?) -> [EntryRow] {
        scopesRead.append(scope)
        return scope.flatMap { scopedRows[$0] } ?? rows
    }

    /// Drops the first row read from the same record as `row`; a row with
    /// no record id is left alone, as the provider contract asks.
    func remove(_ row: EntryRow) {
        removed.append(row)
        guard row.recordID != nil else { return }
        let recordID = row.recordID as? String
        if let index = rows.firstIndex(where: { $0.entry == row.entry && ($0.recordID as? String) == recordID }) {
            rows.remove(at: index)
        }
    }

    func removeAll() {
        removeAllCount += 1
        rows = []
    }
}
