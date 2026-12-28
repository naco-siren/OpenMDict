#if os(iOS)
import Foundation
import Testing
import UIKit
import PadReaderCore
@testable import PadReaderUI

/// Pins what the collection info screen shows and does over shelves in
/// memory: each mode's rows, headers and bar buttons, the members row in
/// regular and compact width, in a split view and alone, creating,
/// relabelling, scrapping and dismantling a shelf with the library's calls
/// and the outcomes in one order, the diagnostics, and that the screen is
/// freed.
@MainActor
@Suite(.serialized)
struct CollectionInfoViewControllerTests {

    typealias Domain = FakeReferenceDomain
    typealias Look = CollectionScreenInspection
    typealias Row = CollectionScreenInspection.Row

    private let library = FakeShelfLibrary()
    private let log = LogRecorder()

    private var shelf: String { Domain.correspondence.id }
    private var everything: String { Domain.everything.id }

    /// Notes the outcomes and diagnostics of a screen.
    @MainActor
    final class LogRecorder {
        var outcomes: [FlowOutcome] = []
        var messages: [String] = []
    }

    private func makeScreen(presentation: ManagementPresentation = .column) -> CollectionInfoViewController {
        let log = log, library = library
        let management = CollectionManagement(
            dataSource: library, strings: Domain.shelfStrings, symbols: Domain.shelfSymbols,
            log: { message, _, _ in log.messages.append(message) })
        let screen = CollectionInfoViewController(management: management, presentation: presentation)
        screen.onFinished = {
            log.outcomes.append($0)
            library.note(Self.outcome($0))
        }
        return screen
    }

    private func members(_ count: Int) -> Row { Row(text: "\(count) box(es)", symbol: "archivebox") }

    /// A count as the screen writes it, in the current locale.
    private func number(_ value: Int) -> String {
        NumberFormatter.localizedString(from: NSNumber(value: value), number: .decimal)
    }

    /// An outcome as the library's notes list it.
    private nonisolated static func outcome(_ outcome: FlowOutcome) -> String { "outcome \(outcome)" }
    private func outcome(_ outcome: FlowOutcome) -> String { Self.outcome(outcome) }

    // MARK: - Flow

    @Test("It is the collection info flow, keeps its presentation and takes no files")
    func flow() {
        let screen = makeScreen(presentation: .pushed)
        #expect(screen.role == .collectionInfo)
        #expect(screen.presentation == .pushed)
        #expect(screen.handleIncomingFile(URL(fileURLWithPath: "/tmp/box")) == false)
        #expect(log.outcomes.isEmpty)
    }

    @Test("Before a slot it shows its title and nothing else")
    func nothingShown() {
        let screen = makeScreen()
        let window = Look.host(screen)
        defer { Look.unhost(window) }
        #expect(screen.title == "Shelf")
        #expect(Look.rows(screen).isEmpty)
        #expect(Look.bar(screen) == [nil, nil])
    }

    @Test("Slots it cannot show are logged and ignored")
    func ignoredSlots() {
        let screen = makeScreen()
        let window = Look.host(screen)
        defer { Look.unhost(window) }
        screen.present(FlowSlot(role: .collectionInfo, kind: .collectionDetail, targetID: nil))
        screen.present(FlowSlot(role: .collectionInfo, kind: .defaultCollectionDetail, targetID: nil))
        screen.present(.collectionMembers(shelf))
        #expect(log.messages == [
            "Collection info: collectionDetail slot without an id, ignored",
            "Collection info: defaultCollectionDetail slot without an id, ignored",
            "Collection info: unsupported slot kind collectionMembers, ignored",
        ])
        #expect(Look.rows(screen).isEmpty)
        #expect(log.outcomes.isEmpty)
    }

    // MARK: - A shelf the user made

    @Test("A shelf shows its label, its boxes and its counts, with an edit button")
    func managing() throws {
        library.counts[shelf] = [CollectionCount(title: "Visits", symbol: "eye", value: 7)]
        let screen = makeScreen()
        let window = Look.host(screen)
        defer { Look.unhost(window) }
        screen.present(.collectionDetail(shelf))

        #expect(screen.title == "Correspondence")
        #expect(Look.bar(screen) == [nil, "editTapped"])
        #expect(Look.headers(screen) == ["Shelf label", "On the shelf", "Shelf record"])
        #expect(Look.rows(screen) == [
            [Row(text: "Correspondence")],
            [members(1)],
            [Row(text: "Visits | \(number(7))", symbol: "eye")],
        ])
        // In regular width the members row is information, not a button.
        try Look.tap(screen, 1, 0)
        #expect(log.outcomes.isEmpty)
        #expect(try Look.cell(screen, 1, 0).accessories.isEmpty)
    }

    @Test("A shelf without counts or dates shows no record section")
    func managingWithoutDetails() {
        let screen = makeScreen()
        let window = Look.host(screen)
        defer { Look.unhost(window) }
        screen.present(.collectionDetail(shelf))
        #expect(Look.headers(screen) == ["Shelf label", "On the shelf"])
    }

    @Test("Dates in the app's format and counts are listed in order, the counts grouped by the locale")
    func details() {
        let made = Date(timeIntervalSince1970: 0)
        library.collections[1] = SourceCollection(
            id: shelf, name: "Correspondence", isDefault: false, sourceIDs: [Domain.letters.id],
            createdAt: made, modifiedAt: made)
        library.counts[shelf] = [
            CollectionCount(title: "Visits", symbol: "eye", value: 12345),
            CollectionCount(title: "Flags", symbol: "flag", value: 0),
        ]
        let screen = makeScreen()
        let window = Look.host(screen)
        defer { Look.unhost(window) }
        screen.present(.collectionDetail(shelf))

        let date = "day 0"
        let visits = number(12345)
        #expect(Look.rows(screen).last == [
            Row(text: "Built | \(date)", symbol: "calendar"),
            Row(text: "Last moved | \(date)", symbol: "clock"),
            Row(text: "Visits | \(visits)", symbol: "eye"),
            Row(text: "Flags | \(number(0))", symbol: "flag"),
        ])
    }

    @Test("Two equal counts are two rows")
    func equalCounts() {
        let visits = CollectionCount(title: "Visits", symbol: "eye", value: 0)
        library.counts[shelf] = [visits, visits]
        let screen = makeScreen()
        let window = Look.host(screen)
        defer { Look.unhost(window) }
        screen.present(.collectionDetail(shelf))
        #expect(Look.rows(screen).last == [Row(text: "Visits | \(number(0))", symbol: "eye"), Row(text: "Visits | \(number(0))", symbol: "eye")])
    }

    @Test("A shelf without a label shows the untitled text, faint")
    func untitled() throws {
        library.collections[1] = SourceCollection(
            id: shelf, name: "", isDefault: false, sourceIDs: [Domain.letters.id])
        let screen = makeScreen()
        let window = Look.host(screen)
        defer { Look.unhost(window) }
        screen.present(.collectionDetail(shelf))
        #expect(Look.rows(screen)[0] == [Row(text: "Unlabelled shelf")])
        #expect(try Look.content(screen, 0, 0).textProperties.color == .tertiaryLabel)
        library.collections[1] = SourceCollection(
            id: shelf, name: "Correspondence", isDefault: false, sourceIDs: [Domain.letters.id])
        screen.present(.collectionDetail(shelf))
        #expect(try Look.content(screen, 0, 0).textProperties.color == .label)
    }

    @Test("In compact width the members row asks for the shelf's boxes")
    func compactMembersRow() throws {
        let screen = makeScreen(presentation: .pushed)
        let window = Look.hostCompact(screen)
        defer { Look.unhost(window) }
        screen.present(.collectionDetail(shelf))

        let cell = try Look.cell(screen, 1, 0)
        #expect(Look.row(cell) == members(1))
        #expect(cell.backgroundConfiguration?.backgroundColor == .systemBlue)
        #expect(Look.accessories(cell) == ["disclosureIndicator"])

        try Look.tap(screen, 1, 0)
        #expect(log.outcomes == [.showSecondary(.collectionMembers(shelf))])
    }

    @Test("An empty shelf warns in its members row, orange in compact width")
    func emptyShelf() throws {
        library.setSourceIDs([], of: shelf)
        let regular = makeScreen()
        var window = Look.host(regular)
        regular.present(.collectionDetail(shelf))
        #expect(Look.rows(regular)[1] == [Row(text: "Shelve a box first", symbol: "exclamationmark.triangle")])
        #expect(try Look.content(regular, 1, 0).textProperties.color == .systemOrange)
        Look.unhost(window)

        let compact = makeScreen()
        window = Look.hostCompact(compact)
        defer { Look.unhost(window) }
        compact.present(.collectionDetail(shelf))
        #expect(Look.rows(compact)[1] == [Row(text: "Tap to shelve boxes", symbol: "exclamationmark.triangle")])
        #expect(try Look.cell(compact, 1, 0).backgroundConfiguration?.backgroundColor == .systemOrange)
    }

    @Test("A change of the shelf's boxes redraws the members row a turn later")
    func memberChanges() async {
        let screen = makeScreen()
        let window = Look.host(screen)
        defer { Look.unhost(window) }
        screen.present(.collectionDetail(shelf))

        library.setSourceIDs(Domain.boxes.map(\.id), of: shelf)
        #expect(Look.rows(screen)[1] == [members(1)])
        await mainQueueTurn()
        #expect(Look.rows(screen)[1] == [members(2)])
    }

    @Test("A missing shelf is logged and leaves the rows as they were")
    func missingShelf() {
        let screen = makeScreen()
        let window = Look.host(screen)
        defer { Look.unhost(window) }
        screen.present(.collectionDetail("shelf-gone"))
        #expect(screen.title == "Shelf")
        #expect(Look.rows(screen).isEmpty)
        #expect(log.messages == ["applyManagingSnapshot: collection not found for shelf-go..."])
    }

    // MARK: - Relabelling

    @Test("Edit turns the label into a field and offers the dismantle row")
    func editing() throws {
        let screen = makeScreen()
        let window = Look.host(screen)
        defer { Look.unhost(window) }
        screen.present(.collectionDetail(shelf))

        try Look.tap(screen.navigationItem.rightBarButtonItem)
        #expect(Look.bar(screen) == ["cancelTapped", "doneTapped"])
        #expect(screen.navigationItem.rightBarButtonItem?.isEnabled == false)
        #expect(Look.rows(screen) == [[Row(text: "Correspondence", isField: true)], [Row(text: "Dismantle shelf")]])
        #expect(try Look.content(screen, 1, 0).textProperties.color == .systemRed)
        let header = try Look.header(screen, 0)
        #expect(header.text == "Shelf label")
        #expect(PageInspection.symbolName(header.image) == "pencil")
    }

    @Test("A label taken by another shelf or left empty cannot be saved")
    func invalidLabels() throws {
        library.collections.append(SourceCollection(id: "shelf-parcels", name: "Parcels", isDefault: false, sourceIDs: []))
        let screen = makeScreen()
        let window = Look.host(screen)
        defer { Look.unhost(window) }
        screen.present(.collectionDetail(shelf))
        try Look.tap(screen.navigationItem.rightBarButtonItem)
        let done = try #require(screen.navigationItem.rightBarButtonItem)

        try Look.type("Parcels", into: screen)
        var header = try Look.header(screen, 0)
        #expect(header.text == "Label in use")
        #expect(header.textProperties.color == .systemRed)
        #expect(header.imageProperties.tintColor == .systemRed)
        #expect(PageInspection.symbolName(header.image) == "exclamationmark.triangle")
        #expect(!done.isEnabled)

        try Look.type("   ", into: screen)
        header = try Look.header(screen, 0)
        #expect(header.text == "Label missing")
        #expect(header.textProperties.color == .systemRed)
        #expect(header.imageProperties.tintColor == .systemRed)
        #expect(!done.isEnabled)

        // The default shelf's label is not taken for a shelf the user made.
        try Look.type("Everything", into: screen)
        #expect(try Look.header(screen, 0).text == "Shelf label")
        #expect(done.isEnabled)

        // Its own label is not taken.
        try Look.type("Correspondence", into: screen)
        #expect(try Look.header(screen, 0).text == "Shelf label")
        #expect(done.isEnabled)

        // The field takes no line breaks and at most 50 characters.
        #expect(try Look.type("Two\nlines", into: screen) == false)
        #expect(try Look.type(String(repeating: "x", count: 51), into: screen) == false)
        #expect(try Look.type(String(repeating: "x", count: 50), into: screen))
    }

    @Test("Done saves the trimmed label, retitles the screen and reports the change")
    func relabel() throws {
        let screen = makeScreen()
        let window = Look.host(screen)
        defer { Look.unhost(window) }
        screen.present(.collectionDetail(shelf))
        try Look.tap(screen.navigationItem.rightBarButtonItem)
        try Look.type("  Post  ", into: screen)
        try Look.tap(screen.navigationItem.rightBarButtonItem)

        #expect(library.notes == ["rename \(shelf) to Post", outcome(.collectionChanged(id: shelf))])
        #expect(screen.title == "Post")
        #expect(Look.bar(screen) == [nil, "editTapped"])
        #expect(Look.rows(screen)[0] == [Row(text: "Post")])
    }

    @Test("A shelf may take the default shelf's label")
    func defaultLabel() throws {
        let screen = makeScreen()
        let window = Look.host(screen)
        defer { Look.unhost(window) }
        screen.present(.collectionDetail(shelf))
        try Look.tap(screen.navigationItem.rightBarButtonItem)
        try Look.type("Everything", into: screen)
        try Look.tap(screen.navigationItem.rightBarButtonItem)

        #expect(library.notes == ["rename \(shelf) to Everything", outcome(.collectionChanged(id: shelf))])
        #expect(screen.title == "Everything")
        #expect(log.messages.isEmpty)
    }

    @Test("A label another shelf takes while it is typed is refused, logged and still reported")
    func refusedRelabel() throws {
        let screen = makeScreen()
        let window = Look.host(screen)
        defer { Look.unhost(window) }
        screen.present(.collectionDetail(shelf))
        try Look.tap(screen.navigationItem.rightBarButtonItem)
        try Look.type("Parcels", into: screen)
        library.collections.append(SourceCollection(id: "shelf-parcels", name: "Parcels", isDefault: false, sourceIDs: []))
        try Look.tap(screen.navigationItem.rightBarButtonItem)

        #expect(library.notes == ["rename \(shelf) to Parcels", outcome(.collectionChanged(id: shelf))])
        #expect(screen.title == "Correspondence")
        #expect(log.messages.count == 1)
        #expect(log.messages.first?.hasPrefix("Failed to rename collection: ") == true)
    }

    @Test("Cancel leaves editing at once without edits, and after a question with them")
    func cancelEditing() throws {
        let screen = makeScreen()
        let window = Look.host(screen)
        defer { Look.unhost(window) }
        screen.present(.collectionDetail(shelf))
        try Look.tap(screen.navigationItem.rightBarButtonItem)
        try Look.tap(screen.navigationItem.leftBarButtonItem)
        #expect(Look.bar(screen) == [nil, "editTapped"])
        #expect(screen.presentedViewController == nil)

        try Look.tap(screen.navigationItem.rightBarButtonItem)
        try Look.type("Post", into: screen)
        try Look.tap(screen.navigationItem.leftBarButtonItem)
        let alert = try Look.alert(screen)
        #expect(alert.title == "Scrap the relabel?")
        #expect(alert.message == "The old label stays.")
        #expect(alert.actions.map(\.title) == ["Keep at it", "Scrap"])
        #expect(alert.actions.map(\.style) == [.cancel, .destructive])
        try Look.run("Scrap", in: alert)

        #expect(Look.bar(screen) == [nil, "editTapped"])
        #expect(Look.rows(screen)[0] == [Row(text: "Correspondence")])
        #expect(library.notes.isEmpty)
        #expect(log.outcomes.isEmpty)
    }

    // MARK: - Dismantling

    @Test("The dismantle row asks first, then deletes and reports the shelf")
    func dismantle() throws {
        let screen = makeScreen()
        let window = Look.host(screen)
        defer { Look.unhost(window) }
        screen.present(.collectionDetail(shelf))
        try Look.tap(screen.navigationItem.rightBarButtonItem)
        try Look.tap(screen, 1, 0)

        let alert = try Look.alert(screen)
        #expect(alert.title == "Dismantle shelf")
        #expect(alert.message == "Correspondence comes down")
        #expect(alert.actions.map(\.title) == ["Leave it", "Dismantle"])
        #expect(alert.actions.map(\.style) == [.cancel, .destructive])
        #expect(library.notes.isEmpty)
        try Look.run("Dismantle", in: alert)

        #expect(library.notes == ["delete \(shelf)", outcome(.collectionDeleted(id: shelf))])
        #expect(screen.title == "Shelf")
    }

    @Test("A shelf gone before the question is named by the fallback")
    func dismantleGoneShelf() throws {
        let screen = makeScreen()
        let window = Look.host(screen)
        defer { Look.unhost(window) }
        screen.present(.collectionDetail(shelf))
        try Look.tap(screen.navigationItem.rightBarButtonItem)
        library.collections.removeAll { $0.id == shelf }
        try Look.tap(screen, 1, 0)
        #expect(try Look.alert(screen).message == "a lost shelf comes down")
    }

    // MARK: - The default shelf

    @Test("The default shelf is read-only, with a record section only when it has a record")
    func defaultShelf() throws {
        let screen = makeScreen()
        let window = Look.host(screen)
        defer { Look.unhost(window) }
        screen.present(.defaultCollectionDetail(everything))

        #expect(screen.title == "Everything")
        #expect(Look.bar(screen) == [nil, nil])
        #expect(Look.headers(screen) == ["Archive label", "On the shelf"])
        #expect(Look.rows(screen) == [[Row(text: "Everything")], [members(2)]])
        try Look.tap(screen, 1, 0)
        #expect(log.outcomes.isEmpty)

        library.counts[everything] = [CollectionCount(title: "Visits", symbol: "eye", value: 3)]
        screen.present(.defaultCollectionDetail(everything))
        #expect(Look.headers(screen) == ["Archive label", "On the shelf", "Shelf record"])
        #expect(Look.rows(screen).last == [Row(text: "Visits | \(number(3))", symbol: "eye")])
    }

    @Test("An empty default shelf shows its count, not the warning")
    func emptyDefaultShelf() {
        library.setSourceIDs([], of: everything)
        let screen = makeScreen()
        let window = Look.host(screen)
        defer { Look.unhost(window) }
        screen.present(.defaultCollectionDetail(everything))
        #expect(Look.rows(screen)[1] == [members(0)])
    }

    @Test("In compact width the default shelf's members row asks for the box order")
    func compactDefaultShelf() throws {
        let screen = makeScreen()
        let window = Look.hostCompact(screen)
        defer { Look.unhost(window) }
        screen.present(.defaultCollectionDetail(everything))
        #expect(Look.rows(screen)[1] == [Row(text: "Rearrange boxes", symbol: "arrow.up.arrow.down")])
        #expect(Look.accessories(try Look.cell(screen, 1, 0)) == ["disclosureIndicator"])
        try Look.tap(screen, 1, 0)
        #expect(log.outcomes == [.showSecondary(.collectionMemberOrder(everything))])
    }

    // MARK: - Creating

    @Test("A new shelf starts with the slot's label and cannot be saved bare")
    func creating() throws {
        let screen = makeScreen()
        let window = Look.host(screen)
        defer { Look.unhost(window) }
        screen.present(.newCollection(pendingName: "Shelf 3"))

        #expect(screen.title == "New shelf")
        #expect(Look.bar(screen) == ["cancelTapped", "doneTapped"])
        #expect(screen.navigationItem.rightBarButtonItem?.isEnabled == false)
        #expect(Look.rows(screen) == [
            [Row(text: "Shelf 3", isField: true)],
            [Row(text: "Shelve a box first", symbol: "exclamationmark.triangle")],
        ])
        let header = try Look.header(screen, 0)
        #expect(PageInspection.symbolName(header.image) == "pencil")
        #expect(header.textProperties.color == .tintColor)
        // The pencil comes back once a missing label is filled in.
        try Look.type(" ", into: screen)
        try Look.type("Shelf 4", into: screen)
        #expect(PageInspection.symbolName(try Look.header(screen, 0).image) == "pencil")
    }

    @Test("A new shelf without a label in the slot starts as the new-shelf label")
    func creatingWithoutLabel() {
        let screen = makeScreen()
        let window = Look.host(screen)
        defer { Look.unhost(window) }
        screen.present(FlowSlot(role: .collectionInfo, kind: .newCollection, targetID: nil))
        #expect(Look.rows(screen).first == [Row(text: "New shelf", isField: true)])
    }

    @Test("A new shelf over a draft that already holds boxes can be saved at once")
    func creatingOverDraft() async {
        library.draftMemberIDs = [Domain.letters.id]
        await mainQueueTurn()
        let screen = makeScreen()
        let window = Look.host(screen)
        defer { Look.unhost(window) }
        screen.present(.newCollection(pendingName: "Shelf 3"))
        #expect(screen.navigationItem.rightBarButtonItem?.isEnabled == true)
    }

    @Test("Boxes put on the draft enable Done a turn later; Done builds, fills and reports the shelf")
    func create() async throws {
        let screen = makeScreen()
        let window = Look.host(screen)
        defer { Look.unhost(window) }
        screen.present(.newCollection(pendingName: "Shelf 3"))

        library.draftMemberIDs = [Domain.ledgers.id, Domain.letters.id]
        await mainQueueTurn()
        #expect(screen.navigationItem.rightBarButtonItem?.isEnabled == true)
        #expect(Look.rows(screen)[1] == [members(2)])

        library.clearNotes()
        try Look.tap(screen.navigationItem.rightBarButtonItem)
        #expect(library.notes == [
            "create Shelf 3 as shelf-new-1",
            "set shelf-new-1 [\"\(Domain.ledgers.id)\", \"\(Domain.letters.id)\"]",
            "discard",
            "draft []",
            outcome(.collectionCreated(id: "shelf-new-1")),
        ])
    }

    @Test("In compact width the new shelf's members row asks for the draft's boxes")
    func compactCreating() throws {
        let screen = makeScreen()
        let window = Look.hostCompact(screen)
        defer { Look.unhost(window) }
        screen.present(.newCollection(pendingName: "Shelf 3"))
        #expect(Look.rows(screen)[1] == [Row(text: "Tap to shelve boxes", symbol: "exclamationmark.triangle")])
        try Look.tap(screen, 1, 0)
        #expect(log.outcomes == [.showSecondary(.newCollectionMembers)])
    }

    @Test("Scrapping a new shelf asks, then discards the draft and reports the dismissal")
    func scrapNewShelf() throws {
        let screen = makeScreen()
        let window = Look.host(screen)
        defer { Look.unhost(window) }
        screen.present(.newCollection(pendingName: "Shelf 3"))
        try Look.tap(screen.navigationItem.leftBarButtonItem)

        let alert = try Look.alert(screen)
        #expect(alert.title == "Scrap the shelf?")
        #expect(alert.message == "Nothing is built.")
        #expect(alert.actions.map(\.title) == ["Keep at it", "Scrap"])
        try Look.run("Scrap", in: alert)

        #expect(library.notes == ["discard", "draft []", outcome(.dismissed)])
        #expect(screen.title == "Shelf")
    }

    @Test("The empty slot resets the title and leaves the rows and the bar as they were")
    func emptySlot() {
        let screen = makeScreen()
        let window = Look.host(screen)
        defer { Look.unhost(window) }
        screen.present(.collectionDetail(shelf))
        screen.present(.empty(.collectionInfo))
        #expect(screen.title == "Shelf")
        #expect(Look.bar(screen) == [nil, "editTapped"])
        #expect(log.outcomes.isEmpty)
    }

    // MARK: - In a split view

    @Test("Collapsed in a split view, a shelf offers a close button that reports the dismissal and shows the primary column")
    func collapsedSplit() throws {
        let screen = makeScreen(presentation: .pushed)
        let (window, split) = Look.hostInSplit(screen, collapsed: true)
        defer { Look.unhost(window) }
        screen.present(.collectionDetail(shelf))

        #expect(split.isCollapsed)
        let cell = try Look.cell(screen, 1, 0)
        #expect(cell.backgroundConfiguration?.backgroundColor == .systemBlue)
        #expect(Look.accessories(cell) == ["disclosureIndicator"])
        if #available(iOS 26, *) {
            #expect(Look.bar(screen) == ["closeTapped", "editTapped"])
            try Look.tap(screen.navigationItem.leftBarButtonItem)
            #expect(log.outcomes == [.dismissed])
            #expect(split.shownColumns == [.primary])
        } else {
            #expect(Look.bar(screen) == [nil, "editTapped"])
        }
    }

    @Test("Collapsed in a split view, the default shelf offers close and nothing else")
    func collapsedSplitDefault() {
        let screen = makeScreen(presentation: .pushed)
        let (window, _) = Look.hostInSplit(screen, collapsed: true)
        defer { Look.unhost(window) }
        screen.present(.defaultCollectionDetail(everything))
        if #available(iOS 26, *) {
            #expect(Look.bar(screen) == ["closeTapped", nil])
        } else {
            #expect(Look.bar(screen) == [nil, nil])
        }
    }

    @Test("Scrapping a new shelf in a collapsed split view shows the primary column; expanded, nothing")
    func scrapInSplit() throws {
        for collapsed in [true, false] {
            let screen = makeScreen()
            let (window, split) = Look.hostInSplit(screen, collapsed: collapsed)
            defer { Look.unhost(window) }
            screen.present(.newCollection(pendingName: "Shelf 3"))
            try Look.tap(screen.navigationItem.leftBarButtonItem)
            try Look.run("Scrap", in: try Look.alert(screen))
            #expect(split.shownColumns == (collapsed ? [.primary] : []))
        }
        #expect(library.notes == ["discard", "draft []", outcome(.dismissed), "discard", "draft []", outcome(.dismissed)])
    }

    @Test("Expanded in a split view there is no close button and the members row is information")
    func expandedSplit() throws {
        let screen = makeScreen()
        let (window, split) = Look.hostInSplit(screen, collapsed: false)
        defer { Look.unhost(window) }
        screen.present(.collectionDetail(shelf))

        #expect(!split.isCollapsed)
        #expect(Look.bar(screen) == [nil, "editTapped"])
        #expect(Look.accessories(try Look.cell(screen, 1, 0)).isEmpty)
        try Look.tap(screen, 1, 0)
        #expect(log.outcomes.isEmpty)
    }

    // MARK: - Lifetime

    @Test("The screen is freed after use, though the library lives on")
    func lifetime() async throws {
        weak var gone: CollectionInfoViewController?
        weak var list: UICollectionView?
        func use() throws {
            let screen = makeScreen()
            let window = Look.host(screen)
            gone = screen
            screen.present(.newCollection(pendingName: "Shelf 3"))
            try Look.type("Shelf 4", into: screen)
            screen.present(.collectionDetail(shelf))
            try Look.tap(screen.navigationItem.rightBarButtonItem)
            try Look.type("Shelf 5", into: screen)
            list = Look.collectionView(screen)
            Look.unhost(window)
        }
        try use()
        for _ in 0..<50 where gone != nil || list != nil {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        #expect(gone == nil)
        #expect(list == nil)
        library.setSourceIDs([], of: shelf)
        library.draftMemberIDs = [Domain.letters.id]
        await mainQueueTurn()
    }
}
#endif
