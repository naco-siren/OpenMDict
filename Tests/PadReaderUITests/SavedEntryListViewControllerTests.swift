#if os(iOS)
import Foundation
import Testing
import UIKit
import PadReaderCore
@testable import PadReaderUI

/// Pins what the saved-entry list shows and does over a provider that
/// notes every call: rows and their look, the three orders in both
/// directions, the sort menu, removals and their confirmations, the bar,
/// the empty state, taps, reloads on `changes`, and that the list is freed.
@MainActor
@Suite(.serialized)
struct SavedEntryListViewControllerTests {

    typealias Domain = FakeReferenceDomain

    // MARK: - Clock

    static let zone = TimeZone(identifier: "America/Los_Angeles")!

    static let gregorian: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }()

    static func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
        gregorian.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    /// 2026-03-18 15:00 in Los Angeles.
    static let now = date(2026, 3, 18, 15)

    // MARK: - Rows

    /// Saved an hour ago.
    let harbour = Domain.row(Domain.letters.papers[0], in: Domain.letters, date: Self.date(2026, 3, 18, 14))
    /// Saved yesterday.
    let reply = Domain.row(Domain.letters.papers[2], in: Domain.letters, date: Self.date(2026, 3, 17))
    /// Saved four days ago, at noon.
    let march = Domain.row(Domain.ledgers.papers[0], in: Domain.ledgers, date: Self.date(2026, 3, 14))
    /// Saved four days ago, earlier that morning.
    let midsummer = Domain.row(Domain.ledgers.papers[1], in: Domain.ledgers, date: Self.date(2026, 3, 14, 9))
    /// Saved today, in a box the archive no longer holds; no title.
    let lost = Domain.lostRow(key: "loose/sheet-09.txt", date: Self.date(2026, 3, 18, 10))

    var standardRows: [EntryRow] { [harbour, reply, march, midsummer] }

    static func heading(_ bucket: DateBucket) -> String {
        Domain.savedEntryStrings.dateTitle(bucket)
    }

    // MARK: - Hosting

    private func makeList(_ fake: FakeSavedEntries) -> SavedEntryListViewController {
        let list = SavedEntryListViewController(provider: fake, strings: Domain.savedEntryStrings)
        list.now = { Self.now }
        list.calendar = { Self.gregorian }
        return list
    }

    /// The list, shown in a window and laid out.
    private func hosted(_ fake: FakeSavedEntries) -> (SavedEntryListViewController, UIWindow) {
        let list = makeList(fake)
        let window = PageInspection.hostController(list)
        list.collectionView.layoutIfNeeded()
        return (list, window)
    }

    /// Takes the list down. The test host never finishes a presentation,
    /// so an alert stays until the window goes.
    private func unhost(_ list: UIViewController, _ window: UIWindow) {
        list.presentedViewController?.dismiss(animated: false)
        window.isHidden = true
        window.rootViewController = nil
    }

    // MARK: - Inspection

    private func sections(_ list: SavedEntryListViewController) -> [EntryListSection] {
        list.dataSource.snapshot().sectionIdentifiers
    }

    private func items(_ list: SavedEntryListViewController, in section: EntryListSection) -> [EntryRow] {
        list.dataSource.snapshot().itemIdentifiers(inSection: section)
    }

    private func cell(_ list: SavedEntryListViewController, for row: EntryRow) throws -> UICollectionViewListCell {
        list.collectionView.layoutIfNeeded()
        let indexPath = try #require(list.dataSource.indexPath(for: row))
        return try #require(list.collectionView.cellForItem(at: indexPath) as? UICollectionViewListCell)
    }

    private func content(_ list: SavedEntryListViewController, for row: EntryRow) throws -> UIListContentConfiguration {
        try #require(try cell(list, for: row).contentConfiguration as? UIListContentConfiguration)
    }

    /// The text of every visible row, in list order.
    private func visibleTexts(_ list: SavedEntryListViewController) -> [String] {
        let collectionView = list.collectionView
        collectionView.layoutIfNeeded()
        return collectionView.indexPathsForVisibleItems.sorted().compactMap { indexPath in
            let cell = collectionView.cellForItem(at: indexPath) as? UICollectionViewListCell
            return (cell?.contentConfiguration as? UIListContentConfiguration)?.text
        }
    }

    private func header(_ list: SavedEntryListViewController, section: Int) -> UICollectionViewListCell? {
        list.collectionView.layoutIfNeeded()
        return list.collectionView.supplementaryView(
            forElementKind: UICollectionView.elementKindSectionHeader,
            at: IndexPath(item: 0, section: section)
        ) as? UICollectionViewListCell
    }

    /// The count label at the end of a row: a label outside the row's
    /// content view.
    private func countLabel(_ cell: UICollectionViewListCell) -> UILabel? {
        let inContent = Set(PageInspection.descendants(of: cell.contentView).map(ObjectIdentifier.init))
        return PageInspection.descendants(of: cell)
            .compactMap { $0 as? UILabel }
            .first { !inContent.contains(ObjectIdentifier($0)) }
    }

    /// Runs an alert action's handler, as a tap on it would. UIAlertAction
    /// offers no public way to run its handler; it keeps it under the key
    /// `handler`.
    private func run(_ action: UIAlertAction) throws {
        typealias Handler = @convention(block) (UIAlertAction) -> Void
        let handler = try #require(action.value(forKey: "handler") as AnyObject?)
        unsafeBitCast(handler, to: Handler.self)(action)
    }

    private func actions(_ menu: UIMenu) -> [UIAction] {
        menu.children.compactMap { $0 as? UIAction }
    }

    private func submenus(_ list: SavedEntryListViewController) throws -> (orders: UIMenu, directions: UIMenu) {
        let menu = try #require(list.sortButton.menu)
        let children = menu.children.compactMap { $0 as? UIMenu }
        try #require(children.count == 2)
        return (children[0], children[1])
    }

    private func headerText(_ list: SavedEntryListViewController, section: Int) -> String? {
        (header(list, section: section)?.contentConfiguration as? UIListContentConfiguration)?.text
    }

    /// Gives UIKit a few turns of the main queue to release what it holds
    /// until then.
    private func settle(until freed: @MainActor () -> Bool) async throws {
        for _ in 0..<20 where !freed() {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    // MARK: - Rows

    @Test("Rows show their titles, and a row without one its key")
    func rowsShowTitles() throws {
        let fake = FakeSavedEntries(rows: standardRows + [lost])
        let (list, window) = hosted(fake)
        defer { unhost(list, window) }

        let texts = visibleTexts(list)
        #expect(texts == [
            "From the Harbour Office", "loose/sheet-09.txt", "A Reply in Winter",
            "Accounts for March", "Stock Taken at Midsummer",
        ])
        for row in standardRows {
            #expect(!texts.contains(row.entry.key))
        }
    }

    @Test("Rows of available sources are drawn plainly; the others dimmed and marked")
    func availabilityLook() throws {
        let named = Domain.lostRow(key: "loose/sheet-10.txt", date: Self.date(2026, 3, 18, 9), sourceTitle: "Lost Box")
        let fake = FakeSavedEntries(rows: [harbour, lost, named])
        let (list, window) = hosted(fake)
        defer { unhost(list, window) }

        let available = try content(list, for: harbour)
        #expect(available.text == "From the Harbour Office")
        #expect(available.textProperties.color == .label)
        #expect(available.secondaryText == Domain.letters.title)
        #expect(available.secondaryTextProperties.color == .secondaryLabel)
        #expect(PageInspection.symbolName(available.image) == "bookmark")
        #expect(available.imageProperties.tintColor == .secondaryLabel)

        let unnamed = try content(list, for: lost)
        #expect(unnamed.textProperties.color == .secondaryLabel)
        #expect(unnamed.secondaryText == "Box missing")
        #expect(unnamed.secondaryTextProperties.color == .tertiaryLabel)
        #expect(PageInspection.symbolName(unnamed.image) == "bookmark")
        #expect(unnamed.imageProperties.tintColor == .tertiaryLabel)

        let withName = try content(list, for: named)
        #expect(withName.textProperties.color == .secondaryLabel)
        #expect(withName.secondaryText == "Lost Box \u{00B7} Box missing")
        #expect(withName.secondaryTextProperties.color == .tertiaryLabel)
        #expect(withName.imageProperties.tintColor == .tertiaryLabel)
    }

    // MARK: - Orders

    @Test("The saved-date order groups under date headings, newest first; ascending turns it around")
    func savedDateOrder() throws {
        let undated = Domain.lostRow(key: "loose/sheet-11.txt", date: nil)
        let fake = FakeSavedEntries(rows: standardRows + [undated])
        let (list, window) = hosted(fake)
        defer { unhost(list, window) }

        let today = Self.heading(.today)
        let yesterday = Self.heading(.yesterday)
        let fourDays = Self.heading(.daysAgo(4))
        #expect(sections(list) == [.dateGroup(today), .dateGroup(yesterday), .dateGroup(fourDays)])
        #expect(items(list, in: .dateGroup(today)) == [harbour])
        #expect(items(list, in: .dateGroup(yesterday)) == [reply])
        #expect(items(list, in: .dateGroup(fourDays)) == [march, midsummer])
        #expect(!list.dataSource.snapshot().itemIdentifiers.contains(undated))
        for (index, title) in [today, yesterday, fourDays].enumerated() {
            #expect(headerText(list, section: index) == title)
            #expect(header(list, section: index)?.isHidden == false)
        }

        list.updateSorting(isAscending: true)
        #expect(sections(list) == [.dateGroup(fourDays), .dateGroup(yesterday), .dateGroup(today)])
        #expect(items(list, in: .dateGroup(fourDays)) == [midsummer, march])
        #expect(!list.dataSource.snapshot().itemIdentifiers.contains(undated))
        #expect(headerText(list, section: 0) == fourDays)
    }

    @Test("The last-opened order groups by the last opening; entries never opened come last")
    func lastOpenedOrder() throws {
        let fake = FakeSavedEntries(rows: standardRows, usage: [
            harbour.entry: EntryUsage(lastOpenedAt: Self.date(2026, 3, 16, 9), openCount: 1),
            reply.entry: EntryUsage(lastOpenedAt: Self.date(2026, 3, 16, 15), openCount: 2),
            march.entry: EntryUsage(lastOpenedAt: Self.date(2026, 3, 18, 13), openCount: 4),
        ])
        let (list, window) = hosted(fake)
        defer { unhost(list, window) }

        list.updateSorting(mode: .byLastOpened)
        let today = Self.heading(.today)
        let twoDays = Self.heading(.daysAgo(2))
        #expect(sections(list) == [.dateGroup(today), .dateGroup(twoDays), .dateGroup("Never read")])
        #expect(items(list, in: .dateGroup(today)) == [march])
        #expect(items(list, in: .dateGroup(twoDays)) == [reply, harbour])
        #expect(items(list, in: .dateGroup("Never read")) == [midsummer])
        #expect(headerText(list, section: 2) == "Never read")

        // Ascending: the never-opened group first, groups oldest first,
        // and the rows inside a group still newest first.
        list.updateSorting(isAscending: true)
        #expect(sections(list) == [.dateGroup("Never read"), .dateGroup(twoDays), .dateGroup(today)])
        #expect(items(list, in: .dateGroup(twoDays)) == [reply, harbour])
    }

    @Test("The open-count order is one untitled section with each row's count at its end")
    func openCountOrder() throws {
        let fake = FakeSavedEntries(rows: standardRows, usage: [
            harbour.entry: EntryUsage(lastOpenedAt: Self.date(2026, 3, 16), openCount: 3),
            march.entry: EntryUsage(lastOpenedAt: Self.date(2026, 3, 15), openCount: 7),
            midsummer.entry: EntryUsage(lastOpenedAt: Self.date(2026, 3, 14), openCount: 1),
        ])
        let (list, window) = hosted(fake)
        defer { unhost(list, window) }

        list.updateSorting(mode: .byOpenCount)
        #expect(sections(list) == [.all])
        #expect(items(list, in: .all) == [march, harbour, midsummer, reply])
        let headerView = header(list, section: 0)
        #expect(headerView?.isHidden == true)
        #expect(headerView?.contentConfiguration == nil)

        let expected: [(EntryRow, String)] = [(march, "7"), (harbour, "3"), (midsummer, "1"), (reply, "0")]
        for (row, count) in expected {
            let label = try #require(countLabel(try cell(list, for: row)))
            #expect(label.text == count)
            #expect(label.font == .monospacedDigitSystemFont(ofSize: 15, weight: .regular))
            #expect(label.textColor == .secondaryLabel)
        }

        list.updateSorting(isAscending: true)
        #expect(items(list, in: .all) == [reply, midsummer, harbour, march])
    }

    @Test("Leaving the open-count order takes the counts off the rows")
    func leavingOpenCountOrder() throws {
        let fake = FakeSavedEntries(rows: [harbour, reply], usage: [
            harbour.entry: EntryUsage(lastOpenedAt: Self.date(2026, 3, 16), openCount: 3),
        ])
        let (list, window) = hosted(fake)
        defer { unhost(list, window) }

        list.updateSorting(mode: .byOpenCount)
        #expect(try cell(list, for: harbour).accessories.count == 1)

        list.updateSorting(mode: .bySavedDate)
        #expect(try cell(list, for: harbour).accessories.isEmpty)
        #expect(try cell(list, for: reply).accessories.isEmpty)
    }

    @Test("The sort menu offers the orders and the directions, and checks the current ones")
    func sortMenu() throws {
        let fake = FakeSavedEntries(rows: standardRows)
        let (list, window) = hosted(fake)
        defer { unhost(list, window) }

        var (orders, directions) = try submenus(list)
        #expect(orders.options.contains(.displayInline))
        #expect(directions.options.contains(.displayInline))
        #expect(actions(orders).map(\.title) == ["Date flagged", "Last read", "Times read"])
        #expect(actions(orders).map { PageInspection.symbolName($0.image) } == ["calendar", "clock", "sum"])
        #expect(actions(orders).map(\.state) == [.on, .off, .off])
        #expect(actions(directions).map(\.title) == ["Oldest first", "Newest first"])
        #expect(actions(directions).map { PageInspection.symbolName($0.image) } == ["arrow.up", "arrow.down"])
        #expect(actions(directions).map(\.state) == [.off, .on])

        actions(directions)[0].performWithSender(nil, target: nil)
        #expect(list.isAscending)
        (orders, directions) = try submenus(list)
        #expect(actions(directions).map(\.state) == [.on, .off])

        // Choosing an order starts it descending.
        actions(orders)[1].performWithSender(nil, target: nil)
        #expect(list.sortMode == .byLastOpened)
        #expect(list.isAscending == false)
        (orders, directions) = try submenus(list)
        #expect(actions(orders).map(\.state) == [.off, .on, .off])
        #expect(actions(directions).map(\.state) == [.off, .on])
    }

    // MARK: - Removing

    @Test("A row's remove action asks first; Keep keeps it and Delete removes it")
    func swipeAndAlert() throws {
        let fake = FakeSavedEntries(rows: standardRows)
        let (list, window) = hosted(fake)
        defer { unhost(list, window) }

        let indexPath = try #require(list.dataSource.indexPath(for: harbour))
        let configuration = try #require(list.swipeActions(at: indexPath))
        #expect(configuration.actions.count == 1)
        let action = try #require(configuration.actions.first)
        #expect(action.style == .destructive)
        #expect(action.title == "Unflag")
        #expect(PageInspection.symbolName(action.image) == "bookmark.slash")

        var completions: [Bool] = []
        let keepAlert = list.removalAlert(for: harbour) { completions.append($0) }
        #expect(keepAlert.title == "Unflag")
        #expect(keepAlert.message == "From the Harbour Office in \(Domain.letters.title) loses its flag")
        #expect(keepAlert.actions.map(\.title) == ["Keep", "Unflag now"])
        #expect(keepAlert.actions.map(\.style) == [.cancel, .destructive])
        try run(keepAlert.actions[0])
        #expect(completions == [false])
        #expect(fake.removed.isEmpty)

        #expect(list.removalAlert(for: lost) { _ in }.message == "loose/sheet-09.txt in  loses its flag")

        let calls = fake.savedEntriesCalls
        let deleteAlert = list.removalAlert(for: harbour) { completions.append($0) }
        try run(deleteAlert.actions[1])
        #expect(fake.removed.map(\.entry) == [harbour.entry])
        #expect(fake.savedEntriesCalls == calls + 1)
        #expect(!list.dataSource.snapshot().itemIdentifiers.contains(harbour))
        #expect(completions == [false, true])
    }

    @Test("The remove action presents the confirmation and removes nothing yet")
    func swipeWiring() throws {
        let fake = FakeSavedEntries(rows: standardRows)
        let (list, window) = hosted(fake)
        defer { unhost(list, window) }

        let indexPath = try #require(list.dataSource.indexPath(for: reply))
        let action = try #require(list.swipeActions(at: indexPath)?.actions.first)
        var completed: Bool?
        action.handler(action, UIView()) { completed = $0 }

        let alert = try #require(list.presentedViewController as? UIAlertController)
        #expect(alert.title == "Unflag")
        #expect(fake.removed.isEmpty)
        #expect(completed == nil)
    }

    @Test("The clear-all button presents its confirmation and removes nothing yet")
    func clearAllButtonWiring() throws {
        let fake = FakeSavedEntries(rows: standardRows)
        let (list, window) = hosted(fake)
        defer { unhost(list, window) }

        list.clearAllButton.primaryAction?.performWithSender(nil, target: nil)
        let alert = try #require(list.presentedViewController as? UIAlertController)
        #expect(alert.title == "Unflag everything")
        #expect(alert.message == "Every flag goes.")
        #expect(fake.removeAllCount == 0)
    }

    @Test("The bar's stand-in for the clear-all button presents the same confirmation")
    func representativeItemWiring() throws {
        guard #available(iOS 16, *) else { return }
        let fake = FakeSavedEntries(rows: standardRows)
        let (list, window) = hosted(fake)
        defer { unhost(list, window) }

        let groups = list.navigationItem.trailingItemGroups
        try #require(groups.count == 2)
        let representative = try #require(groups[1].representativeItem)
        #expect(representative !== list.clearAllButton)
        representative.primaryAction?.performWithSender(nil, target: nil)
        let alert = try #require(list.presentedViewController as? UIAlertController)
        #expect(alert.title == "Unflag everything")
        #expect(alert.message == "Every flag goes.")
        #expect(fake.removeAllCount == 0)
    }

    @Test("Confirming clear-all removes every row and shows the empty state")
    func clearAllDelete() throws {
        let fake = FakeSavedEntries(rows: standardRows)
        let (list, window) = hosted(fake)
        defer { unhost(list, window) }

        let alert = list.clearAllAlert()
        #expect(alert.actions.map(\.title) == ["Keep", "Unflag now"])
        #expect(alert.actions.map(\.style) == [.cancel, .destructive])
        let calls = fake.savedEntriesCalls
        try run(alert.actions[1])
        #expect(fake.removeAllCount == 1)
        #expect(fake.savedEntriesCalls == calls + 1)
        #expect(list.dataSource.snapshot().numberOfItems == 0)
        #expect(list.emptyView.isHidden == false)
        #expect(list.collectionView.isHidden)
    }

    // MARK: - Bar and empty state

    @Test("The bar holds the sort button and an optional clear-all group")
    func navigationBar() throws {
        let fake = FakeSavedEntries(rows: standardRows)
        let (list, window) = hosted(fake)
        defer { unhost(list, window) }

        #expect(list.title == "Flagged papers")
        #expect(list.sortButton.title == "Arrange")
        #expect(PageInspection.symbolName(list.sortButton.image) == "line.3.horizontal.decrease")
        #expect(list.clearAllButton.title == "Unflag everything")
        #expect(PageInspection.symbolName(list.clearAllButton.image) == "trash")

        guard #available(iOS 16, *) else { return }
        let item = list.navigationItem
        #expect(item.style == .navigator)
        #expect(item.leadingItemGroups.isEmpty)
        #expect(item.centerItemGroups.isEmpty)
        let groups = item.trailingItemGroups
        try #require(groups.count == 2)
        #expect(groups[0].barButtonItems == [list.sortButton])
        #expect(groups[0].representativeItem == nil)
        #expect(groups[1].barButtonItems == [list.clearAllButton])
        #expect(groups[1].representativeItem != nil)
        // A group offers no public way to read its kind or identifier; its
        // description names both.
        #expect(String(describing: groups[1]).contains("customizationIdentifier='clearAll' optional"))
        #expect(!String(describing: groups[0]).contains("optional"))
    }

    @Test("An empty list shows its empty state and disables clear-all")
    func emptyState() throws {
        let fake = FakeSavedEntries()
        let (list, window) = hosted(fake)
        defer { unhost(list, window) }

        #expect(list.emptyView.isHidden == false)
        let texts = PageInspection.texts(list.emptyView)
        #expect(texts.contains("Nothing flagged"))
        #expect(texts.contains("Flag a paper to keep it here."))
        #expect(list.collectionView.isHidden)
        #expect(list.clearAllButton.isEnabled == false)
        if #available(iOS 16, *) {
            let representative = try #require(list.navigationItem.trailingItemGroups.last?.representativeItem)
            #expect(representative.isEnabled)
        }
    }

    // MARK: - Taps and reloads

    @Test("A tap passes its row on, whether or not its source is available")
    func tapSelects() throws {
        let fake = FakeSavedEntries(rows: [harbour, lost])
        let (list, window) = hosted(fake)
        defer { unhost(list, window) }

        var selected: [EntryRow] = []
        list.onSelect = { selected.append($0) }
        let collectionView = list.collectionView
        for row in [harbour, lost] {
            let indexPath = try #require(list.dataSource.indexPath(for: row))
            collectionView.delegate?.collectionView?(collectionView, didSelectItemAt: indexPath)
        }
        #expect(selected.map(\.entry) == [harbour.entry, lost.entry])
        #expect(selected.map(\.title) == [harbour.title, nil])
    }

    @Test("A change is read a main-queue turn after it is reported, and every row is redrawn")
    func changesReloadLater() async throws {
        let fake = FakeSavedEntries(rows: [harbour, reply])
        let (list, window) = hosted(fake)
        defer { unhost(list, window) }

        let renamed = EntryRow(
            entry: harbour.entry, title: "From the Harbour Office, revised", date: harbour.date,
            sourceTitle: harbour.sourceTitle, isSourceAvailable: true, recordID: harbour.recordID
        )
        // The store reports first and changes after, as a published
        // property does.
        fake.send()
        fake.rows = [renamed, reply, march]

        #expect(list.dataSource.snapshot().itemIdentifiers.map(\.entry) == [harbour.entry, reply.entry])
        #expect(visibleTexts(list) == ["From the Harbour Office", "A Reply in Winter"])

        await mainQueueTurn()
        #expect(list.dataSource.snapshot().itemIdentifiers.map(\.entry) == [harbour.entry, reply.entry, march.entry])
        #expect(visibleTexts(list) == ["From the Harbour Office, revised", "A Reply in Winter", "Accounts for March"])
    }

    @Test("Reloading before the view is loaded loads it and reads the rows twice")
    func reloadBeforeLoad() {
        let fake = FakeSavedEntries(rows: standardRows)
        let list = makeList(fake)
        #expect(!list.isViewLoaded)
        list.reload()
        #expect(list.isViewLoaded)
        #expect(fake.savedEntriesCalls == 2)
    }

    // MARK: - Lifetime

    @Test("The list and its provider are freed once the list is let go")
    func lifetime() async throws {
        weak var weakList: SavedEntryListViewController?
        weak var weakFake: FakeSavedEntries?
        try autoreleasepool {
            let fake = FakeSavedEntries(rows: standardRows)
            let (list, window) = hosted(fake)
            list.reload()
            list.updateSorting(mode: .byOpenCount)
            _ = list.swipeActions(at: IndexPath(item: 0, section: 0))
            _ = list.removalAlert(for: harbour) { _ in }
            _ = list.clearAllAlert()
            try #require(list.dataSource.snapshot().numberOfItems == 4)
            unhost(list, window)
            weakList = list
            weakFake = fake
        }
        try await settle { weakList == nil && weakFake == nil }
        #expect(weakList == nil)
        #expect(weakFake == nil)
    }
}
#endif
