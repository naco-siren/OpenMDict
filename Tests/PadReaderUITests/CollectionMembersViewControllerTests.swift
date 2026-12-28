#if os(iOS)
import Foundation
import Testing
import UIKit
import PadReaderCore
@testable import PadReaderUI

/// Pins what the members editor shows and does over shelves in memory: the
/// empty state, the shelved and stacked boxes of a shelf and of a draft,
/// adding, removing and reordering through the library, the default shelf's
/// order, the look of boxes in each phase, the diagnostics, and that the
/// editor is freed.
@MainActor
@Suite(.serialized)
struct CollectionMembersViewControllerTests {

    typealias Domain = FakeReferenceDomain
    typealias Look = CollectionScreenInspection
    typealias Row = CollectionScreenInspection.Row

    private let library = FakeShelfLibrary()
    private let recorder = CollectionInfoViewControllerTests.LogRecorder()

    private var shelf: String { Domain.correspondence.id }
    private var everything: String { Domain.everything.id }

    private let letters = Row(text: "Letters, 1920–1931", symbol: "shippingbox.fill")
    private let ledgers = Row(text: "Shop Ledgers", symbol: "shippingbox.fill")
    private let stackedLedgers = Row(text: "Shop Ledgers", symbol: "shippingbox")
    private let stackedLetters = Row(text: "Letters, 1920–1931", symbol: "shippingbox")

    private func makeEditor(presentation: ManagementPresentation = .column) -> CollectionMembersViewController {
        let recorder = recorder
        let management = CollectionManagement(
            dataSource: library, strings: Domain.shelfStrings, symbols: Domain.shelfSymbols,
            log: { message, _, _ in recorder.messages.append(message) })
        let editor = CollectionMembersViewController(management: management, presentation: presentation)
        editor.onFinished = { recorder.outcomes.append($0) }
        return editor
    }

    private func placeholder(_ editor: UIViewController) -> EmptyStateView? {
        editor.view.subviews.lazy.compactMap { $0 as? EmptyStateView }.first
    }

    /// Moves a row as a drag does: through the data source UIKit asks.
    private func move(_ editor: UIViewController, from: IndexPath, to: IndexPath) throws {
        let list = try #require(Look.collectionView(editor))
        list.dataSource?.collectionView?(list, moveItemAt: from, to: to)
    }

    // MARK: - Flow

    @Test("It is the collection members flow, keeps its presentation and takes no files")
    func flow() {
        let editor = makeEditor(presentation: .pushed)
        #expect(editor.role == .collectionMembers)
        #expect(editor.presentation == .pushed)
        #expect(editor.handleIncomingFile(URL(fileURLWithPath: "/tmp/box")) == false)
    }

    @Test("Before a slot it shows the empty state under its title")
    func emptyState() throws {
        let editor = makeEditor()
        let window = Look.host(editor)
        defer { Look.unhost(window) }
        #expect(editor.navigationItem.title == "Boxes")
        let empty = try #require(placeholder(editor))
        #expect(!empty.isHidden)
        #expect(PageInspection.texts(empty).contains("No shelf"))
        #expect(PageInspection.texts(empty).contains("Pick a shelf to fill it"))
        #expect(try #require(Look.collectionView(editor)).isHidden)
    }

    @Test("Slots it cannot show are logged and ignored")
    func ignoredSlots() {
        let editor = makeEditor()
        let window = Look.host(editor)
        defer { Look.unhost(window) }
        editor.present(FlowSlot(role: .collectionMembers, kind: .collectionMembers, targetID: nil))
        editor.present(FlowSlot(role: .collectionMembers, kind: .collectionMemberOrder, targetID: nil))
        editor.present(.collectionDetail(shelf))
        #expect(recorder.messages == [
            "Collection members: collectionMembers slot without an id, ignored",
            "Collection members: collectionMemberOrder slot without an id, ignored",
            "Collection members: unsupported slot kind collectionDetail, ignored",
        ])
        #expect(placeholder(editor)?.isHidden == false)
    }

    // MARK: - A shelf

    @Test("A shelf lists its boxes, then the boxes in the stacks")
    func shelfLists() throws {
        let editor = makeEditor()
        let window = Look.host(editor)
        defer { Look.unhost(window) }
        editor.present(.collectionMembers(shelf))

        #expect(placeholder(editor)?.isHidden == true)
        #expect(Look.headers(editor) == ["Shelved here", "In the stacks"])
        #expect(Look.rows(editor) == [[letters], [stackedLedgers]])
        // A shelved box has a remove sign and a handle, a stacked one an add sign.
        #expect(Look.accessories(try Look.cell(editor, 0, 0)) == ["customView", "reorder"])
        #expect(Look.accessories(try Look.cell(editor, 1, 0)) == ["customView"])
        #expect(signs(try Look.cell(editor, 0, 0)) == ["minus.circle.fill"])
        #expect(signs(try Look.cell(editor, 1, 0)) == ["plus.circle.fill"])
    }

    /// The add and remove signs drawn in a cell.
    private func signs(_ cell: UICollectionViewListCell) -> [String] {
        PageInspection.descendants(of: cell).compactMap { PageInspection.symbolName(($0 as? UIImageView)?.image) }
            .filter { $0.hasSuffix(".circle.fill") }
    }

    @Test("A tap shelves a stacked box and stacks a shelved one, at once")
    func addAndRemove() throws {
        let editor = makeEditor()
        let window = Look.host(editor)
        defer { Look.unhost(window) }
        editor.present(.collectionMembers(shelf))

        try Look.tap(editor, 1, 0)
        #expect(library.notes == ["add \(Domain.ledgers.id) to \(shelf)"])
        #expect(Look.rows(editor) == [[letters, ledgers], [Row(text: "Every box shelved")]])

        try Look.tap(editor, 0, 0)
        try Look.tap(editor, 0, 0)
        #expect(library.notes.suffix(2) == [
            "remove \(Domain.letters.id) from \(shelf)", "remove \(Domain.ledgers.id) from \(shelf)",
        ])
        #expect(Look.rows(editor) == [[Row(text: "Bare shelf")], [stackedLetters, stackedLedgers]])

        // Placeholders do nothing.
        try Look.tap(editor, 0, 0)
        #expect(library.notes.count == 3)
        #expect(recorder.outcomes.isEmpty)
    }

    @Test("Shelved boxes can be reordered, stacked ones cannot")
    func reorder() throws {
        library.setSourceIDs(Domain.boxes.map(\.id), of: shelf)
        library.sourceIDs.append("box-maps")
        library.sources["box-maps"] = SourceSummary(title: "Maps", phase: .ready)
        let editor = makeEditor()
        let window = Look.host(editor)
        defer { Look.unhost(window) }
        editor.present(.collectionMembers(shelf))

        try move(editor, from: IndexPath(item: 1, section: 0), to: IndexPath(item: 0, section: 0))
        #expect(library.notes == ["set \(shelf) [\"\(Domain.ledgers.id)\", \"\(Domain.letters.id)\"]"])
        let list = try #require(Look.collectionView(editor))
        #expect(list.dragInteractionEnabled)
        #expect(list.dataSource?.collectionView?(list, canMoveItemAt: IndexPath(item: 0, section: 0)) == true)
        #expect(list.dataSource?.collectionView?(list, canMoveItemAt: IndexPath(item: 0, section: 1)) == false)
    }

    @Test("A box the library does not hold shows the start of its id, grey")
    func unknownMember() throws {
        library.setSourceIDs(["box-unknown-0042"], of: shelf)
        let editor = makeEditor()
        let window = Look.host(editor)
        defer { Look.unhost(window) }
        editor.present(.collectionMembers(shelf))
        #expect(Look.rows(editor)[0] == [Row(text: "box-unkn", symbol: "shippingbox.fill")])
        #expect(try Look.content(editor, 0, 0).textProperties.color == .secondaryLabel)
    }

    @Test("A box's text colour follows its phase", arguments: [
        (SourcePhase.unloaded, UIColor.secondaryLabel), (.loading, .secondaryLabel),
        (.failed, .systemRed), (.described, .label), (.ready, .label),
    ])
    func phases(phase: SourcePhase, color: UIColor) throws {
        library.sources[Domain.letters.id] = SourceSummary(title: "Letters, 1920–1931", phase: phase)
        let editor = makeEditor()
        let window = Look.host(editor)
        defer { Look.unhost(window) }
        editor.present(.collectionMembers(shelf))
        #expect(try Look.content(editor, 0, 0).textProperties.color == color)
        editor.present(.collectionMemberOrder(everything))
        #expect(try Look.content(editor, 0, 0).textProperties.color == color)
    }

    @Test("A missing shelf leaves the rows as they were")
    func missingShelf() {
        let editor = makeEditor()
        let window = Look.host(editor)
        defer { Look.unhost(window) }
        editor.present(.collectionMembers("shelf-gone"))
        #expect(placeholder(editor)?.isHidden == true)
        #expect(Look.rows(editor).isEmpty)
    }

    // MARK: - A new shelf

    @Test("A new shelf's boxes are the draft's, changed in place")
    func draft() throws {
        let editor = makeEditor()
        let window = Look.host(editor)
        defer { Look.unhost(window) }
        editor.present(.newCollectionMembers)
        #expect(Look.rows(editor) == [[Row(text: "Bare shelf")], [stackedLetters, stackedLedgers]])

        try Look.tap(editor, 1, 1)
        try Look.tap(editor, 1, 0)
        #expect(library.draftMemberIDs == [Domain.ledgers.id, Domain.letters.id])
        #expect(Look.rows(editor) == [[ledgers, letters], [Row(text: "Every box shelved")]])

        try move(editor, from: IndexPath(item: 1, section: 0), to: IndexPath(item: 0, section: 0))
        #expect(library.draftMemberIDs == [Domain.letters.id, Domain.ledgers.id])

        try Look.tap(editor, 0, 0)
        #expect(library.draftMemberIDs == [Domain.ledgers.id])
        #expect(library.collections.count == 2)
    }

    // MARK: - The default shelf

    @Test("The default shelf's boxes are only reordered")
    func order() throws {
        let editor = makeEditor()
        let window = Look.host(editor)
        defer { Look.unhost(window) }
        editor.present(.collectionMemberOrder(everything))

        #expect(Look.headers(editor) == ["Box order"])
        #expect(Look.rows(editor) == [[letters, ledgers]])
        #expect(Look.accessories(try Look.cell(editor, 0, 0)) == ["reorder"])

        try Look.tap(editor, 0, 0)
        #expect(library.notes.isEmpty)

        try move(editor, from: IndexPath(item: 1, section: 0), to: IndexPath(item: 0, section: 0))
        #expect(library.notes == ["set \(everything) [\"\(Domain.ledgers.id)\", \"\(Domain.letters.id)\"]"])
    }

    @Test("An empty default shelf says it has no boxes")
    func emptyOrder() {
        library.setSourceIDs([], of: everything)
        let editor = makeEditor()
        let window = Look.host(editor)
        defer { Look.unhost(window) }
        editor.present(.collectionMemberOrder(everything))
        #expect(Look.rows(editor) == [[Row(text: "No boxes")]])
    }

    @Test("The editor switches between lists and back to the empty state")
    func switching() {
        let editor = makeEditor()
        let window = Look.host(editor)
        defer { Look.unhost(window) }
        editor.present(.collectionMemberOrder(everything))
        editor.present(.collectionMembers(shelf))
        #expect(Look.rows(editor) == [[letters], [stackedLedgers]])
        editor.present(.collectionMemberOrder(everything))
        #expect(Look.rows(editor) == [[letters, ledgers]])
        editor.present(.empty(.collectionMembers))
        #expect(placeholder(editor)?.isHidden == false)
        #expect(Look.collectionView(editor)?.isHidden == true)
        #expect(recorder.outcomes.isEmpty)
    }

    @Test("A slot shown before the view loads is drawn when it loads")
    func beforeLoad() {
        let editor = makeEditor()
        editor.present(.collectionMembers(shelf))
        let window = Look.host(editor)
        defer { Look.unhost(window) }
        #expect(Look.rows(editor) == [[letters], [stackedLedgers]])
    }

    // MARK: - Lifetime

    @Test("The editor is freed after use, though the library lives on")
    func lifetime() async throws {
        weak var gone: CollectionMembersViewController?
        weak var list: UICollectionView?
        func use() throws {
            let editor = makeEditor()
            let window = Look.host(editor)
            gone = editor
            editor.present(.collectionMembers(shelf))
            try Look.tap(editor, 1, 0)
            editor.present(.collectionMemberOrder(everything))
            editor.present(.newCollectionMembers)
            list = Look.collectionView(editor)
            Look.unhost(window)
        }
        try use()
        for _ in 0..<50 where gone != nil || list != nil {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        #expect(gone == nil)
        #expect(list == nil)
    }
}
#endif
