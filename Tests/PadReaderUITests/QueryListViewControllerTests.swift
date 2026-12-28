#if os(iOS)
import Foundation
import Testing
import UIKit
import PadReaderCore
@testable import PadReaderUI

/// Pins what the query list shows and does over scripted sessions and a
/// reading log in memory: its three states, when changes are drawn, the
/// source names, taps, scopes, the empty states, the bar, menus, removals,
/// and that the list is freed.
@MainActor
@Suite(.serialized)
struct QueryListViewControllerTests {

    typealias Domain = FakeReferenceDomain

    // MARK: - What is searched

    @Test("The list hands the app the very selection it was given, also before the view loads")
    func loadingASelection() {
        let desk = makeDesk(FakeHistory(), place: nil)
        let first = FakeSpot(.collection(Domain.everything.id))
        let twin = FakeSpot(.collection(Domain.everything.id))
        desk.load(first)
        desk.load(twin)
        #expect(!desk.isViewLoaded)
        #expect(desk.loaded.map { $0 as? FakeSpot === first } == [true, false])
        #expect(desk.loaded.map { $0 as? FakeSpot === twin } == [false, true])

        // A list that does not search by selection ignores it.
        let plain = QueryListViewController(history: FakeHistory())
        plain.load(first)
        #expect(plain.context == nil)
    }

    @Test("An opened entry counts as found in the context's scope")
    func recordedScope() {
        let desk = makeDesk(FakeHistory(), place: nil)
        #expect(desk.recordedScope == nil)
        desk.place = Self.box
        #expect(desk.recordedScope == .source(Domain.letters.id))
        desk.place = Self.shelf
        #expect(desk.recordedScope == .collection(Domain.everything.id))
    }

    // MARK: - The archive's list

    /// The list as an app subclasses it: shelves and boxes to search, and
    /// two or three scopes with a session each.
    @MainActor
    final class FindingDesk: QueryListViewController {
        var place: QueryListContext?
        var offered = [QueryScopeDescriptor(id: "titles", title: "Titles"),
                       QueryScopeDescriptor(id: "themes", title: "Themes")]
        var sessions: [String: ScriptedQuerySession] = [:]
        /// The scopes asked for, each with the query of the session before.
        var asked: [String] = []
        var closedNote: EmptyStateView.Configuration?
        var menuActions: [UIAction] = []
        var menuOpenings: [QueryOpening] = []
        /// What a tap does instead of the row's own action.
        var instead: QueryRowAction?
        var hidesFound = false
        /// The spots the list was told to search, in order.
        var loaded: [any ScopeSelection] = []

        override func load(_ selection: any ScopeSelection) { loaded.append(selection) }
        override var context: QueryListContext? { place }
        override var noContextSymbol: String { "archivebox" }
        override var scopes: [QueryScopeDescriptor] { offered }
        override func session(for scopeID: String, replacing current: (any QuerySession)?) -> (any QuerySession)? {
            asked.append("\(scopeID) after '\(current?.currentQuery ?? "none")'")
            return sessions[scopeID]
        }
        override func visibleSections(of found: [QuerySection]) -> [QuerySection] {
            hidesFound ? [] : super.visibleSections(of: found)
        }
        override func emptyState() -> EmptyStateView.Configuration? { closedNote ?? super.emptyState() }
        override func contextMenuActions(for opening: QueryOpening) -> [UIAction] {
            menuOpenings.append(opening)
            return menuActions
        }
        override func rowToSelect(_ row: QueryRow) -> QueryRow {
            instead.map { QueryRow(title: row.title, sourceTitle: "Decided late", symbol: row.symbol, action: $0) } ?? row
        }
    }

    static let shelf = QueryListContext(scope: .collection(Domain.everything.id), title: "Everything", symbol: "folder")
    static let box = QueryListContext(scope: .source(Domain.letters.id), title: Domain.letters.title, symbol: "archivebox")

    // MARK: - Rows

    static let zone = TimeZone(identifier: "America/Los_Angeles")!
    static let gregorian: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }()
    static func date(_ day: Int, _ hour: Int = 12) -> Date {
        gregorian.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour))!
    }

    let harbour = Domain.row(Domain.letters.papers[0], in: Domain.letters, date: Self.date(18, 14))
    let march = Domain.row(Domain.ledgers.papers[0], in: Domain.ledgers, date: Self.date(17))
    let lost = Domain.lostRow(key: "loose/sheet-09.txt", date: Self.date(18, 10))

    let winter = Domain.queryRow(Domain.letters.papers[2], in: Domain.letters)
    let midsummer = Domain.queryRow(Domain.ledgers.papers[1], in: Domain.ledgers)
    static func term(_ text: String) -> QueryRow {
        QueryRow(title: text, symbol: "questionmark", action: .search(text))
    }

    // MARK: - Hosting

    /// The clipboard has a fixed text, so its row shows before iOS 16, too.
    private func makeDesk(
        _ log: FakeHistory, titles: ScriptedQuerySession = ScriptedQuerySession(),
        place: QueryListContext? = Self.shelf,
        clipboard: QueryClipboardPolicy = QueryClipboardPolicy(fixedText: "fog")
    ) -> FindingDesk {
        let desk = FindingDesk(history: log, strings: Domain.queryListStrings, clipboard: clipboard)
        desk.now = { Self.date(18, 15) }
        desk.calendar = { Self.gregorian }
        desk.place = place
        desk.sessions["titles"] = titles
        desk.session = titles
        return desk
    }

    /// Shows the list in a navigation controller in a window.
    private func host(_ desk: FindingDesk) -> UIWindow {
        PageInspection.hostController(UINavigationController(rootViewController: desk))
    }

    private func unhost(_ window: UIWindow) {
        window.isHidden = true
        window.rootViewController = nil
    }

    /// A list that counts as active, so that its field can be typed in
    /// without a presentation.
    private func activeDesk(
        _ log: FakeHistory = FakeHistory(), titles: ScriptedQuerySession, place: QueryListContext? = Self.shelf
    ) -> (FindingDesk, UIWindow) {
        let desk = makeDesk(log, titles: titles, place: place)
        desk.isAlwaysActive = true
        return (desk, host(desk))
    }

    // MARK: - Inspection

    /// Each section as its heading and its rows' texts.
    private func picture(_ desk: FindingDesk) -> [String] {
        desk.tableView.layoutIfNeeded()
        return (0..<desk.tableView.numberOfSections).map { section in
            let rows = (0..<desk.tableView.numberOfRows(inSection: section)).map { row in
                let content = content(desk, section, row)
                return [content?.text, content?.secondaryText].compactMap { $0 }.joined(separator: " / ")
            }
            let heading = desk.tableView.dataSource?.tableView?(desk.tableView, titleForHeaderInSection: section)
            return "\(heading ?? "nil"): \(rows.joined(separator: ", "))"
        }
    }

    private func content(_ desk: FindingDesk, _ section: Int, _ row: Int) -> UIListContentConfiguration? {
        let cell = desk.tableView.cellForRow(at: IndexPath(row: row, section: section))
        return cell?.contentConfiguration as? UIListContentConfiguration
    }

    private func emptyTexts(_ desk: FindingDesk) -> [String]? {
        #expect(desk.tableView.isHidden == !desk.emptyStateView.isHidden)
        return desk.emptyStateView.isHidden ? nil : PageInspection.texts(desk.emptyStateView)
    }

    private func emptySymbol(_ desk: FindingDesk) -> String? {
        func images(in view: UIView) -> [UIImage] {
            view.subviews.flatMap { [($0 as? UIImageView)?.image].compactMap { $0 } + images(in: $0) }
        }
        return images(in: desk.emptyStateView).lazy.compactMap(PageInspection.symbolName).first
    }

    private func tap(_ desk: FindingDesk, _ section: Int, _ row: Int) {
        desk.tableView.delegate?.tableView?(desk.tableView, didSelectRowAt: IndexPath(row: row, section: section))
    }

    // MARK: - History

    @Test("While the field is not active the list shows the context's history by date, without lost sources")
    func historyInACollection() {
        let log = FakeHistory()
        log.scopedRows[.collection(Domain.everything.id)] = [harbour, lost, march]
        let desk = makeDesk(log)
        let window = host(desk)
        defer { unhost(window) }

        #expect(picture(desk) == [
            "read: today: From the Harbour Office / \(Domain.letters.title)",
            "read: yesterday: Accounts for March / \(Domain.ledgers.title)",
        ])
        #expect(log.scopesRead.allSatisfy { $0 == .collection(Domain.everything.id) })
        #expect(PageInspection.symbolName(content(desk, 0, 0)?.image) == "clock")
        #expect(emptyTexts(desk) == nil)
    }

    @Test("A new context brings its history, title and symbol; in one source no row names it")
    func contextChange() {
        let log = FakeHistory(rows: [march])
        log.scopedRows[.source(Domain.letters.id)] = [harbour]
        let desk = makeDesk(log)
        let window = host(desk)
        defer { unhost(window) }
        #expect(desk.navigationItem.backButtonTitle == "Everything")

        desk.place = Self.box
        desk.contextDidChange()
        #expect(picture(desk) == ["read: today: From the Harbour Office"])
        let title = desk.navigationItem.titleView as? UIStackView
        #expect((title?.arrangedSubviews.last as? UILabel)?.text == Domain.letters.title)
        #expect(PageInspection.symbolName((title?.arrangedSubviews.first as? UIImageView)?.image) == "archivebox")
        #expect(desk.navigationItem.backButtonTitle == Domain.letters.title)

        desk.place = nil
        desk.contextDidChange()
        #expect(desk.navigationItem.titleView == nil)
        #expect(desk.navigationItem.backButtonTitle == Domain.letters.title)
        #expect(emptyTexts(desk) == ["Pick a shelf"])
        #expect(log.scopesRead.last == .some(nil))
    }

    @Test("A change to the history is read a main-queue turn after it is reported")
    func historyChangesLater() async {
        let log = FakeHistory(rows: [harbour])
        let desk = makeDesk(log)
        let window = host(desk)
        defer { unhost(window) }

        log.send()
        log.rows = [harbour, march]
        #expect(picture(desk).count == 1)
        await mainQueueTurn()
        #expect(picture(desk).count == 2)
    }

    @Test("Only history rows can be removed, and the list waits for the provider to report it")
    func removing() async {
        let log = FakeHistory(rows: [harbour, march])
        let titles = ScriptedQuerySession()
        let (desk, window) = activeDesk(log, titles: titles)
        defer { unhost(window) }

        // The clipboard row comes first.
        #expect(!desk.canRemoveRow(at: IndexPath(row: 0, section: 0)))
        #expect(desk.canRemoveRow(at: IndexPath(row: 0, section: 1)))
        desk.removeRow(at: IndexPath(row: 0, section: 1))
        #expect(log.removed == [harbour])
        #expect(desk.numberOfSections() == 3)
        log.send()
        await mainQueueTurn()
        #expect(desk.numberOfSections() == 2)

        desk.removeRow(at: IndexPath(row: 9, section: 9))
        titles.papers.rows = [winter]
        desk.setSearchText("winter")
        desk.syncWithSession()
        #expect(!desk.canRemoveRow(at: IndexPath(row: 0, section: 0)))
        desk.removeRow(at: IndexPath(row: 0, section: 0))
        #expect(log.removed == [harbour])
    }

    @Test("An empty history says so, with a button to the whole one")
    func emptyHistory() throws {
        let desk = makeDesk(FakeHistory(rows: [lost]))
        let window = host(desk)
        defer { unhost(window) }
        var asked = 0
        desk.onViewAllHistory = { asked += 1 }

        let texts = try #require(emptyTexts(desk))
        #expect(texts.contains("Nothing read in Everything"))
        #expect(texts.contains("Read a paper of this shelf."))
        let button = try #require(PageInspection.descendants(of: desk.emptyStateView).compactMap { $0 as? UIButton }.first)
        #expect(button.configuration?.title == "The whole log")
        PageInspection.tap(button)
        #expect(asked == 1)
    }

    // MARK: - Found rows

    @Test("The text in the field is the session's query; its sections with rows show in order, each from a collection with its source")
    func foundRows() async {
        let titles = ScriptedQuerySession()
        let (desk, window) = activeDesk(titles: titles)
        defer { unhost(window) }

        desk.setSearchText("winter")
        #expect(titles.queries == ["winter"])
        titles.terms.rows = [Self.term("summer")]
        await mainQueueTurn()
        #expect(picture(desk) == ["Try instead: summer"])
        titles.papers.rows = [winter, midsummer]
        await mainQueueTurn()
        #expect(picture(desk) == [
            "Papers: A Reply in Winter / \(Domain.letters.title), Stock Taken at Midsummer / \(Domain.ledgers.title)",
            "Try instead: summer",
        ])
        #expect(PageInspection.symbolName(content(desk, 0, 0)?.image) == "doc.text")

        // The context is asked for at each drawing.
        desk.place = Self.box
        desk.rebuildSections()
        #expect(picture(desk).first == "Papers: A Reply in Winter, Stock Taken at Midsummer")

        desk.setSearchText("  ")
        #expect(desk.heading(ofSection: 0) == "In hand")
    }

    @Test("Sections set in one turn are drawn one after the other, in the order they were set")
    func sectionsInOrder() async {
        final class DrawingDesk: QueryListViewController {
            var drawn: [String] = []
            override func visibleSections(of found: [QuerySection]) -> [QuerySection] {
                drawn.append(found.map { "\($0.id) \($0.rows.count)" }.joined(separator: ", "))
                return super.visibleSections(of: found)
            }
        }
        let titles = ScriptedQuerySession()
        let desk = DrawingDesk(history: FakeHistory())
        desk.isAlwaysActive = true
        desk.session = titles
        let window = PageInspection.hostController(desk)
        defer { unhost(window) }
        desk.setSearchText("w")
        await mainQueueTurn()

        desk.drawn = []
        titles.terms.rows = [Self.term("a"), Self.term("b")]
        titles.papers.rows = [winter]
        titles.papers.rows = [winter]
        titles.terms.rows = []
        #expect(desk.drawn == [])
        await mainQueueTurn()
        #expect(desk.drawn == ["papers 0, terms 2", "papers 1, terms 2", "papers 1, terms 2", "papers 1, terms 0"])
    }

    @Test("While nothing is found the list says what the search is doing, then that there is nothing")
    func searchingAndNothing() async throws {
        let titles = ScriptedQuerySession()
        let (desk, window) = activeDesk(titles: titles)
        defer { unhost(window) }

        titles.isSettled = false
        desk.setSearchText("fog")
        await mainQueueTurn()
        #expect(emptyTexts(desk)?.contains("Looking through the boxes") == true)
        titles.statusMessage = "Asking the night clerk"
        await mainQueueTurn()
        #expect(emptyTexts(desk)?.contains("Asking the night clerk") == true)
        titles.isSettled = true
        await mainQueueTurn()
        #expect(emptyTexts(desk)?.contains("No paper for fog") == true)
        titles.papers.rows = [winter]
        await mainQueueTurn()
        #expect(emptyTexts(desk) == nil)

        // Rows the app leaves out still count as found.
        desk.hidesFound = true
        desk.rebuildSections()
        #expect(desk.numberOfSections() == 0)
        #expect(emptyTexts(desk) == nil)

        desk.closedNote = .compact(icon: "lock", title: "Closed today", message: nil)
        desk.rebuildSections()
        #expect(emptyTexts(desk)?.contains("Closed today") == true)
    }

    // MARK: - Taps

    @Test("A found row opens its entry with its title, source and fragment")
    func openingCarriesTheFragment() throws {
        let titles = ScriptedQuerySession(query: "winter", papers: [winter])
        let (desk, window) = activeDesk(FakeHistory(rows: [harbour]), titles: titles)
        defer { unhost(window) }
        var opened: [QueryOpening] = []
        desk.onOpen = { opened.append($0) }

        tap(desk, 1, 0)
        #expect(opened == [QueryOpening(entry: harbour.entry, title: "From the Harbour Office",
                                        sourceTitle: Domain.letters.title)])
        desk.setSearchText("winter")
        desk.syncWithSession()
        tap(desk, 0, 0)
        let paper = Domain.letters.papers[2]
        #expect(opened.last == QueryOpening(
            entry: EntryReference(sourceID: Domain.letters.id, key: paper.key), title: paper.title,
            sourceTitle: Domain.letters.title, fragment: "p2"))
        #expect(paper.fragment == "p2")
        tap(desk, 4, 4)
        #expect(opened.count == 2)
    }

    @Test("A term goes into the field")
    func searchRow() {
        let titles = ScriptedQuerySession()
        titles.terms.rows = [Self.term("summer")]
        let (desk, window) = activeDesk(titles: titles)
        defer { unhost(window) }
        desk.setSearchText("sumer")
        desk.syncWithSession()
        tap(desk, 0, 0)
        #expect(desk.searchController.searchBar.text == "summer")
        #expect(titles.queries == ["sumer", "summer"])
    }

    @Test("A row can send its text to another scope, which is selected for it and drops the rows it had")
    func searchInAnotherScope() {
        let titles = ScriptedQuerySession(query: "old", papers: [winter])
        let themes = ScriptedQuerySession(query: "cold", papers: [
            QueryRow(title: "frost", symbol: "snow", action: .search("frost", scopeID: "titles")),
            QueryRow(title: "ice", symbol: "snow", action: .search("ice", scopeID: "places")),
        ])
        let (desk, window) = activeDesk(titles: titles)
        defer { unhost(window) }
        desk.sessions["themes"] = themes
        desk.scopeButtonTapped(at: 1)

        // A scope the bar does not offer leaves the current one.
        tap(desk, 0, 1)
        #expect(desk.currentScopeID == "themes")
        #expect(themes.queries == ["ice"])

        tap(desk, 0, 0)
        #expect(desk.currentScopeID == "titles")
        #expect(desk.searchController.searchBar.selectedScopeButtonIndex == 0)
        #expect(desk.searchController.searchBar.text == "frost")
        #expect(titles.queries == ["frost"])
        #expect(desk.numberOfSections() == 0)
        #expect(emptyTexts(desk)?.contains("Looking through the boxes") == true)

        // A row that names the current scope searches there, too.
        titles.papers.rows = [QueryRow(title: "thaw", symbol: "snow", action: .search("thaw", scopeID: "titles"))]
        desk.syncWithSession()
        tap(desk, 0, 0)
        #expect(titles.queries == ["frost", "thaw"])
    }

    @Test("The app can give a tap another action, asked for at the tap")
    func decidedAtTheTap() {
        let titles = ScriptedQuerySession(query: "w", papers: [winter, Self.term("summer")])
        let (desk, window) = activeDesk(titles: titles)
        defer { unhost(window) }
        desk.setSearchText("w")
        desk.syncWithSession()
        var opened: [QueryOpening] = []
        desk.onOpen = { opened.append($0) }

        desk.instead = .open(march.entry, fragment: "p1")
        tap(desk, 0, 1)
        #expect(opened == [QueryOpening(entry: march.entry, title: "summer", sourceTitle: "Decided late", fragment: "p1")])
        // The menu goes by the row itself.
        #expect(desk.contextMenu(at: IndexPath(row: 1, section: 0)) == nil)
        desk.instead = .search("elsewhere")
        tap(desk, 0, 0)
        #expect(opened.count == 1)
        #expect(desk.searchController.searchBar.text == "elsewhere")
    }

    // MARK: - Scopes

    @Test("Each scope keeps its own query, and its rows show at once")
    func scopesKeepTheirQueries() async {
        let titles = ScriptedQuerySession()
        let themes = ScriptedQuerySession(query: "harvest", papers: [midsummer])
        let (desk, window) = activeDesk(titles: titles)
        defer { unhost(window) }
        desk.sessions["themes"] = themes
        desk.setSearchText("winter")
        titles.papers.rows = [winter]
        await mainQueueTurn()
        #expect(desk.currentScopeID == nil)

        desk.scopeButtonTapped(at: 1)
        #expect(desk.asked == ["themes after 'winter'"])
        #expect(desk.session === themes)
        #expect(desk.searchController.searchBar.text == "harvest")
        #expect(themes.queries == [])
        #expect(picture(desk) == ["Papers: Stock Taken at Midsummer / \(Domain.ledgers.title)"])
        // What the other session finds meanwhile is not drawn.
        titles.papers.rows = [winter, winter]
        await mainQueueTurn()
        #expect(desk.numberOfRows(inSection: 0) == 1)

        desk.scopeButtonTapped(at: 1)
        desk.scopeButtonTapped(at: 5)
        #expect(desk.asked.count == 1)
        desk.scopeButtonTapped(at: 0)
        #expect(desk.searchController.searchBar.text == "winter")
        #expect(desk.numberOfRows(inSection: 0) == 2)
    }

    @Test("A scope that is no longer offered gives way to the first; a single scope has no bar")
    func reloadingScopes() {
        let titles = ScriptedQuerySession(query: "winter")
        let (desk, window) = activeDesk(titles: titles)
        defer { unhost(window) }
        desk.sessions["themes"] = ScriptedQuerySession()
        let bar = desk.searchController.searchBar
        #expect(bar.scopeButtonTitles == ["Titles", "Themes"])
        #expect(bar.showsScopeBar)
        desk.scopeButtonTapped(at: 1)

        desk.reloadScopes()
        #expect(desk.currentScopeID == "themes")
        desk.offered.removeLast()
        desk.reloadScopes()
        #expect(desk.shownScopes.map(\.id) == ["titles"])
        #expect(bar.scopeButtonTitles == ["Titles"])
        #expect(!bar.showsScopeBar)
        #expect(desk.currentScopeID == "titles")
        #expect(desk.session === titles)
        #expect(bar.text == "winter")
    }

    @Test("The current scope stays selected when the ones before it change, and the first gives way like any other")
    func scopesChangingPlaces() {
        let titles = ScriptedQuerySession(), themes = ScriptedQuerySession(), places = ScriptedQuerySession()
        let (desk, window) = activeDesk(titles: titles)
        defer { unhost(window) }
        desk.sessions["themes"] = themes
        desk.sessions["places"] = places
        let bar = desk.searchController.searchBar
        let all = ["titles", "themes", "places", "notes"].map { QueryScopeDescriptor(id: $0, title: $0) }
        desk.offered = all
        desk.reloadScopes()
        #expect(desk.asked.isEmpty)
        #expect(bar.selectedScopeButtonIndex == 0)

        desk.scopeButtonTapped(at: 2)
        desk.offered.remove(at: 1)
        desk.reloadScopes()
        #expect(desk.session === places)
        #expect(bar.selectedScopeButtonIndex == 1)
        desk.offered = all
        desk.reloadScopes()
        #expect(desk.session === places)
        #expect(bar.selectedScopeButtonIndex == 2)

        desk.scopeButtonTapped(at: 0)
        desk.offered.removeFirst()
        desk.reloadScopes()
        #expect(desk.session === themes)
        #expect(desk.currentScopeID == "themes")
        #expect(bar.selectedScopeButtonIndex == 0)
    }

    @Test("A first scope that nobody selected keeps its place or gives way, too")
    func implicitFirstScope() {
        let titles = ScriptedQuerySession(), themes = ScriptedQuerySession()
        let (desk, window) = activeDesk(titles: titles)
        defer { unhost(window) }
        desk.sessions["themes"] = themes
        desk.offered.reverse()
        desk.reloadScopes()
        #expect(desk.session === titles)
        #expect(desk.currentScopeID == "titles")
        #expect(desk.searchController.searchBar.selectedScopeButtonIndex == 1)

        let (other, otherWindow) = activeDesk(titles: titles)
        defer { unhost(otherWindow) }
        other.sessions["themes"] = themes
        other.offered.removeFirst()
        other.reloadScopes()
        #expect(other.session === themes)
        #expect(other.currentScopeID == "themes")
    }

    @Test("A list that is given no session asks for the first scope's when it loads")
    func firstSession() async {
        let titles = ScriptedQuerySession(papers: [winter])
        let desk = FindingDesk(history: FakeHistory(), strings: Domain.queryListStrings)
        desk.isAlwaysActive = true
        desk.sessions["titles"] = titles
        let window = host(desk)
        defer { unhost(window) }
        #expect(desk.asked == ["titles after 'none'"])
        #expect(desk.session === titles)
        #expect(desk.currentScopeID == nil)
        desk.setSearchText("winter")
        #expect(titles.queries == ["winter"])
        #expect(desk.heading(ofSection: 0) == "Papers")
        titles.papers.rows = [winter, midsummer]
        await mainQueueTurn()
        #expect(desk.numberOfRows(inSection: 0) == 2)
    }

    @Test("A list whose first scopes come later asks for the first one's session then, for the text in the field")
    func firstScopesLater() {
        let titles = ScriptedQuerySession(papers: [winter])
        let desk = FindingDesk(history: FakeHistory(), strings: Domain.queryListStrings)
        desk.isAlwaysActive = true
        desk.sessions["titles"] = titles
        let scopes = desk.offered
        desk.offered = []
        let window = host(desk)
        defer { unhost(window) }
        desk.setSearchText("winter")
        #expect(desk.asked.isEmpty)

        desk.offered = scopes
        desk.reloadScopes()
        #expect(desk.asked == ["titles after 'none'"])
        #expect(desk.session === titles)
        #expect(titles.queries == ["winter"])
        #expect(desk.heading(ofSection: 0) == "Papers")
    }

    @Test("Without a session the field searches nothing and the last sections stay")
    func scopeWithoutASession() {
        let titles = ScriptedQuerySession()
        let (desk, window) = activeDesk(titles: titles)
        defer { unhost(window) }
        titles.papers.rows = [winter]
        desk.setSearchText("winter")
        desk.syncWithSession()
        desk.scopeButtonTapped(at: 1)
        #expect(desk.session == nil)
        #expect(desk.searchController.searchBar.text?.isEmpty != false)
        desk.setSearchText("other")
        #expect(titles.queries == ["winter"])
        #expect(desk.heading(ofSection: 0) == "Papers")
        desk.syncWithSession()
        #expect(desk.numberOfRows(inSection: 0) == 1)
    }

    // MARK: - Field, clipboard, bar

    @Test("Resetting empties the field, the session and the rows")
    func reset() {
        let titles = ScriptedQuerySession()
        let desk = makeDesk(FakeHistory(rows: [harbour]), titles: titles)
        let window = host(desk)
        defer { unhost(window) }
        desk.setSearchText("winter")
        #expect(desk.hasSearchText)
        desk.resetSearchState()
        #expect(!desk.hasSearchText)
        #expect(titles.clearCount == 1)
        #expect(picture(desk) == ["read: today: From the Harbour Office / \(Domain.letters.title)"])
    }

    @Test("A fixed clipboard text has a row of its own that searches for it, and its place can be asked for")
    func fixedClipboard() throws {
        let titles = ScriptedQuerySession()
        let long = String(repeating: "x", count: 70)
        let desk = makeDesk(FakeHistory(), titles: titles,
                            clipboard: QueryClipboardPolicy(maxCharacters: 1, maxWords: 1, fixedText: long))
        desk.isAlwaysActive = true
        let window = host(desk)
        defer { unhost(window) }

        #expect(picture(desk) == ["In hand: \(String(repeating: "x", count: 60))\u{2026} / Ask for this"])
        #expect(PageInspection.symbolName(content(desk, 0, 0)?.image) == "doc.on.clipboard")
        let frame = try #require(desk.frame(ofSection: QueryListViewController.clipboardSectionID, in: window))
        #expect(frame.height > 0)
        #expect(desk.frame(ofSection: "papers", in: window) == nil)
        tap(desk, 0, 0)
        #expect(titles.queries == [long])
        #expect(desk.frame(ofSection: QueryListViewController.clipboardSectionID, in: window) == nil)
    }

    @Test("Where the system asks before the clipboard is read, only a tap on its row reads it")
    func pasteRow() async throws {
        guard #available(iOS 16, *) else { return }
        let titles = ScriptedQuerySession()
        let desk = makeDesk(FakeHistory(), titles: titles, clipboard: QueryClipboardPolicy())
        var reads = 0
        desk.clipboardString = { reads += 1; return " fog \n" }
        let window = host(desk)
        defer { unhost(window) }
        desk.focusSearchBar()
        try await PageInspection.waitUntil { desk.numberOfSections() == 1 }
        #expect(picture(desk) == ["In hand: Ask for what is in hand"])
        #expect(content(desk, 0, 0)?.textProperties.color == .tintColor)
        #expect(reads == 0)
        tap(desk, 0, 0)
        #expect(reads == 1)
        #expect(titles.queries == ["fog"])
    }

    @Test("The field takes the list's wording and leaves quotes and hyphens as typed")
    func fieldSetUp() {
        let desk = makeDesk(FakeHistory(), place: nil)
        desk.offered.removeLast()
        let window = host(desk)
        defer { unhost(window) }
        let field = desk.searchController.searchBar.searchTextField
        #expect(desk.navigationItem.searchController === desk.searchController)
        #expect(field.placeholder == "Ask the archive")
        #expect(field.smartQuotesType == .no)
        #expect(field.smartDashesType == .no)
        #expect(!desk.navigationItem.hidesSearchBarWhenScrolling)
        #expect(desk.navigationItem.backButtonTitle == "Desk")
        #expect(!desk.searchController.searchBar.showsScopeBar)
        #expect(!desk.searchController.obscuresBackgroundDuringPresentation)
        #expect(desk.tableView.keyboardDismissMode == .onDrag)
    }

    @Test("The menu holds the app's actions for the entry; without any there is no menu")
    func menus() throws {
        let titles = ScriptedQuerySession(query: "winter", papers: [winter])
        titles.terms.rows = [Self.term("summer")]
        let (desk, window) = activeDesk(titles: titles)
        defer { unhost(window) }
        desk.setSearchText("winter")
        desk.syncWithSession()

        #expect(desk.contextMenu(at: IndexPath(row: 0, section: 1)) == nil)
        #expect(desk.contextMenu(at: IndexPath(row: 5, section: 5)) == nil)
        let configuration = try #require(desk.contextMenu(at: IndexPath(row: 0, section: 0)))
        #expect(desk.menuOpenings.isEmpty)
        typealias Provider = @convention(block) ([UIMenuElement]) -> UIMenu?
        let provider = unsafeBitCast(
            try #require(configuration.value(forKey: "actionProvider") as AnyObject?), to: Provider.self)
        #expect(provider([]) == nil)
        #expect(desk.menuOpenings.map(\.fragment) == ["p2"])
        desk.menuActions = [UIAction(title: "Copy out") { _ in }]
        #expect(provider([])?.children.map(\.title) == ["Copy out"])
    }

    // MARK: - Through UIKit's delegates

    @Test("The field's activation reaches the app, and a text given with the focus comes a turn later")
    func activation() async throws {
        let desk = makeDesk(FakeHistory(rows: [harbour]))
        let window = host(desk)
        defer { unhost(window) }
        var calls: [String] = []
        desk.onSearchActivated = { calls.append("active") }
        desk.onSearchDeactivated = { calls.append("inactive") }
        desk.focusSearchBar(withInitialText: "fog")
        #expect(desk.searchController.searchBar.text?.isEmpty != false)
        try await PageInspection.waitUntil { calls == ["active"] && desk.searchController.searchBar.text == "fog" }
        desk.dismissSearchBar()
        try await PageInspection.waitUntil { calls == ["active", "inactive"] }
    }

    @Test("A focus asked for off screen waits until the list appears, and the last one counts")
    func focusWaits() async throws {
        let desk = makeDesk(FakeHistory(rows: [harbour]))
        desk.focusSearchBar(withInitialText: "harbour")
        desk.focusSearchBar(withInitialText: "fog")
        await mainQueueTurn()
        #expect(!desk.isViewLoaded)

        let window = host(desk)
        defer { unhost(window) }
        try await PageInspection.waitUntil { desk.isSearchBarActive && desk.searchController.searchBar.text == "fog" }

        // It was used up: appearing again does not activate the field.
        desk.resetSearchState()
        desk.beginAppearanceTransition(false, animated: false)
        desk.endAppearanceTransition()
        desk.beginAppearanceTransition(true, animated: false)
        desk.endAppearanceTransition()
        await mainQueueTurn()
        #expect(!desk.isSearchBarActive)
        #expect(desk.searchController.searchBar.text?.isEmpty != false)
    }

    @Test("A list that was taken off screen waits as well, though its view is loaded")
    func focusWaitsAfterRemoval() async throws {
        let desk = makeDesk(FakeHistory(rows: [harbour]))
        let window = host(desk)
        defer { unhost(window) }
        let stack = try #require(desk.navigationController)
        stack.setViewControllers([UIViewController()], animated: false)
        try await PageInspection.waitUntil { desk.view.window == nil }

        desk.focusSearchBar(withInitialText: "fog")
        await mainQueueTurn()
        #expect(!desk.isSearchBarActive)
        #expect(desk.searchController.searchBar.text?.isEmpty != false)

        stack.setViewControllers([desk], animated: false)
        try await PageInspection.waitUntil { desk.isSearchBarActive && desk.searchController.searchBar.text == "fog" }
    }

    @Test("An active field shows the clipboard, then what is found; leaving it or a reset brings the history back")
    func activationShows() async throws {
        let titles = ScriptedQuerySession()
        let desk = makeDesk(FakeHistory(rows: [harbour]), titles: titles)
        let window = host(desk)
        defer { unhost(window) }
        let history = "read: today: From the Harbour Office / \(Domain.letters.title)"
        var left: [String] = []
        desk.onSearchDeactivated = { left = picture(desk) }

        desk.focusSearchBar()
        try await PageInspection.waitUntil { desk.numberOfSections() == 2 }
        #expect(desk.isSearchBarActive)
        #expect(picture(desk) == ["In hand: fog / Ask for this", history])
        desk.setSearchText("winter")
        titles.papers.rows = [winter]
        await mainQueueTurn()
        #expect(picture(desk) == ["Papers: A Reply in Winter / \(Domain.letters.title)"])
        desk.dismissSearchBar()
        try await PageInspection.waitUntil { !left.isEmpty }
        // The app is told after the list has changed.
        #expect(left == [history])
    }

    @Test("A reset leaves the active field")
    func resetWhileActive() async throws {
        let desk = makeDesk(FakeHistory(rows: [harbour]))
        let window = host(desk)
        defer { unhost(window) }
        desk.focusSearchBar()
        try await PageInspection.waitUntil { desk.numberOfSections() == 2 }
        desk.resetSearchState()
        #expect(!desk.isSearchBarActive)
        #expect(desk.numberOfSections() == 1)
    }

    @Test("The table and the bar ask the list: removing, menus, scopes, dropped text")
    func delegates() async throws {
        let log = FakeHistory(rows: [harbour, march])
        let (desk, window) = activeDesk(log, titles: ScriptedQuerySession())
        defer { unhost(window) }
        let table = desk.tableView, bar = desk.searchController.searchBar
        let first = IndexPath(row: 0, section: 1)
        #expect(table.dataSource?.tableView?(table, canEditRowAt: IndexPath(row: 0, section: 0)) == false)
        #expect(table.dataSource?.tableView?(table, canEditRowAt: first) == true)
        #expect(table.delegate?.tableView?(table, contextMenuConfigurationForRowAt: first, point: .zero) != nil)
        table.dataSource?.tableView?(table, commit: .delete, forRowAt: first)
        #expect(log.removed == [harbour])
        table.selectRow(at: first, animated: false, scrollPosition: .none)
        tap(desk, 1, 0)
        #expect(table.indexPathForSelectedRow == nil)

        desk.sessions["themes"] = ScriptedQuerySession(query: "cold")
        bar.delegate?.searchBar?(bar, selectedScopeButtonIndexDidChange: 1)
        #expect(desk.currentScopeID == "themes")
        #expect(bar.selectedScopeButtonIndex == 1)

        #expect(desk.view.interactions.contains { $0 is UIDropInteraction })
        desk.textDropped(" \n")
        desk.textDropped("  harbour\n")
        await mainQueueTurn()
        #expect(bar.text == "harbour")
    }

    // MARK: - Without a context, and between sessions

    @Test("Without a context history names its source, and found rows do not")
    func noContext() {
        let titles = ScriptedQuerySession(papers: [winter])
        let (desk, window) = activeDesk(FakeHistory(rows: [harbour]), titles: titles, place: nil)
        defer { unhost(window) }
        #expect(picture(desk).last == "read: today: From the Harbour Office / \(Domain.letters.title)")
        #expect(emptyTexts(desk) == nil)
        desk.setSearchText("w")
        #expect(emptyTexts(desk) == ["Pick a shelf"])
        #expect(emptySymbol(desk) == "archivebox")
        desk.syncWithSession()
        #expect(picture(desk) == ["Papers: A Reply in Winter"])
    }

    @Test("Another session's state shows at once, and one that was left is not heard again")
    func swappedState() async {
        let (desk, window) = activeDesk(titles: ScriptedQuerySession())
        defer { unhost(window) }
        let themes = ScriptedQuerySession(query: "fog ")
        themes.isSettled = false
        themes.statusMessage = "Asking the night clerk"
        desk.sessions["themes"] = themes
        await mainQueueTurn()
        desk.scopeButtonTapped(at: 1)
        #expect(emptyTexts(desk)?.prefix(2) == ["Looking through the boxes", "Asking the night clerk"])
        themes.isSettled = true
        await mainQueueTurn()
        #expect(emptyTexts(desk)?.first == "No paper for fog ")
        themes.papers.rows = [winter]
        await mainQueueTurn()

        // Reset while rows are there and the search runs, then let go.
        themes.isSettled = false
        await mainQueueTurn()
        desk.resetSearchState()
        desk.session = nil
        desk.setSearchText("a")
        #expect(emptyTexts(desk)?.first == "No paper for a")
        themes.papers.rows = [winter]
        await mainQueueTurn()
        #expect(desk.numberOfSections() == 0)
    }

    // MARK: - Values

    @Test("A clipboard text is offered without the space around it, up to the policy's lengths", arguments: [
        ("  harbour \n", "harbour"),
        ("one two three", "one two three"),
        ("one  two   three", "one  two   three"),
        ("one two three four", nil),
        ("abcdefghijklmnopqrst", "abcdefghijklmnopqrst"),
        ("abcdefghijklmnopqrstu", nil),
        (" \n ", nil),
        ("", nil),
        (nil, nil),
    ] as [(String?, String?)])
    func clipboardPolicy(text: String?, offered: String?) {
        let policy = QueryClipboardPolicy(maxCharacters: 20, maxWords: 3)
        #expect(policy.offered(text) == offered)
    }

    // MARK: - A whole search, and the list's end

    @Test("The list over a searching session finds papers of the shelf")
    func wholeSearch() async throws {
        let search = FakeQuerySession(queryDebounceMilliseconds: 1)
        search.setContext(.collection(Domain.everything.id))
        let desk = QueryListViewController(history: FakeHistory())
        desk.isAlwaysActive = true
        desk.session = search
        let window = PageInspection.hostController(desk)
        defer { unhost(window) }
        desk.setSearchText("harbour")
        try await PageInspection.waitUntil { desk.numberOfSections() == 1 && desk.numberOfRows(inSection: 0) == 2 }
        #expect(desk.heading(ofSection: 0) == "Papers")
    }

    @Test("The list, its sessions and its provider are freed once the list is let go")
    func lifetime() async throws {
        weak var weakDesk: FindingDesk?
        weak var weakIdle: FindingDesk?
        weak var weakLog: FakeHistory?
        weak var weakThemes: ScriptedQuerySession?
        autoreleasepool {
            let log = FakeHistory(rows: [harbour])
            let (desk, window) = activeDesk(log, titles: ScriptedQuerySession(query: "w", papers: [winter]))
            let themes = ScriptedQuerySession()
            desk.sessions["themes"] = themes
            desk.scopeButtonTapped(at: 1)
            _ = desk.contextMenu(at: IndexPath(row: 0, section: 1))
            unhost(window)
            weakDesk = desk
            weakLog = log
            weakThemes = themes

            // The empty history has a button, whose action calls the list.
            let idle = makeDesk(FakeHistory())
            unhost(host(idle))
            weakIdle = idle
        }
        for _ in 0..<20 where weakDesk != nil || weakIdle != nil || weakLog != nil || weakThemes != nil {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        #expect(weakDesk == nil)
        #expect(weakIdle == nil)
        #expect(weakLog == nil)
        #expect(weakThemes == nil)
    }
}
#endif
