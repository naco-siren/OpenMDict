#if os(iOS)
import Foundation
import Testing
import UIKit
import PadReaderCore
@testable import PadReaderUI

/// Pins what the history list shows and does over a provider that notes
/// every call: rows and their look, the date headings, removals, the
/// clear-all confirmation, the bar, the empty state, taps, reloads on
/// `changes`, and that the list is freed.
@MainActor
@Suite(.serialized)
struct HistoryListViewControllerTests {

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

    /// Opened an hour ago.
    let harbour = Domain.row(Domain.letters.papers[0], in: Domain.letters, date: Self.date(2026, 3, 18, 14))
    /// Opened yesterday.
    let reply = Domain.row(Domain.letters.papers[2], in: Domain.letters, date: Self.date(2026, 3, 17))
    /// Opened four days ago, at noon.
    let march = Domain.row(Domain.ledgers.papers[0], in: Domain.ledgers, date: Self.date(2026, 3, 14))
    /// Opened four days ago, earlier that morning.
    let midsummer = Domain.row(Domain.ledgers.papers[1], in: Domain.ledgers, date: Self.date(2026, 3, 14, 9))
    /// Opened today, in a box the archive no longer holds; no title.
    let lost = Domain.lostRow(key: "loose/sheet-09.txt", date: Self.date(2026, 3, 18, 10))

    var standardRows: [EntryRow] { [harbour, reply, march, midsummer] }

    static func heading(_ bucket: DateBucket) -> String {
        Domain.historyStrings.dateTitle(bucket)
    }

    // MARK: - Hosting

    private func makeList(_ fake: FakeHistory) -> HistoryListViewController {
        let list = HistoryListViewController(provider: fake, strings: Domain.historyStrings)
        list.now = { Self.now }
        list.calendar = { Self.gregorian }
        return list
    }

    /// The list, shown in a window and laid out.
    private func hosted(_ fake: FakeHistory) -> (HistoryListViewController, UIWindow) {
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

    private func sections(_ list: HistoryListViewController) -> [String] {
        list.dataSource.snapshot().sectionIdentifiers
    }

    private func items(_ list: HistoryListViewController, in section: String) -> [EntryRow] {
        list.dataSource.snapshot().itemIdentifiers(inSection: section)
    }

    private func cell(_ list: HistoryListViewController, for row: EntryRow) throws -> UICollectionViewListCell {
        list.collectionView.layoutIfNeeded()
        let indexPath = try #require(list.dataSource.indexPath(for: row))
        return try #require(list.collectionView.cellForItem(at: indexPath) as? UICollectionViewListCell)
    }

    private func content(_ list: HistoryListViewController, for row: EntryRow) throws -> UIListContentConfiguration {
        try #require(try cell(list, for: row).contentConfiguration as? UIListContentConfiguration)
    }

    /// The text of every visible row, in list order.
    private func visibleTexts(_ list: HistoryListViewController) -> [String] {
        let collectionView = list.collectionView
        collectionView.layoutIfNeeded()
        return collectionView.indexPathsForVisibleItems.sorted().compactMap { indexPath in
            let cell = collectionView.cellForItem(at: indexPath) as? UICollectionViewListCell
            return (cell?.contentConfiguration as? UIListContentConfiguration)?.text
        }
    }

    private func header(_ list: HistoryListViewController, section: Int) -> UICollectionViewListCell? {
        list.collectionView.layoutIfNeeded()
        return list.collectionView.supplementaryView(
            forElementKind: UICollectionView.elementKindSectionHeader,
            at: IndexPath(item: 0, section: section)
        ) as? UICollectionViewListCell
    }

    private func headerText(_ list: HistoryListViewController, section: Int) -> String? {
        (header(list, section: section)?.contentConfiguration as? UIListContentConfiguration)?.text
    }

    /// Runs an alert action's handler, as a tap on it would. UIAlertAction
    /// offers no public way to run its handler; it keeps it under the key
    /// `handler`.
    private func run(_ action: UIAlertAction) throws {
        typealias Handler = @convention(block) (UIAlertAction) -> Void
        let handler = try #require(action.value(forKey: "handler") as AnyObject?)
        unsafeBitCast(handler, to: Handler.self)(action)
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
        let fake = FakeHistory(rows: standardRows + [lost])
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
        let fake = FakeHistory(rows: [harbour, lost, named])
        let (list, window) = hosted(fake)
        defer { unhost(list, window) }

        let available = try content(list, for: harbour)
        #expect(available.text == "From the Harbour Office")
        #expect(available.textProperties.color == .label)
        #expect(available.secondaryText == Domain.letters.title)
        #expect(available.secondaryTextProperties.color == .secondaryLabel)
        #expect(PageInspection.symbolName(available.image) == "clock")
        #expect(available.imageProperties.tintColor == .secondaryLabel)
        #expect(try cell(list, for: harbour).accessories.isEmpty)

        let unnamed = try content(list, for: lost)
        #expect(unnamed.textProperties.color == .secondaryLabel)
        #expect(unnamed.secondaryText == "Box missing")
        #expect(unnamed.secondaryTextProperties.color == .tertiaryLabel)
        #expect(PageInspection.symbolName(unnamed.image) == "clock")
        #expect(unnamed.imageProperties.tintColor == .tertiaryLabel)
        #expect(try cell(list, for: lost).accessories.isEmpty)

        let withName = try content(list, for: named)
        #expect(withName.textProperties.color == .secondaryLabel)
        #expect(withName.secondaryText == "Lost Box \u{00B7} Box missing")
        #expect(withName.secondaryTextProperties.color == .tertiaryLabel)
        #expect(withName.imageProperties.tintColor == .tertiaryLabel)
    }

    @Test("Rows are grouped under date headings, newest first; undated rows are not listed")
    func dateSections() throws {
        let undated = Domain.lostRow(key: "loose/sheet-11.txt", date: nil)
        let fake = FakeHistory(rows: standardRows + [undated])
        let (list, window) = hosted(fake)
        defer { unhost(list, window) }

        let today = Self.heading(.today)
        let yesterday = Self.heading(.yesterday)
        let fourDays = Self.heading(.daysAgo(4))
        #expect(sections(list) == [today, yesterday, fourDays])
        #expect(today.hasPrefix("read: "))
        #expect(items(list, in: today) == [harbour])
        #expect(items(list, in: yesterday) == [reply])
        #expect(items(list, in: fourDays) == [march, midsummer])
        #expect(!list.dataSource.snapshot().itemIdentifiers.contains(undated))
        for (index, title) in [today, yesterday, fourDays].enumerated() {
            #expect(headerText(list, section: index) == title)
            #expect(header(list, section: index)?.isHidden == false)
        }
    }

    // MARK: - Removing

    @Test("A row's delete action removes it at once, without a confirmation")
    func swipeRemoves() throws {
        let fake = FakeHistory(rows: standardRows)
        let (list, window) = hosted(fake)
        defer { unhost(list, window) }

        let indexPath = try #require(list.dataSource.indexPath(for: reply))
        let configuration = try #require(list.swipeActions(at: indexPath))
        #expect(configuration.actions.count == 1)
        let action = try #require(configuration.actions.first)
        #expect(action.style == .destructive)
        #expect(action.title == "Strike")
        #expect(PageInspection.symbolName(action.image) == "trash")

        let calls = fake.historyEntriesCalls
        var completed: Bool?
        action.handler(action, UIView()) { completed = $0 }

        #expect(list.presentedViewController == nil)
        #expect(fake.removed.map(\.entry) == [reply.entry])
        #expect(fake.historyEntriesCalls == calls + 1)
        #expect(!list.dataSource.snapshot().itemIdentifiers.contains(reply))
        #expect(completed == true)
    }

    @Test("Confirming clear-all removes the whole history and shows the empty state")
    func clearAllDelete() throws {
        let fake = FakeHistory(rows: standardRows)
        let (list, window) = hosted(fake)
        defer { unhost(list, window) }

        let alert = list.clearAllAlert()
        #expect(alert.title == "Empty the log?")
        #expect(alert.message == "Every reading goes.")
        #expect(alert.actions.map(\.title) == ["Keep", "Strike"])
        #expect(alert.actions.map(\.style) == [.cancel, .destructive])
        let calls = fake.historyEntriesCalls
        try run(alert.actions[1])
        #expect(fake.removeAllCount == 1)
        #expect(fake.historyEntriesCalls == calls + 1)
        #expect(list.dataSource.snapshot().numberOfItems == 0)
        #expect(list.emptyView.isHidden == false)
        #expect(list.collectionView.isHidden)
    }

    @Test("The clear-all button presents its confirmation and removes nothing yet")
    func clearAllButtonWiring() throws {
        let fake = FakeHistory(rows: standardRows)
        let (list, window) = hosted(fake)
        defer { unhost(list, window) }

        list.clearAllButton.primaryAction?.performWithSender(nil, target: nil)
        let alert = try #require(list.presentedViewController as? UIAlertController)
        #expect(alert.title == "Empty the log?")
        #expect(alert.message == "Every reading goes.")
        #expect(fake.removeAllCount == 0)
    }

    @Test("The bar's stand-in for the clear-all button presents the same confirmation")
    func representativeItemWiring() throws {
        guard #available(iOS 16, *) else { return }
        let fake = FakeHistory(rows: standardRows)
        let (list, window) = hosted(fake)
        defer { unhost(list, window) }

        let groups = list.navigationItem.trailingItemGroups
        try #require(groups.count == 1)
        let representative = try #require(groups[0].representativeItem)
        #expect(representative !== list.clearAllButton)
        representative.primaryAction?.performWithSender(nil, target: nil)
        let alert = try #require(list.presentedViewController as? UIAlertController)
        #expect(alert.title == "Empty the log?")
        #expect(alert.message == "Every reading goes.")
        #expect(fake.removeAllCount == 0)
    }

    @Test("The overflow menu's one action is a destructive clear-all that presents its confirmation")
    func overflowMenuWiring() throws {
        let fake = FakeHistory(rows: standardRows)
        let (list, window) = hosted(fake)
        defer { unhost(list, window) }

        let actions = list.overflowMenu.children.compactMap { $0 as? UIAction }
        try #require(actions.count == 1)
        #expect(actions[0].title == "Empty log")
        #expect(actions[0].attributes.contains(.destructive))
        actions[0].performWithSender(nil, target: nil)
        let alert = try #require(list.presentedViewController as? UIAlertController)
        #expect(alert.title == "Empty the log?")
        #expect(fake.removeAllCount == 0)
    }

    // MARK: - Bar and empty state

    @Test("The bar holds one optional clear-all group; the title is the bar's only")
    func navigationBar() throws {
        let fake = FakeHistory(rows: standardRows)
        let (list, window) = hosted(fake)
        defer { unhost(list, window) }

        #expect(list.navigationItem.title == "Reading log")
        #expect(list.title == nil)
        #expect(list.clearAllButton.title == "Empty log")
        #expect(PageInspection.symbolName(list.clearAllButton.image) == "trash")

        guard #available(iOS 16, *) else { return }
        let item = list.navigationItem
        #expect(item.style == .navigator)
        #expect(item.leadingItemGroups.isEmpty)
        #expect(item.centerItemGroups.isEmpty)
        let groups = item.trailingItemGroups
        try #require(groups.count == 1)
        #expect(groups[0].barButtonItems == [list.clearAllButton])
        let representative = try #require(groups[0].representativeItem)
        #expect(representative.title == "Empty log")
        #expect(PageInspection.symbolName(representative.image) == "trash")
        // A group offers no public way to read its kind or identifier; its
        // description names both.
        #expect(String(describing: groups[0]).contains("customizationIdentifier='clearAll' optional"))
    }

    @Test("An empty history shows its empty state and disables clear-all")
    func emptyState() throws {
        let fake = FakeHistory()
        let (list, window) = hosted(fake)
        defer { unhost(list, window) }

        #expect(list.emptyView.isHidden == false)
        let texts = PageInspection.texts(list.emptyView)
        #expect(texts.contains("Nothing read"))
        #expect(texts.contains("Read a paper to log it here."))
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
        let fake = FakeHistory(rows: [harbour, lost])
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
        let fake = FakeHistory(rows: [harbour, reply])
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
        let fake = FakeHistory(rows: standardRows)
        let list = makeList(fake)
        #expect(!list.isViewLoaded)
        list.reload()
        #expect(list.isViewLoaded)
        #expect(fake.historyEntriesCalls == 2)
    }

    // MARK: - Lifetime

    @Test("The list and its provider are freed once the list is let go")
    func lifetime() async throws {
        weak var weakList: HistoryListViewController?
        weak var weakFake: FakeHistory?
        try autoreleasepool {
            let fake = FakeHistory(rows: standardRows)
            let (list, window) = hosted(fake)
            list.reload()
            _ = list.swipeActions(at: IndexPath(item: 0, section: 0))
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
