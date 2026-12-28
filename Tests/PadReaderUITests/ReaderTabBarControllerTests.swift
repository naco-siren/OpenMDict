#if os(iOS)
import Foundation
import Testing
import UIKit
import PadReaderCore
@testable import PadReaderUI

/// Pins what the compact layout does and in which order, over a reading
/// room that notes every call: how it starts, the hand-over, the sidebar's
/// slides and what waits for them, the four tabs, the management screens
/// and what they report, and when the query field gets the keyboard.
///
/// Nothing here waits for time to pass: a test ends slides and delays
/// itself, and tells a stack what UIKit is about to show.
@MainActor
@Suite(.serialized)
struct ReaderTabBarControllerTests {

    typealias Domain = FakeReferenceDomain

    private let room = FakeReadingRoom()
    private let all = Domain.everything.id
    private let shelf = Domain.correspondence.id
    private let letters = Domain.letters.id
    private let ledgers = Domain.ledgers.id
    private let harbour = Domain.letters.papers[0]
    private let reply = Domain.letters.papers[2]
    private let note = URL(fileURLWithPath: "/post/box-9.delivery")

    /// What each search in front of the user starts with.
    private let toList = ["tab query", "query: pop to root"]

    // MARK: - Helpers

    /// The layout with its view loaded, and everything up to then dropped
    /// from the log.
    private func pocket(in room: FakeReadingRoom? = nil) -> FakePocketLayout {
        let room = room ?? self.room
        room.tellsPocketDetails = true
        let pocket = FakePocketLayout(room: room)
        pocket.loadViewIfNeeded()
        _ = room.log.take()
        return pocket
    }

    private func page(_ paper: Domain.Paper, in box: Domain.Box = Domain.letters) -> PageItem {
        PageItem(entry: EntryReference(sourceID: box.id, key: paper.key), sourceTitle: box.title,
                 title: paper.title, content: .pending, origin: .restored)
    }

    private func opening(_ paper: Domain.Paper) -> QueryOpening {
        QueryOpening(entry: EntryReference(sourceID: letters, key: paper.key), title: paper.title,
                     sourceTitle: Domain.letters.title)
    }

    private func handOff(_ scope: LookupScope?, _ pages: [PageItem] = [], at index: Int = 0,
                         tab: ReaderTab?) -> ReaderHandOff {
        ReaderHandOff(selection: scope.map(room.spot), pages: pages, currentPageIndex: index, tab: tab)
    }

    private func report(_ outcome: FlowOutcome, from role: FlowRole) {
        room.pushedScreens[role]?.onFinished?(outcome)
    }

    private func tab(of pocket: FakePocketLayout) -> ReaderTab? { pocket.handOver().tab }

    private func isSpot(_ selection: (any ScopeSelection)?, _ spot: FakeSpot) -> Bool {
        (selection as? FakeSpot) === spot
    }

    /// Opens the panel and drops that from the log.
    private func openPanel(of pocket: FakePocketLayout) {
        pocket.tapSidebarButton()
        _ = room.log.take()
    }

    // MARK: - How it starts

    @Test("The lists and pages are made at once, the rest when the view loads, which ends with the first search")
    func starting() throws {
        room.tellsPocketDetails = true
        let pocket = FakePocketLayout(room: room, holdsView: true)
        #expect(room.log.take() == ["make pocket query list", "make pocket saved entries", "make pocket history",
                                    "make pocket desk", "make pocket pages"])
        #expect(pocket.pages.servesCompactLayout)

        pocket.loadHeldView()
        #expect(room.log.take() == [
            "pocket list gets its own session",
            "make item management", "make item history", "make item query", "make item savedEntries",
            "make pocket sidebar",
            "make sourceInfo pushed", "make attachments pushed",
            "make collectionInfo pushed", "make collectionMembers pushed",
            "pocket list load \(all)",
        ])
        let stacks = try #require(pocket.viewControllers as? [FakeStack])
        #expect(stacks.map(\.name) == ["history", "query", "desk", "saved entries"])
        #expect(stacks.map(\.tabBarItem.title) == ["history", "query", "management", "savedEntries"])
        #expect(stacks.map(\.navigationBar.prefersLargeTitles) == [true, false, true, true])
        #expect(pocket.librarySidebar.isCompactSidebarMode)
        #expect(PageInspection.symbolName(pocket.list.navigationItem.leftBarButtonItem?.image) == "sidebar.left")
        #expect(isSpot(pocket.selection, room.spot(.collection(all))))
    }

    @Test("A bare archive is waited for: the first spot that arrives is searched a turn later, itself and once")
    func waiting() async {
        let bare = FakeReadingRoom(shelves: [])
        let pocket = pocket(in: bare)
        #expect(pocket.selection == nil)
        let first = FakeSpot(.collection(all))
        bare.arrivals.send(first)
        #expect(bare.log.take().isEmpty)
        bare.arrivals.send(FakeSpot(.collection(shelf)))
        await mainQueueTurn()
        #expect(bare.log.take() == ["pocket list load \(all)"])
        #expect(isSpot(pocket.selection, first))
        bare.arrivals.send(FakeSpot(.collection(shelf)))
        await mainQueueTurn()
        #expect(bare.log.take().isEmpty)
    }

    @Test("What was selected by the time the turn comes stays")
    func overtaken() async {
        let bare = FakeReadingRoom(shelves: [])
        let pocket = pocket(in: bare)
        bare.arrivals.send(FakeSpot(.collection(all)))
        let picked = FakeSpot(.source(ledgers))
        pocket.search(in: picked)
        _ = bare.log.take()
        await mainQueueTurn()
        #expect(bare.log.take().isEmpty)
        #expect(isSpot(pocket.selection, picked))
    }

    // MARK: - Hand-over

    @Test("It takes over the shared session, the pages, the tab with fresh rows, and then searches")
    func takingOver() {
        let pocket = pocket()
        let pages = [page(harbour), page(reply)]
        let keys = pages.map(\.entry.key)
        pocket.list.loadViewIfNeeded()
        pocket.takeOver(handOff(.collection(shelf), pages, at: 1, tab: .savedEntries))
        #expect(room.log.take() == [
            "pocket list gets the shared session", "pocket pages restore \(keys) at 1", "query: push pages",
            "tab savedEntries", "pocket saved entries reload", "pocket list load \(shelf)", "pocket list reset search",
        ])
        #expect(isSpot(pocket.selection, room.spot(.collection(shelf))))

        // Pages that are up already are not pushed again.
        pocket.takeOver(handOff(.source(letters), [pages[1]], tab: .history))
        #expect(room.log.take() == [
            "pocket list gets the shared session", "pocket pages restore [\"\(reply.key)\"] at 0",
            "tab history", "pocket history reload", "pocket list load \(letters)", "pocket list reset search",
        ])
        // Nothing open and nothing selected replaces what there was, too;
        // no tab leaves the tab bar alone.
        pocket.takeOver(handOff(nil, tab: nil))
        #expect(room.log.take() == ["pocket list gets the shared session", "pocket pages restore [] at 0",
                                    "query: pop to root", "pocket list reset search"])
        #expect(pocket.selection == nil)
        #expect(tab(of: pocket) == .history)
        for tab in [ReaderTab.query, .management] {
            pocket.takeOver(handOff(nil, tab: tab))
            #expect(room.log.take().dropFirst(3) == ["tab \(tab)", "pocket list reset search"])
        }
    }

    @Test("What is handed over before the view loads is not replaced by a start of its own; the tab follows")
    func takingOverEarly() {
        room.tellsPocketDetails = true
        let pocket = FakePocketLayout(room: room, holdsView: true)
        _ = room.log.take()
        pocket.takeOver(handOff(.collection(shelf), [page(harbour)], tab: .savedEntries))
        #expect(room.log.take() == [
            "pocket list gets the shared session", "pocket pages restore [\"\(harbour.key)\"] at 0",
            "make item query", "query: push pages", "pocket list load \(shelf)",
        ])
        pocket.loadHeldView()
        #expect(room.log.take() == [
            "make item management", "make item history", "make item savedEntries", "make pocket sidebar",
            "make sourceInfo pushed", "make attachments pushed",
            "make collectionInfo pushed", "make collectionMembers pushed",
            "tab savedEntries", "pocket saved entries reload",
        ])
        #expect(tab(of: pocket) == .savedEntries)
        #expect(pocket.stack("query").viewControllers == [pocket.list, pocket.pages])
    }

    @Test("Handing over only reads")
    func handingOver() {
        let pocket = pocket()
        pocket.takeOver(handOff(.source(ledgers), [page(harbour), page(reply)], tab: .query))
        pocket.pages.readerIsOn = 1
        pocket.showHistory()
        _ = room.log.take()
        let state = pocket.handOver()
        #expect(room.log.take().isEmpty)
        #expect(isSpot(state.selection, room.spot(.source(ledgers))))
        #expect(state.pages.map(\.entry.key) == [harbour.key, reply.key])
        #expect(state.currentPageIndex == 1)
        #expect(state.tab == .history)
    }

    // MARK: - The sidebar

    @Test("The button shows the sidebar on what is searched, and hides it again")
    func sidebarButton() {
        let pocket = pocket()
        pocket.tapSidebarButton()
        #expect(room.log.take() == ["pocket sidebar active \(all)", "slide in"])
        #expect(pocket.panel.isVisible)
        pocket.tapSidebarButton()
        #expect(room.log.take() == ["slide out"])
        #expect(!pocket.panel.isVisible)

        // Without a selection the row that was marked last stays.
        pocket.takeOver(handOff(nil, tab: nil))
        _ = room.log.take()
        pocket.tapSidebarButton()
        #expect(room.log.take() == ["slide in"])
    }

    @Test("A tapped shelf or box is searched while the sidebar slides away; one that is gone leaves it open")
    func picking() {
        let pocket = pocket()
        openPanel(of: pocket)
        pocket.librarySidebar.onSourceSelected?("box-lost")
        pocket.librarySidebar.onCollectionSelected?("shelf-burnt")
        #expect(room.log.take().isEmpty)
        #expect(pocket.panel.isVisible)

        pocket.librarySidebar.onCollectionSelected?(shelf)
        #expect(room.log.take() == ["slide out"] + toList + ["pocket list load \(shelf)"])
        openPanel(of: pocket)
        room.replace(.source(letters))
        pocket.librarySidebar.onSourceSelected?(letters)
        #expect(room.log.take() == ["slide out"] + toList + ["pocket list load \(letters)"])
        #expect(isSpot(pocket.selection, room.spot(.source(letters))))
        #expect(pocket.list.loaded.last === room.spot(.source(letters)))
    }

    @Test("Places of the shell from the sidebar: it slides away, the tab comes, and a form starts on an empty stack")
    func sidebarPlaces() {
        let pocket = pocket()
        let readings = SidebarDestination(id: "readings", title: "", symbol: "")
        func tap(_ place: SidebarDestination) -> [String] {
            openPanel(of: pocket)
            pocket.librarySidebar.onDestinationSelected?(place)
            defer { pocket.panel.finishSliding() }
            return room.log.take()
        }
        #expect(tap(Domain.flags) == ["slide out", "tab savedEntries", "pocket saved entries reload"])
        #expect(tap(readings) == ["slide out", "tab history", "pocket history reload"])
        #expect(tap(Domain.delivery) == ["slide out", "tab management", "desk: pop to root", "sourceInfo shows addSource",
                                         "attachments shows empty", "desk: push sourceInfo animated"])
        #expect(tap(Domain.carpenter) == ["slide out", "tab management", "desk: pop to root", "draft new",
                                          "collectionInfo shows newCollection New shelf",
                                          "collectionMembers shows newCollectionMembers",
                                          "desk: push collectionInfo animated"])
        // Leaving a form from the sidebar does not lead back to the query.
        pocket.stack("desk").willShow(pocket.managementList)
        #expect(room.log.take().isEmpty)
    }

    @Test("Other places are the app's: the sidebar slides away first, unless the place is outside the app")
    func sidebarAppPlaces() {
        let pocket = pocket()
        openPanel(of: pocket)
        pocket.librarySidebar.onDestinationSelected?(Domain.hours)
        #expect(room.log.take() == ["slide out", "open hours on desk"])
        openPanel(of: pocket)
        let street = SidebarDestination(id: "street", title: "The street", symbol: "road.lanes", isOutsideApp: true)
        pocket.librarySidebar.onDestinationSelected?(street)
        #expect(room.log.take() == ["open street on desk"])
        #expect(pocket.panel.isVisible)
        room.closedPlaces = [.addSource]
        pocket.librarySidebar.onDestinationSelected?(Domain.delivery)
        #expect(room.log.take() == ["slide out", "open delivery on desk"])
    }

    @Test("A box's details are ready before the sidebar goes; the tab comes only when it is gone")
    func sourceDetailsFromSidebar() {
        let pocket = pocket()
        openPanel(of: pocket)
        pocket.librarySidebar.onSourceInfoSelected?(letters)
        #expect(room.log.take() == ["desk: pop to root", "sourceInfo shows sourceDetail \(letters)",
                                    "attachments shows attachments \(letters)", "desk: push sourceInfo", "slide out"])
        #expect(pocket.managementList.navigationItem.backButtonTitle == " ")
        // Not a way back yet: UIKit may report this push only now.
        pocket.stack("desk").willShow(pocket.managementList)
        #expect(room.log.take().isEmpty)
        pocket.panel.finishSliding()
        #expect(room.log.take() == ["tab management"])

        // At once when nothing slides.
        pocket.librarySidebar.onSourceInfoSelected?(ledgers)
        #expect(room.log.take().suffix(2) == ["desk: push sourceInfo", "tab management"])
        openPanel(of: pocket)
        pocket.slidesAtOnce = true
        pocket.librarySidebar.onSourceInfoSelected?(ledgers)
        #expect(room.log.take().suffix(3) == ["desk: push sourceInfo", "slide out", "tab management"])
    }

    @Test("A shelf's details begin a draft after the pop; the shelf of everything has none to begin")
    func collectionDetailsFromSidebar() {
        let pocket = pocket()
        openPanel(of: pocket)
        pocket.librarySidebar.onCollectionInfoSelected?(shelf)
        #expect(room.log.take() == ["desk: pop to root", "draft \(shelf)", "collectionInfo shows collectionDetail \(shelf)",
                                    "collectionMembers shows collectionMembers \(shelf)",
                                    "desk: push collectionInfo", "slide out"])
        pocket.panel.finishSliding()
        #expect(room.log.take() == ["tab management"])
        openPanel(of: pocket)
        pocket.librarySidebar.onCollectionInfoSelected?(all)
        #expect(room.log.take() == ["desk: pop to root", "collectionInfo shows defaultCollectionDetail \(all)",
                                    "collectionMembers shows collectionMemberOrder \(all)",
                                    "desk: push collectionInfo", "slide out"])
        #expect(pocket.managementList.navigationItem.backButtonTitle == " ")
    }

    @Test("Leaving details that were opened from the sidebar leads back to the query, once")
    func backToQuery() {
        let pocket = pocket()
        let desk = pocket.stack("desk")
        pocket.librarySidebar.onSourceInfoSelected?(letters)
        _ = room.log.take()

        // Another editor over it, or another stack, is no way back.
        desk.willShow(room.pushedScreens[.attachments]!)
        desk.willShow(UnimplementedFlowViewController(role: .attachments, presentation: .pushed))
        pocket.navigationController(pocket.stack("query"), willShow: pocket.list, animated: true)
        #expect(room.log.take().isEmpty)
        #expect(pocket.managementList.navigationItem.backButtonTitle == " ")

        desk.willShow(pocket.managementList)
        #expect(room.log.take() == ["discard shelf draft", "tab query"])
        #expect(pocket.managementList.navigationItem.backButtonTitle == nil)
        desk.willShow(pocket.managementList)
        #expect(room.log.take().isEmpty)
    }

    // MARK: - The management tab

    @Test("Rows of the management list open over it, without selecting a tab or popping")
    func managementRows() {
        let pocket = pocket()
        pocket.managementList.onSelect?(Domain.delivery)
        #expect(room.log.take() == ["sourceInfo shows addSource", "attachments shows empty",
                                    "desk: push sourceInfo animated"])
        pocket.stack("desk").popToRootViewController(animated: false)
        _ = room.log.take()
        pocket.managementList.onSelect?(Domain.carpenter)
        #expect(room.log.take() == ["draft new", "collectionInfo shows newCollection New shelf",
                                    "collectionMembers shows newCollectionMembers", "desk: push collectionInfo animated"])
        pocket.stack("desk").willShow(pocket.managementList)
        #expect(room.log.take().isEmpty)
        pocket.managementList.onSelect?(Domain.hours)
        #expect(room.log.take() == ["open hours on desk"])
    }

    @Test("What the source screen reports: only an added box is searched, once the cover is gone")
    func sourceReports() {
        FakeModalScreens.coversReportGoing
        let pocket = pocket()
        pocket.managementList.onSelect?(Domain.delivery)
        _ = room.log.take()
        report(.prepareSecondary(.attachments("new")), from: .sourceInfo)
        #expect(room.log.take() == ["attachments shows attachments new"])
        report(.showSecondary(.attachments("new")), from: .sourceInfo)
        #expect(room.log.take() == ["attachments shows attachments new", "desk: push attachments animated"])
        for outcome in [FlowOutcome.dismissed, .sourceEdited(id: letters), .sourceDeleted(id: letters)] {
            report(outcome, from: .sourceInfo)
            #expect(room.log.take() == ["desk: pop to root animated"])
        }
        for outcome in [FlowOutcome.collectionCreated(id: shelf), .collectionChanged(id: shelf), .collectionDeleted(id: shelf)] {
            report(outcome, from: .sourceInfo)
        }
        // Without a cover nothing waits, and nothing happens.
        report(.sourceAdded(id: letters), from: .sourceInfo)
        #expect(room.log.take().isEmpty)

        report(.workStarted(message: "Carrying the box"), from: .sourceInfo)
        #expect(room.log.take() == ["present WorkIndicatorViewController animated"])
        report(.sourceAdded(id: ledgers), from: .sourceInfo)
        report(.sourceAdded(id: letters), from: .sourceInfo)
        #expect(room.log.take().isEmpty)
        pocket.modals.finishDismissing()
        #expect(room.log.take() == ["desk: pop to root"] + toList + ["pocket list load \(ledgers)"])

        // A box that is not there after all: the form still goes.
        report(.workStarted(message: "Carrying the box"), from: .sourceInfo)
        report(.sourceAdded(id: "box-lost"), from: .sourceInfo)
        pocket.modals.finishDismissing()
        #expect(room.log.take() == ["present WorkIndicatorViewController animated", "desk: pop to root"])

        report(.workStarted(message: "Carrying the box"), from: .sourceInfo)
        report(.workFailed(message: "Dropped it"), from: .sourceInfo)
        // The cover is on its way out: nothing waits for it any more.
        report(.sourceAdded(id: letters), from: .sourceInfo)
        pocket.modals.finishDismissing()
        #expect(room.log.take() == ["present WorkIndicatorViewController animated"])
    }

    @Test("What the shelf screen reports: leaving drops the shelf's draft and not the box that is being added")
    func collectionReports() {
        let pocket = pocket()
        report(.dismissed, from: .collectionInfo)
        #expect(room.log.take() == ["discard shelf draft", "desk: pop to root animated"])
        report(.showSecondary(.collectionMembers(shelf)), from: .collectionInfo)
        #expect(room.log.take() == ["desk: push collectionMembers animated"])
        pocket.stack("desk").popToRootViewController(animated: false)
        _ = room.log.take()
        for outcome in [FlowOutcome.collectionChanged(id: shelf), .sourceAdded(id: letters), .sourceEdited(id: letters),
                        .sourceDeleted(id: letters), .prepareSecondary(.collectionMembers(shelf)),
                        .workStarted(message: ""), .workFailed(message: "")] {
            report(outcome, from: .collectionInfo)
        }
        #expect(room.log.take().isEmpty)

        // A new shelf is searched, a dismantled one leaves the user at the
        // desk: neither is the way back to the query.
        for outcome in [FlowOutcome.collectionCreated(id: shelf), .collectionCreated(id: "shelf-burnt"),
                        .collectionDeleted(id: shelf)] {
            pocket.librarySidebar.onCollectionInfoSelected?(shelf)
            _ = room.log.take()
            report(outcome, from: .collectionInfo)
            switch outcome {
            case .collectionDeleted: #expect(room.log.take() == ["desk: pop to root animated"])
            case .collectionCreated(id: shelf):
                #expect(room.log.take() == ["desk: pop to root"] + toList + ["pocket list load \(shelf)"])
            default: #expect(room.log.take() == ["desk: pop to root"])
            }
            pocket.stack("desk").willShow(pocket.managementList)
            #expect(room.log.take().isEmpty)
        }
    }

    @Test("The second screens only say that they were dismissed")
    func secondScreenReports() {
        let pocket = pocket()
        for role in [FlowRole.attachments, .collectionMembers] {
            report(.sourceDeleted(id: letters), from: role)
            report(.showSecondary(.attachments("new")), from: role)
            #expect(room.log.take().isEmpty)
            report(.dismissed, from: role)
            #expect(room.log.take() == ["desk: pop to root animated"])
        }
        _ = pocket
    }

    @Test("A file from outside opens the form in its tab and is handed to it a turn later")
    func incomingFile() async {
        let pocket = pocket()
        pocket.openIncomingFile(note, in: .addSource())
        #expect(room.log.take() == ["tab management", "sourceInfo shows addSource", "attachments shows empty",
                                    "desk: push sourceInfo animated"])
        await mainQueueTurn()
        #expect(room.log.take() == ["sourceInfo takes box-9.delivery"])
    }

    @Test("A screen that is already on the stack is gone back to, not pushed again")
    func screensOnTheStack() async {
        let pocket = pocket()
        pocket.openIncomingFile(note, in: .addSource())
        await mainQueueTurn()
        report(.showSecondary(.attachments("new")), from: .sourceInfo)
        _ = room.log.take()
        report(.showSecondary(.attachments("new")), from: .sourceInfo)
        #expect(room.log.take() == ["attachments shows attachments new", "desk: pop to attachments animated"])
        for _ in 1...2 {
            pocket.openIncomingFile(note, in: .addSource())
            #expect(room.log.take() == ["tab management", "sourceInfo shows addSource", "attachments shows empty",
                                        "desk: pop to sourceInfo animated"])
            await mainQueueTurn()
            #expect(room.log.take() == ["sourceInfo takes box-9.delivery"])
        }

        pocket.stack("desk").popToRootViewController(animated: false)
        pocket.managementList.onSelect?(Domain.carpenter)
        report(.showSecondary(.collectionMembers(shelf)), from: .collectionInfo)
        _ = room.log.take()
        report(.showSecondary(.collectionMembers(shelf)), from: .collectionInfo)
        #expect(room.log.take() == ["desk: pop to collectionMembers animated"])
        pocket.managementList.onSelect?(Domain.carpenter)
        #expect(room.log.take().last == "desk: pop to collectionInfo animated")
    }

    @Test("A file that comes before the view loads is handed to the form, which is not pushed")
    func earlyFile() async {
        room.tellsPocketDetails = true
        let pocket = FakePocketLayout(room: room, holdsView: true)
        _ = room.log.take()
        pocket.openIncomingFile(note, in: .addSource())
        #expect(!room.log.take().contains { $0.contains("sourceInfo") })
        await mainQueueTurn()
        #expect(room.log.take() == ["make sourceInfo pushed", "sourceInfo takes box-9.delivery"])
        pocket.loadHeldView()
        #expect(pocket.stack("desk").viewControllers == [pocket.managementList])
    }

    // MARK: - Entries

    @Test("A found entry opens over the list, then is recorded under what the list searches")
    func foundEntries() {
        let pocket = pocket()
        pocket.list.onOpen?(opening(harbour))
        #expect(room.log.take() == [
            "pocket pages open \(harbour.key)", "query: push pages animated",
            "pocket pages scope \(all)", "record \(harbour.key) in \(letters) from \(all)",
        ])
        // Over pages that are up it opens among them. The list says where
        // it counts as found.
        pocket.list.countsAsFoundIn = .source(ledgers)
        pocket.openEntry(opening(reply))
        #expect(room.log.take() == [
            "tab query", "pocket pages open \(reply.key) animated",
            "pocket pages scope \(ledgers)", "record \(reply.key) in \(letters) from \(ledgers)",
        ])
        #expect(pocket.pages.allPages.first?.title == reply.title)

        // A page that is shown is not recorded.
        pocket.showQueryList()
        _ = room.log.take()
        pocket.showPage(page(harbour), animated: true)
        #expect(room.log.take() == ["tab query", "pocket pages open \(harbour.key)", "query: push pages animated"])
        pocket.showPage(page(harbour), animated: false)
        #expect(room.log.take() == ["tab query", "pocket pages open \(harbour.key)"])
    }

    @Test("The pages of the query tab lead back to its list without selecting the tab")
    func leavingPages() {
        let pocket = pocket()
        pocket.pages.onPagesEmptied?()
        #expect(room.log.take() == ["query: pop to root animated"])
        pocket.pages.onJumpSearchFallback?("fog")
        #expect(room.log.take() == ["query: pop to root", "pocket list focus 'fog'"])
        pocket.list.onViewAllHistory?()
        #expect(room.log.take() == ["tab history", "pocket history reload"])
    }

    @Test("A row of the saved entries or the history opens on its own tab, in new pages each time, recorded from nowhere")
    func openedRows() throws {
        let pocket = pocket()
        let row = Domain.row(harbour, in: Domain.letters, date: nil)
        for (select, name) in [(pocket.savedEntryList.onSelect, "saved entries"), (pocket.historyList.onSelect, "history")] {
            for _ in 0..<2 {
                let count = room.looseSheets.count
                select?(row)
                #expect(room.log.take() == [
                    "make loose sheet", "loose sheet open \(harbour.key)", "\(name): push pages animated",
                    "record \(harbour.key) in \(letters) from nowhere",
                ])
                #expect(room.looseSheets.count == count + 1)
                let sheet = try #require(room.looseSheets.last)
                #expect(!sheet.servesCompactLayout)
                #expect(sheet.lookupScope == nil)
                #expect(sheet.allPages.first?.sourceTitle == row.sourceTitle)
                #expect(pocket.stack(name).viewControllers.last === sheet)
            }
            let sheet = try #require(room.looseSheets.last)
            sheet.onPagesEmptied?()
            #expect(room.log.take() == ["\(name): pop one animated"])
            sheet.onJumpSearchFallback?("fog")
            #expect(room.log.take() == toList + ["pocket list focus 'fog'"])
        }
        let lost = EntryRow(entry: row.entry, date: nil, sourceTitle: "", isSourceAvailable: false)
        pocket.savedEntryList.onSelect?(lost)
        pocket.historyList.onSelect?(lost)
        #expect(room.log.take().isEmpty)
    }

    @Test("Searches, the field and the other tabs from outside")
    func commands() {
        let pocket = pocket()
        pocket.showQueryList()
        #expect(room.log.take() == ["query: pop to root"])
        pocket.search(in: room.spot(.source(ledgers)))
        #expect(room.log.take() == toList + ["pocket list load \(ledgers)"])
        pocket.focusQueryField(typing: "fog")
        #expect(room.log.take() == toList + ["pocket list focus 'fog'"])
        pocket.focusQueryField(typing: nil)
        #expect(room.log.take() == toList + ["pocket list focus"])
        pocket.showSavedEntries()
        #expect(room.log.take() == ["tab savedEntries", "pocket saved entries reload"])
        pocket.showHistory()
        #expect(room.log.take() == ["tab history", "pocket history reload"])
    }

    // MARK: - The keyboard

    @Test("The field gets the keyboard by itself only where the list is in front, and only while the app wants it")
    func focusByItself() async {
        let pocket = pocket()
        pocket.focusQueryField(typing: nil)
        _ = room.log.take()
        #expect(pocket.isQueryListFrontmost)
        pocket.focusQueryFieldAutomatically()
        #expect(room.log.take().isEmpty)

        room.focusesQueryFieldAutomatically = true
        pocket.viewDidAppear(false)
        #expect(room.log.take().isEmpty)
        await mainQueueTurn()
        #expect(room.log.take() == ["pocket list focus"])

        pocket.showPage(page(harbour), animated: false)
        #expect(!pocket.isQueryListFrontmost)
        pocket.focusQueryFieldAutomatically()
        pocket.showQueryList()
        pocket.showHistory()
        #expect(!pocket.isQueryListFrontmost)
        _ = room.log.take()
        pocket.focusQueryFieldAutomatically()
        #expect(room.log.take().isEmpty)
    }

    @Test("A tap on the query tab over its pages activates the field once the list is back")
    func tappedAgain() {
        let pocket = pocket()
        let query = pocket.stack("query")
        func tap(_ stack: FakeStack) -> [String] {
            #expect(pocket.delegate?.tabBarController?(pocket, shouldSelect: stack) == true)
            return room.log.take()
        }
        pocket.showPage(page(harbour), animated: false)
        _ = room.log.take()
        #expect(tap(query).isEmpty)
        room.focusesQueryFieldAutomatically = true
        #expect(tap(pocket.stack("history")).isEmpty)
        #expect(tap(query) == ["after 0.4"])
        // The pages are still there, or there again.
        pocket.runLate()
        #expect(room.log.take().isEmpty)
        #expect(tap(query) == ["after 0.4"])
        query.popToRootViewController(animated: false)
        _ = room.log.take()
        room.focusesQueryFieldAutomatically = false
        pocket.runLate()
        #expect(room.log.take() == ["pocket list focus"])

        room.focusesQueryFieldAutomatically = true
        #expect(tap(query).isEmpty)
        pocket.showPage(page(harbour), animated: false)
        pocket.showHistory()
        _ = room.log.take()
        #expect(tap(query).isEmpty)
    }

    // MARK: - A smaller archive

    @Test("An archive that leaves out saved entries, history, shelves of its own and a first shelf")
    func smallerArchive() async {
        let small = FakeReadingRoom(shelves: [])
        small.tabLayout = ReaderTabLayout(tabs: [.query, .management])
        small.closedPlaces = [.savedEntries, .history, .newCollection]
        let pocket = pocket(in: small)
        #expect(pocket.viewControllers?.count == 2)

        // It starts in a box, once there is one.
        let box = FakeSpot(.source(letters))
        small.arrivals.send(box)
        await mainQueueTurn()
        #expect(small.log.take() == ["pocket list load \(letters)"])

        // What leads to a tab that is not there leaves the user in place.
        pocket.showHistory()
        pocket.showSavedEntries()
        #expect(small.log.take() == ["pocket history reload", "pocket saved entries reload"])
        #expect(pocket.isQueryListFrontmost)
        pocket.takeOver(ReaderHandOff(selection: box, pages: [], currentPageIndex: 0, tab: .history))
        #expect(pocket.isQueryListFrontmost)
        #expect(isSpot(pocket.selection, box))
        _ = small.log.take()

        // A lost entry does not even make the stack of such a tab.
        pocket.historyList.onSelect?(EntryRow(entry: EntryReference(sourceID: "box-lost", key: harbour.key), date: nil,
                                              sourceTitle: "", isSourceAvailable: false))
        #expect(small.log.take().isEmpty)

        // A box is still added, and its details still lead back.
        pocket.managementList.onSelect?(Domain.delivery)
        #expect(small.log.take().last == "desk: push sourceInfo animated")
        pocket.librarySidebar.onSourceInfoSelected?(letters)
        pocket.stack("desk").willShow(pocket.managementList)
        #expect(small.log.take().last == "tab query")
    }

    // MARK: - UIKit's own panel and clock

    @Test("With a real panel the tab comes once the sidebar has slid away; a delay is really waited for")
    func realTime() async throws {
        let layout = ReaderTabBarController(domain: room) { _, _ in }
        let window = PageInspection.hostController(layout)
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        let overlay = try #require(layout.overlay)
        overlay.show()
        layout.librarySidebar.onSourceInfoSelected?(letters)
        #expect(!overlay.isVisible)
        #expect(layout.handOver().tab == .history)
        for _ in 0..<100 where layout.handOver().tab != .management {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        #expect(layout.handOver().tab == .management)

        _ = room.log.take()
        layout.runLater(after: 0.05) { room.log.note("late") }
        #expect(room.log.take().isEmpty)
        for _ in 0..<100 where room.log.last == nil {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        #expect(room.log.take() == ["late"])
    }

    // MARK: - Lifetime

    @Test("It is freed with pages open, the sidebar on its way out and a library still awaited")
    func lifetime() async throws {
        weak var weakPocket: FakePocketLayout?
        weak var weakRoom: FakeReadingRoom?
        autoreleasepool {
            let bare = FakeReadingRoom(shelves: [])
            let pocket = pocket(in: bare)
            pocket.showPage(page(harbour), animated: false)
            pocket.savedEntryList.onSelect?(Domain.row(reply, in: Domain.letters, date: nil))
            pocket.tapSidebarButton()
            pocket.librarySidebar.onSourceInfoSelected?(letters)
            weakPocket = pocket
            weakRoom = bare
        }
        for _ in 0..<40 where weakPocket != nil || weakRoom != nil {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        #expect(weakPocket == nil)
        #expect(weakRoom == nil)
    }
}
#endif
