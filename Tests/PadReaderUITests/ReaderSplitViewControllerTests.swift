#if os(iOS)
import Foundation
import Testing
import UIKit
import PadReaderCore
@testable import PadReaderUI

/// Pins what the split shell does and in which order, over a reading room
/// that notes every call: how a window starts, selection, the management
/// screens and what they report, the columns, commands, the two search
/// fields, and the hand-over between the layouts of a real split view.
@MainActor
@Suite(.serialized)
struct ReaderSplitViewControllerTests {

    typealias Domain = FakeReferenceDomain

    private let room = FakeReadingRoom()
    private let all = Domain.everything.id
    private let shelf = Domain.correspondence.id
    private let letters = Domain.letters.id
    private let ledgers = Domain.ledgers.id
    private let harbour = Domain.letters.papers[0]

    private let toQuery = ["second = nil", "second = query list"]
    private let toQueryAndPages = ["second = nil", "second = query list", "third = nil", "third = pages"]
    private let leaves = ["discard drafts", "collectionInfo shows empty", "collectionMembers shows empty",
                          "sidebar browsing true", "sidebar cells"]
    private let deselects = [#"sidebar deselect ["delivery@sources", "delivery@destinations", "carpenter@destinations"]"#]
    private let enters = ["sidebar browsing false", "sidebar cells"]

    // MARK: - Hosting

    private func page(_ paper: Domain.Paper, in box: Domain.Box = Domain.letters) -> PageItem {
        PageItem(entry: EntryReference(sourceID: box.id, key: paper.key), sourceTitle: box.title,
                 title: paper.title, content: .pending, origin: .restored)
    }

    private func opening(_ paper: Domain.Paper) -> QueryOpening {
        QueryOpening(entry: EntryReference(sourceID: letters, key: paper.key), title: paper.title,
                     sourceTitle: Domain.letters.title)
    }

    private final class Sheet: UIViewController {
        private(set) var timesDismissed = 0
        override func dismiss(animated: Bool, completion: (() -> Void)? = nil) {
            timesDismissed += 1
            FakeModalScreens.dismissed(self, completion: completion)
        }
    }

    /// Lets a test say when its child appears.
    private final class Stage: UIViewController {
        override var shouldAutomaticallyForwardAppearanceMethods: Bool { false }
    }

    /// Counts how often typing was ended in it.
    private final class StageWindow: UIWindow {
        private(set) var typingEnded = 0
        override func endEditing(_ force: Bool) -> Bool {
            typingEnded += 1
            return super.endEditing(force)
        }
    }

    /// A key press, which UIKit gives an app no initializer for.
    private final class Press: UIPress {
        private final class Key: UIKey {
            var letter = ""
            var modifiers: UIKeyModifierFlags = []
            override var characters: String { letter }
            override var charactersIgnoringModifiers: String { letter }
            override var modifierFlags: UIKeyModifierFlags { modifiers }
        }
        private var pressed: UIKey?
        override var key: UIKey? { pressed }

        @MainActor static func of(_ letter: String, with modifiers: UIKeyModifierFlags = []) -> Set<UIPress> {
            let key = Key()
            key.letter = letter
            key.modifiers = modifiers
            let press = Press()
            press.pressed = key
            return [press]
        }
    }

    /// Shows `shell` in a window of the given width. The window decides the
    /// width, so UIKit announces a change to the shell as it does when the
    /// user resizes a scene. The shell appears once the window is laid out,
    /// as in an app, so a narrow one is collapsed by then.
    private func host(_ shell: ReaderSplitViewController, narrow: Bool = false) -> StageWindow {
        let stage = Stage()
        stage.addChild(shell)
        shell.view.frame = stage.view.bounds
        shell.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        stage.view.addSubview(shell.view)
        shell.didMove(toParent: stage)

        let window = StageWindow(frame: CGRect(x: 0, y: 0, width: 1200, height: 900))
        window.rootViewController = stage
        setWidth(of: window, narrow: narrow)
        window.isHidden = false
        window.layoutIfNeeded()
        #expect(shell.isCollapsed == narrow)
        shell.beginAppearanceTransition(true, animated: false)
        shell.endAppearanceTransition()
        return window
    }

    private func setWidth(of window: UIWindow, narrow: Bool) {
        if #available(iOS 17, *) {
            window.traitOverrides.horizontalSizeClass = narrow ? .compact : .regular
        } else if let stage = window.rootViewController, let shell = stage.children.first {
            stage.setOverrideTraitCollection(
                UITraitCollection(horizontalSizeClass: narrow ? .compact : .regular), forChild: shell)
        }
        window.layoutIfNeeded()
    }

    private func unhost(_ window: UIWindow) {
        window.isHidden = true
        window.rootViewController = nil
    }

    /// A shell in a window, with everything up to then dropped from the log.
    private func hosted(narrow: Bool = false, pages: [PageItem] = [],
                        in room: FakeReadingRoom? = nil) -> (FakeRoomShell, StageWindow) {
        let room = room ?? self.room
        let shell = FakeRoomShell(room: room, restoring: SceneState(pages: pages, collectionID: "", layoutMode: 0))
        let window = host(shell, narrow: narrow)
        _ = room.log.take()
        return (shell, window)
    }

    private func tap(_ destination: SidebarDestination) {
        room.sidebar.onDestinationSelected?(destination)
    }

    private func report(_ outcome: FlowOutcome, from role: FlowRole) {
        room.screens[role]?.onFinished?(outcome)
    }

    private func isSpot(_ selection: (any ScopeSelection)?, _ spot: FakeSpot) -> Bool {
        (selection as? FakeSpot) === spot
    }

    // MARK: - How a window starts

    @Test("The screens are made in order, fill the columns, and search in the first shelf")
    func starting() {
        let shell = FakeRoomShell(room: room)
        #expect(room.log.take() == ["make sidebar", "make query list", "list gets the shared session", "make pages"])

        shell.loadViewIfNeeded()
        #expect(room.log.take() == [
            "first = sidebar", "second = query list", "third = pages", "make compact layout", "compact = pocket",
            "make sourceInfo column", "make attachments column",
            "make collectionInfo column", "make collectionMembers column",
            "make saved entries", "make history",
            "list load \(all)", "sidebar active \(all)",
        ])
        #expect(isSpot(shell.selection, room.spot(.collection(all))))
        #expect(shell.preferredDisplayMode == .twoDisplaceSecondary)
        #expect(shell.preferredSplitBehavior == .displace)
        #expect(shell.preferredPrimaryColumnWidthFraction == 0.35)
        #expect(shell.minimumPrimaryColumnWidth == 300)
        #expect(shell.preferredSupplementaryColumnWidthFraction == 0.25)
        #expect(shell.minimumSupplementaryColumnWidth == 250)
        #expect(shell.presentsWithGesture)
        #expect(shell.primaryBackgroundStyle == .none)
        #expect(shell.navigationItem.backButtonDisplayMode == .minimal)
    }

    @Test("A window comes back with its shelf, pages and arrangement; a shelf that is gone gives way")
    func restoring() {
        let state = SceneState(pages: [page(harbour), page(Domain.letters.papers[2])], collectionID: shelf,
                               layoutMode: PageLayoutMode.list.rawValue)
        let shell = FakeRoomShell(room: room, restoring: state)
        shell.loadViewIfNeeded()
        #expect(isSpot(shell.selection, room.spot(.collection(shelf))))
        #expect(shell.sceneState == SceneState(pages: shell.pageContainer.allPages, collectionID: shelf,
                                               layoutMode: PageLayoutMode.list.rawValue))
        #expect(shell.pageContainer.allPages.map(\.entry.key) == state.pages.map(\.entry.key))

        let gone = FakeReadingRoom()
        let other = FakeRoomShell(room: gone, restoring: SceneState(pages: [], collectionID: "shelf-burnt", layoutMode: 99))
        other.loadViewIfNeeded()
        #expect(isSpot(other.selection, gone.spot(.collection(all))))
        #expect(other.pageContainer.currentLayoutMode == FakeReadingRoom().makePageContainer(servesCompactLayout: false).currentLayoutMode)
    }

    @Test("An empty archive selects nothing until it is filled and asked again")
    func emptyArchive() {
        let bare = FakeReadingRoom(shelves: [])
        let shell = FakeRoomShell(room: bare)
        shell.loadViewIfNeeded()
        #expect(shell.selection == nil)
        #expect(!bare.log.take().contains { $0.hasPrefix("list load") })
        shell.search(in: .collection(shelf))
        shell.searchInNeighbour(.next)
        #expect(bare.log.take().isEmpty)
        #expect(shell.sceneState.collectionID == "")

        bare.library.collections = Domain.shelves.map(FakeLibrary.collection)
        shell.searchInInitialScope()
        #expect(bare.log.take() == ["list load \(all)", "sidebar active \(all)"])
    }

    @Test("The setup is offered once, and pages come in front each time the window appears")
    func appearing() {
        let shell = FakeRoomShell(room: room, restoring: SceneState(pages: [page(harbour)], collectionID: "", layoutMode: 0))
        let window = host(shell)
        defer { unhost(window) }
        #expect(room.log.take().suffix(2) == ["offer setup", "show third"])
        shell.viewDidAppear(false)
        #expect(room.log.take() == ["show third"])

        let empty = FakeReadingRoom()
        let bare = FakeRoomShell(room: empty)
        let second = host(bare)
        defer { unhost(second) }
        #expect(empty.log.take().last == "offer setup")
        bare.viewDidAppear(false)
        #expect(empty.log.take().isEmpty)
    }

    // MARK: - Selection

    @Test("A tapped row is searched with the very spot the archive has for it")
    func tappedRows() {
        let (shell, window) = hosted()
        defer { unhost(window) }

        room.sidebar.onSourceSelected?(letters)
        #expect(room.log.take() == ["list load \(letters)", "sidebar active \(letters)", "show second"])
        let old = room.spot(.source(letters))
        #expect(isSpot(shell.selection, old))

        // Another box under the same id: the window keeps the one it has
        // until the user picks again.
        room.replace(.source(letters))
        #expect(isSpot(shell.selection, old))
        room.sidebar.onSourceSelected?(letters)
        #expect(isSpot(shell.selection, room.spot(.source(letters))))
        #expect(!isSpot(shell.selection, old))
        #expect(room.queryList.loaded.last === room.spot(.source(letters)))
        _ = room.log.take()

        room.sidebar.onCollectionSelected?(shelf)
        #expect(room.log.take() == ["list load \(shelf)", "sidebar active \(shelf)", "show second"])
        room.sidebar.onCollectionSelected?("shelf-burnt")
        room.sidebar.onSourceSelected?("box-lost")
        #expect(room.log.take().isEmpty)
    }

    @Test("A scope from outside gives way to the first shelf when the archive does not have it")
    func searchedScopes() {
        let (shell, window) = hosted()
        defer { unhost(window) }
        shell.search(in: .source(ledgers))
        #expect(room.log.take() == ["list load \(ledgers)", "sidebar active \(ledgers)", "show second"])
        shell.search(in: .source("box-lost"))
        #expect(room.log.take() == ["list load \(all)", "sidebar active \(all)", "show second"])
        shell.search(in: .collection("shelf-burnt"))
        #expect(room.log.take() == ["list load \(all)", "sidebar active \(all)", "show second"])
    }

    @Test("Saved entries and history take the list's column and leave the pages where they are")
    func savedEntriesAndHistory() {
        let (shell, window) = hosted()
        defer { unhost(window) }
        let saved = ["second = nil", "second = saved entries", "saved entries reload", "sidebar row flags", "show second"]
        let read = ["second = nil", "second = history", "history reload", "sidebar row readings", "show second"]

        tap(Domain.flags)
        #expect(room.log.take() == saved)
        tap(Domain.flags)
        #expect(room.log.take() == ["saved entries reload", "sidebar row flags", "show second"])
        shell.showHistory()
        #expect(room.log.take() == read)
        shell.showSavedEntries()
        #expect(room.log.take() == saved)
        room.queryList.onViewAllHistory?()
        #expect(room.log.take() == read)

        // A new scope brings the query list back from either.
        for place in [nil, Domain.flags] {
            if let place { tap(place) }
            _ = room.log.take()
            room.sidebar.onCollectionSelected?(shelf)
            #expect(room.log.take() == toQuery + ["list load \(shelf)", "sidebar active \(shelf)", "show second"])
        }
    }

    @Test("Places the app does not offer have no row, and the app opens its own")
    func destinations() {
        let (shell, window) = hosted()
        defer { unhost(window) }
        tap(Domain.hours)
        #expect(room.log.take() == ["open hours"])

        room.closedPlaces = [.savedEntries, .addSource]
        tap(Domain.flags)
        #expect(room.log.take() == ["open flags"])
        shell.showSavedEntries()
        #expect(room.log.take() == ["second = nil", "second = saved entries", "saved entries reload", "show second"])
        tap(Domain.carpenter)
        _ = room.log.take()
        report(.dismissed, from: .collectionInfo)
        #expect(room.log.take().last == #"sidebar deselect ["carpenter@destinations"]"#)
    }

    // MARK: - Entries

    @Test("A found entry opens, then is recorded under what the list searches")
    func foundEntries() {
        let (shell, window) = hosted()
        defer { unhost(window) }
        room.queryList.onOpen?(opening(harbour))
        #expect(room.log.take() == [
            "pages open \(harbour.key) animated", "show third",
            "pages scope \(all)", "record \(harbour.key) in \(letters) from \(all)",
        ])
        // The page has what the archive says; a loose key is recorded as
        // the paper it led to.
        #expect(shell.pageContainer.allPages.first?.title == harbour.title)
        shell.openEntry(QueryOpening(entry: EntryReference(sourceID: letters, key: "1931/01/02-reply"),
                                     title: "reply", sourceTitle: "Letters"))
        #expect(room.log.take().last == "record 1931/01/02-reply.txt in \(letters) from \(all)")

        // The list says where the entry counts as found, not the window.
        room.queryList.countsAsFoundIn = .source(ledgers)
        shell.openEntry(opening(harbour))
        #expect(room.log.take().suffix(2) == ["pages scope \(ledgers)", "record \(harbour.key) in \(letters) from \(ledgers)"])
        #expect(shell.pageContainer.lookupScope == .source(ledgers))
    }

    @Test("A row of the saved entries or the history opens and is recorded from nowhere, unless its box is lost")
    func openedRows() {
        let (shell, window) = hosted()
        defer { unhost(window) }
        let row = Domain.row(harbour, in: Domain.letters, date: nil)
        for select in [room.savedEntryList.onSelect, room.historyList.onSelect] {
            select?(row)
            #expect(room.log.take() == ["pages open \(harbour.key) animated", "show third",
                                        "record \(harbour.key) in \(letters) from nowhere"])
            #expect(shell.pageContainer.allPages.first?.sourceTitle == row.sourceTitle)
            select?(Domain.lostRow(key: "loose/sheet-09.txt", date: nil))
            #expect(room.log.take().isEmpty)
        }
    }

    @Test("A page shown from outside is not recorded")
    func shownPage() {
        let (shell, window) = hosted()
        defer { unhost(window) }
        shell.showPage(page(harbour), animated: false)
        #expect(room.log.take() == ["pages open \(harbour.key)", "show third"])
    }

    // MARK: - Queries

    @Test("Text from outside and the field's own command bring the query list back")
    func queries() {
        let (shell, window) = hosted()
        defer { unhost(window) }
        shell.search(for: "harbour")
        #expect(room.log.take() == ["show second", "list focus 'harbour'"])
        room.pageContainer.onJumpSearchFallback?("fog")
        #expect(room.log.take() == ["show second", "list focus 'fog'"])

        tap(Domain.flags)
        _ = room.log.take()
        shell.search(for: "harbour")
        #expect(room.log.take() == toQuery + ["show second", "list focus 'harbour'"])
        #expect(shell.columns == .query)
        shell.showHistory()
        _ = room.log.take()
        room.pageContainer.onJumpSearchFallback?("fog")
        #expect(room.log.take() == toQuery + ["show second", "list focus 'fog'"])

        shell.showSavedEntries()
        _ = room.log.take()
        shell.focusQueryField()
        #expect(room.log.take() == toQuery + ["show second", "list focus"])
        shell.focusQueryField()
        #expect(room.log.take() == ["show second", "list focus"])
    }

    // MARK: - Management

    @Test("Each management screen: the draft first, then the columns, then what they show")
    func managementScreens() {
        let (shell, window) = hosted()
        defer { unhost(window) }
        let source = ["second = nil", "second = sourceInfo", "third = nil", "third = attachments"]
        let collection = ["second = nil", "second = collectionInfo", "third = nil", "third = collectionMembers"]

        tap(Domain.delivery)
        #expect(room.log.take() == enters + source + [
            "sourceInfo shows addSource", "attachments shows empty", "sidebar row delivery", "show second"])
        #expect(shell.preferredSupplementaryColumnWidthFraction == 0.4)
        #expect(shell.minimumSupplementaryColumnWidth == 400)
        #expect(shell.isManaging)

        room.sidebar.onSourceInfoSelected?(letters)
        #expect(room.log.take() == ["sourceInfo shows sourceDetail \(letters)", "attachments shows attachments \(letters)",
                                    "show second"])

        room.sidebar.onCollectionInfoSelected?(shelf)
        #expect(room.log.take() == ["draft \(shelf)"] + collection + [
            "collectionInfo shows collectionDetail \(shelf)", "collectionMembers shows collectionMembers \(shelf)",
            "show second"])

        room.sidebar.onCollectionInfoSelected?(all)
        #expect(room.log.take() == ["collectionInfo shows defaultCollectionDetail \(all)",
                                    "collectionMembers shows collectionMemberOrder \(all)", "show second"])

        tap(Domain.carpenter)
        #expect(room.log.take() == ["draft new", "collectionInfo shows newCollection New shelf",
                                    "collectionMembers shows newCollectionMembers", "sidebar row carpenter", "show second"])

        // The query comes back with its own widths.
        shell.focusQueryField()
        #expect(room.log.take() == leaves + toQueryAndPages + ["show second"] + deselects + ["show second", "list focus"])
        #expect(shell.preferredSupplementaryColumnWidthFraction == 0.25)
        #expect(shell.minimumSupplementaryColumnWidth == 250)
        #expect(!shell.isManaging)
    }

    @Test("Details opened while browsing begin management, which ends with the drafts dropped")
    func detailsWhileBrowsing() {
        let (shell, window) = hosted()
        defer { unhost(window) }
        let source = ["second = nil", "second = sourceInfo"], collection = ["second = nil", "second = collectionInfo"]
        for (openDetails, id, role, first) in [
            (room.sidebar.onSourceInfoSelected, letters, FlowRole.sourceInfo, source),
            (room.sidebar.onCollectionInfoSelected, shelf, .collectionInfo, ["draft \(shelf)"] + collection),
            (room.sidebar.onCollectionInfoSelected, all, .collectionInfo, collection),
        ] {
            openDetails?(id)
            #expect(room.log.take().starts(with: enters + first))
            #expect(shell.isManaging)
            report(.dismissed, from: role)
            #expect(room.log.take().contains("discard drafts"))
            #expect(!shell.isManaging)
        }
    }

    @Test("Every way out of management drops the drafts once, before what comes next")
    func leavingManagement() {
        let (shell, window) = hosted()
        defer { unhost(window) }
        let out = leaves + toQueryAndPages + ["show second"] + deselects
        func manage() {
            tap(Domain.delivery)
            _ = room.log.take()
        }

        manage()
        room.sidebar.onSourceSelected?(letters)
        #expect(room.log.take() == out + ["list load \(letters)", "sidebar active \(letters)", "show second"])
        manage()
        room.sidebar.onSourceSelected?("box-lost")
        #expect(room.log.take().isEmpty)
        #expect(shell.isManaging)
        shell.search(for: "fog")
        #expect(room.log.take() == out + ["show second", "list focus 'fog'"])
        manage()
        shell.showHistory()
        #expect(room.log.take().starts(with: out + ["second = nil", "second = history"]))
        manage()
        shell.showSavedEntries()
        #expect(room.log.take().starts(with: out + ["second = nil", "second = saved entries"]))
        manage()
        shell.searchInSource(at: 1)
        #expect(room.log.take() == ["box at 1 of shelf 0"] + out
            + ["list load \(ledgers)", "sidebar active \(ledgers)", "show second"])
        manage()
        shell.searchInCollection(at: 1)
        #expect(room.log.take() == ["shelf at 1"] + out + ["list load \(shelf)", "sidebar active \(shelf)", "show second"])
        manage()
        shell.searchInCollection(at: 2)
        #expect(room.log.take().isEmpty)
        shell.searchInNeighbour(.next)
        #expect(room.log.take() == out + ["shelf at 0", "list load \(all)", "sidebar active \(all)", "show second"])
        #expect(!shell.isManaging)
    }

    @Test("A form reports that it is done, that a box was edited or deleted")
    func sourceReports() {
        let (shell, window) = hosted()
        defer { unhost(window) }
        let out = leaves + toQueryAndPages + ["show second"] + deselects

        room.sidebar.onSourceInfoSelected?(letters)
        _ = room.log.take()
        report(.prepareSecondary(.attachments("new")), from: .sourceInfo)
        #expect(room.log.take() == ["attachments shows attachments new"])
        report(.showSecondary(.attachments("new")), from: .sourceInfo)
        report(.collectionChanged(id: shelf), from: .sourceInfo)
        report(.sourceDeleted(id: letters), from: .attachments)
        report(.collectionDeleted(id: shelf), from: .collectionMembers)
        #expect(room.log.take().isEmpty)

        report(.sourceEdited(id: ledgers), from: .sourceInfo)
        #expect(room.log.take() == out + ["list load \(ledgers)", "sidebar active \(ledgers)", "show second"])
        #expect(isSpot(shell.selection, room.spot(.source(ledgers))))

        for (outcome, role, first) in [
            (FlowOutcome.dismissed, FlowRole.sourceInfo, [String]()), (.sourceDeleted(id: letters), .sourceInfo, ["sidebar reload"]),
            (.dismissed, .attachments, []), (.dismissed, .collectionMembers, []),
            (.dismissed, .collectionInfo, ["sidebar reload"]), (.collectionDeleted(id: shelf), .collectionInfo, ["sidebar reload"]),
        ] {
            tap(Domain.delivery)
            _ = room.log.take()
            report(outcome, from: role)
            #expect(room.log.take() == first + out)
            // It is over: a second report only reads the sidebar again.
            report(outcome, from: role)
            #expect(room.log.take() == first)
        }
    }

    @Test("A created shelf is searched, and the form stays when the archive does not have it")
    func collectionReports() {
        let (shell, window) = hosted()
        defer { unhost(window) }
        tap(Domain.carpenter)
        _ = room.log.take()
        report(.collectionCreated(id: "shelf-burnt"), from: .collectionInfo)
        report(.collectionChanged(id: shelf), from: .collectionInfo)
        report(.showSecondary(.collectionMembers(shelf)), from: .collectionInfo)
        #expect(room.log.take() == ["sidebar reload", "sidebar reload"])
        #expect(shell.isManaging)

        report(.collectionCreated(id: shelf), from: .collectionInfo)
        #expect(room.log.take() == ["sidebar reload"] + leaves + toQueryAndPages + ["show second"] + deselects
            + ["list load \(shelf)", "sidebar active \(shelf)", "show second"])
    }

    @Test("While a box is carried in the window is covered; the box is searched once the cover is gone")
    func addingASource() throws {
        let (shell, window) = hosted()
        defer { unhost(window) }
        tap(Domain.delivery)
        _ = room.log.take()
        FakeModalScreens.coversReportGoing
        report(.workStarted(message: "Carrying the box"), from: .sourceInfo)
        let cover = try #require(shell.presentedViewController as? WorkIndicatorViewController)
        #expect(shell.presentedWithAnimation == true)
        #expect(PageInspection.texts(cover.view) == ["Carrying the box"])

        // Reported once: the cover on its way out waits for nothing else.
        report(.sourceAdded(id: ledgers), from: .sourceInfo)
        report(.sourceAdded(id: letters), from: .sourceInfo)
        #expect(room.log.take().isEmpty)
        shell.finishDismissing()
        #expect(shell.presentedViewController == nil)
        #expect(room.log.take() == ["sidebar reload"] + leaves + toQueryAndPages + ["show second"] + deselects
            + ["list load \(ledgers)", "sidebar active \(ledgers)", "show second"])

        tap(Domain.delivery)
        _ = room.log.take()
        FakeModalScreens.coversReportGoing
        report(.workStarted(message: "Carrying the box"), from: .sourceInfo)
        let second = shell.presentedViewController
        report(.workFailed(message: "Dropped it"), from: .sourceInfo)
        report(.sourceAdded(id: letters), from: .sourceInfo)
        #expect(second is WorkIndicatorViewController)
        shell.finishDismissing()
        #expect(shell.presentedViewController == nil)
        #expect(room.log.take().isEmpty)
        #expect(shell.isManaging)

        // Without a cover there is nothing to wait for, and nothing happens.
        report(.sourceAdded(id: letters), from: .sourceInfo)
        #expect(room.log.take().isEmpty)
        #expect(shell.isManaging)
    }

    @Test("A delivery note opens the form and is handed to it; other files are left alone")
    func incomingFiles() {
        let (shell, window) = hosted()
        defer { unhost(window) }
        #expect(!shell.openIncomingFile(URL(fileURLWithPath: "/post/letter.txt")))
        #expect(room.log.take().isEmpty)
        #expect(shell.openIncomingFile(URL(fileURLWithPath: "/post/box-9.delivery")))
        #expect(room.log.take().suffix(5) == ["sourceInfo shows addSource", "attachments shows empty",
                                              "sidebar row delivery", "show second", "sourceInfo takes box-9.delivery"])
    }

    // MARK: - Commands

    @Test("Shelves and boxes are picked by place, also when two shelves share an id")
    func pickingByPlace() {
        let twins = [
            SourceCollection(id: "twin", name: "First", isDefault: false, sourceIDs: [ledgers]),
            SourceCollection(id: "twin", name: "Second", isDefault: true, sourceIDs: [letters, ledgers]),
        ]
        let room = FakeReadingRoom(shelves: twins)
        let (shell, window) = hosted(in: room)
        defer { unhost(window) }
        shell.searchInCollection(at: 1)
        #expect(room.log.take().first == "shelf at 1")
        shell.searchInSource(at: 1)
        #expect(room.log.take().first == "box at 1 of shelf 1")
        shell.searchInSource(at: 2)
        shell.searchInSource(at: -1)
        shell.searchInCollection(at: -1)
        #expect(room.log.take().isEmpty)
        #expect(shell.isEnabled(.selectSource(at: 1)) == true)
        #expect(shell.isEnabled(.selectSource(at: 2)) == false)

        // Of two default shelves the first one counts.
        room.library.collections.append(SourceCollection(id: "annex", name: "Annex", isDefault: true, sourceIDs: [ledgers]))
        #expect(shell.isEnabled(.selectSource(at: 1)) == true)
        shell.searchInSource(at: 1)
        #expect(room.log.take().first == "box at 1 of shelf 1")
    }

    @Test("Each numbered action picks the shelf or box of its number, and can run when there is one")
    func numberedActions() {
        let boxes = (1...9).map { "box-\($0)" }
        let shelves = (0...9).map {
            SourceCollection(id: "shelf-\($0)", name: "\($0)", isDefault: $0 == 0, sourceIDs: $0 == 0 ? boxes : [])
        }
        let room = FakeReadingRoom(shelves: shelves)
        let (shell, window) = hosted(in: room)
        defer { unhost(window) }

        func run(_ action: Selector) -> String? {
            shell.perform(action)
            return room.log.take().first
        }
        let toShelves = [ReaderSplitViewController.firstCollectionAction] + ReaderSplitViewController.collectionActions
        #expect(toShelves.map(run) == (0...9).map { "shelf at \($0)" })
        #expect(ReaderSplitViewController.sourceActions.map(run) == (0...8).map { "box at \($0) of shelf 0" })

        room.library.collections.removeLast()
        room.library.collections[0].sourceIDs.removeLast()
        #expect(toShelves.map(run) == (0...8).map { "shelf at \($0)" } + [nil])
        #expect(ReaderSplitViewController.sourceActions.map(run) == (0...7).map { "box at \($0) of shelf 0" } + [nil])
        for actions in [toShelves, ReaderSplitViewController.sourceActions] {
            #expect(actions.map { shell.canPerformAction($0, withSender: nil) }
                    == Array(repeating: true, count: actions.count - 1) + [false])
        }
    }

    @Test("Each action of the menu runs its command")
    func menuActions() {
        let (shell, window) = hosted(pages: [page(harbour)])
        defer { unhost(window) }
        func run(_ action: Selector) -> [String] {
            shell.perform(action)
            return room.log.take()
        }
        #expect(run(#selector(ReaderSplitViewController.showGridLayout)) == ["pages layout \(PageLayoutMode.grid)"])
        #expect(run(#selector(ReaderSplitViewController.showListLayout)) == ["pages layout \(PageLayoutMode.list)"])
        #expect(run(#selector(ReaderSplitViewController.showColumnsLayout)) == ["pages layout \(PageLayoutMode.columns)"])
        #expect(run(#selector(ReaderSplitViewController.zoomIn)) == ["pages zoom in"])
        #expect(run(#selector(ReaderSplitViewController.zoomOut)) == ["pages zoom out"])
        #expect(run(#selector(ReaderSplitViewController.resetZoom)) == ["pages reset zoom"])
        #expect(run(#selector(ReaderSplitViewController.toggleAppearance)) == ["pages toggle appearance"])
        _ = run(#selector(ReaderSplitViewController.showSavedEntries))
        #expect(shell.columns == .savedEntries)
        _ = run(#selector(ReaderSplitViewController.showHistory))
        #expect(shell.columns == .history)
        _ = run(#selector(ReaderSplitViewController.focusQueryField))
        #expect(shell.columns == .query)
        shell.search(in: .source(letters))
        _ = run(#selector(ReaderSplitViewController.searchInNextScope))
        #expect(shell.selection?.scope == .source(ledgers))
        _ = run(#selector(ReaderSplitViewController.searchInPreviousScope))
        #expect(shell.selection?.scope == .source(letters))
    }

    @Test("Neighbours: shelves in a shelf, boxes in a box, and the first shelf for a scope that is gone")
    func neighbours() {
        let (shell, window) = hosted()
        defer { unhost(window) }
        shell.searchInNeighbour(.previous)
        #expect(shell.selection?.scope == .collection(shelf))
        shell.searchInNeighbour(.next)
        #expect(shell.selection?.scope == .collection(all))
        shell.search(in: .source(letters))
        shell.searchInNeighbour(.next)
        #expect(shell.selection?.scope == .source(ledgers))

        shell.search(in: .collection(shelf))
        room.library.collections.removeLast()
        #expect(shell.selection?.scope == .collection(shelf))
        _ = room.log.take()
        shell.searchInNeighbour(.next)
        #expect(room.log.take() == ["list load \(all)", "sidebar active \(all)", "show second"])
    }

    @Test("An archive without a default shelf: no box commands, and every shelf is an ordinary one")
    func noDefaultCollection() {
        let shelves = Domain.shelves.map {
            SourceCollection(id: $0.id, name: $0.name, isDefault: false, sourceIDs: $0.boxIDs)
        }
        let room = FakeReadingRoom(shelves: shelves)
        let (shell, window) = hosted(in: room)
        defer { unhost(window) }
        #expect(shell.selection?.scope == .collection(all))
        #expect(shell.isEnabled(.selectSource(at: 0)) == false)
        #expect(shell.isEnabled(.selectCollection(at: 1)) == true)
        shell.searchInSource(at: 0)
        #expect(room.log.take().isEmpty)
        room.sidebar.onCollectionInfoSelected?(all)
        #expect(room.log.take().contains("collectionInfo shows collectionDetail \(all)"))
    }

    @Test("Which commands can run depends on the archive, the layout and a modal screen")
    func enabledCommands() {
        let (shell, window) = hosted()
        defer { unhost(window) }
        #expect(shell.isEnabled(.setPageLayout) == true)
        #expect(shell.isEnabled(.selectFirstCollection) == true)
        #expect(shell.isEnabled(.selectCollection(at: 1)) == true)
        #expect(shell.isEnabled(.selectCollection(at: 2)) == false)
        #expect(shell.isEnabled(.selectSource(at: 1)) == true)
        #expect(shell.isEnabled(nil) == nil)
        let layouts = [#selector(ReaderSplitViewController.showColumnsLayout),
                       #selector(ReaderSplitViewController.showGridLayout),
                       #selector(ReaderSplitViewController.showListLayout)]
        let zoom = #selector(ReaderSplitViewController.zoomIn)
        func canRun(_ action: Selector) -> Bool { shell.canPerformAction(action, withSender: nil) }
        #expect(layouts.allSatisfy(canRun))
        #expect(canRun(zoom))
        #expect(!canRun(#selector(UIResponderStandardEditActions.paste(_:))))

        shell.present(Sheet(), animated: false)
        #expect(shell.isEnabled(.selectFirstCollection) == false)
        #expect(shell.isEnabled(nil) == false)
        #expect(!canRun(zoom))
        #expect(!canRun(ReaderSplitViewController.firstCollectionAction))
        shell.perform(#selector(ReaderSplitViewController.dismissSearchOrModal))
        shell.finishDismissing()
        #expect(shell.isEnabled(nil) == nil)
        #expect(canRun(zoom))

        setWidth(of: window, narrow: true)
        #expect(shell.isEnabled(.setPageLayout) == false)
        #expect(!layouts.contains(where: canRun))
        #expect(canRun(zoom))
    }

    @Test("Commands for pages go to the pages on screen")
    func pageCommands() {
        let (shell, window) = hosted(pages: [page(harbour), page(Domain.letters.papers[2])])
        defer { unhost(window) }
        func runAll() {
            shell.zoomIn()
            shell.zoomOut()
            shell.resetZoom()
            shell.toggleAppearance()
        }
        let commands = ["zoom in", "zoom out", "reset zoom", "toggle appearance"]
        runAll()
        shell.setPageLayout(.grid)
        #expect(room.log.take() == commands.map { "pages \($0)" } + ["pages layout \(PageLayoutMode.grid)"])
        #expect(shell.closeFrontPage())
        #expect(room.log.take() == ["pages close \(harbour.key)"])
        #expect(shell.closeFrontPage())
        _ = room.log.take()
        #expect(!shell.closeFrontPage())
        #expect(room.log.take().isEmpty)

        setWidth(of: window, narrow: true)
        _ = room.log.take()
        runAll()
        shell.setPageLayout(.grid)
        #expect(!shell.closeFrontPage())
        #expect(room.log.take() == commands.map { "pocket pages \($0)" })

        // The pocket's page is closed, not the one the columns still have.
        setWidth(of: window, narrow: false)
        shell.showPage(page(harbour), animated: false)
        setWidth(of: window, narrow: true)
        #expect(shell.closeFrontPage())
        let onTop = Domain.letters.papers[2]
        room.compactLayout.pages.openPage(page(onTop), animated: false)
        _ = room.log.take()
        #expect(shell.closeFrontPage())
        #expect(room.log.take() == ["pocket pages close \(onTop.key)"])
        #expect(!shell.closeFrontPage())
        #expect(shell.pageContainer.allPages.map(\.entry.key) == [harbour.key])
    }

    // MARK: - The two search fields

    @Test("The query field closes the page search, which closes only an empty query field")
    func searchFields() async {
        let (shell, window) = hosted()
        defer { unhost(window) }
        let list = room.queryList!, pages = room.pageContainer!
        shell.dismissSearchOrModal()
        #expect(room.log.take().isEmpty)

        pages.searchIsActive = true
        list.onSearchActivated?()
        #expect(room.log.take() == ["pages dismiss search"])
        // The page search closes; the query field gets the keyboard back a
        // turn later, unless it has it.
        list.fieldIsActive = true
        pages.searchIsActive = false
        pages.onSearchDeactivated?()
        #expect(room.log.take().isEmpty)
        await mainQueueTurn()
        #expect(room.log.take() == ["list refocus"])
        list.fieldHasKeyboard = true
        pages.onSearchDeactivated?()
        await mainQueueTurn()
        #expect(room.log.take().isEmpty)

        shell.dismissSearchOrModal()
        #expect(room.log.take() == ["list dismiss field"])

        list.fieldHasText = true
        pages.onSearchActivated?()
        #expect(room.log.take().isEmpty)
        shell.dismissSearchOrModal()
        #expect(room.log.take() == ["pages dismiss search"])
        list.fieldHasText = false
        pages.onSearchActivated?()
        #expect(room.log.take() == ["list dismiss field"])

        // The user closes the query field: nothing has the focus.
        list.onSearchActivated?()
        list.onSearchDeactivated?()
        shell.dismissSearchOrModal()
        #expect(room.log.take().isEmpty)
    }

    @Test("In a narrow window the same rules hold for the compact layout's fields")
    func compactSearchFields() async {
        let (shell, window) = hosted(narrow: true)
        defer { unhost(window) }
        let pocket = room.compactLayout!
        pocket.pages.searchIsActive = true
        pocket.list.onSearchActivated?()
        #expect(room.log.take() == ["pocket pages dismiss search"])
        pocket.list.fieldIsActive = true
        pocket.pages.onSearchDeactivated?()
        await mainQueueTurn()
        #expect(room.log.take() == ["pocket list refocus"])
        pocket.pages.onSearchActivated?()
        #expect(room.log.take() == ["pocket list dismiss field"])
        shell.dismissSearchOrModal()
        #expect(room.log.take() == ["pocket pages dismiss search"])

        pocket.pages.searchIsActive = false
        pocket.list.onSearchActivated?()
        pocket.list.onSearchDeactivated?()
        shell.dismissSearchOrModal()
        #expect(room.log.take().isEmpty)
    }

    @Test("A search field is dismissed before a modal screen is")
    func dismissing() {
        let (shell, window) = hosted()
        defer { unhost(window) }
        let sheet = Sheet()
        shell.present(sheet, animated: false)
        room.queryList.onSearchActivated?()
        shell.dismissSearchOrModal()
        #expect(room.log.take() == ["list dismiss field"])
        #expect(sheet.timesDismissed == 0)
        room.queryList.onSearchDeactivated?()
        shell.dismissSearchOrModal()
        #expect(sheet.timesDismissed == 1)
        shell.finishDismissing()
    }

    @Test("A typed letter starts a query in the list that is on screen, and only while nothing else takes letters")
    func typing() {
        let (shell, window) = hosted()
        defer { unhost(window) }
        func type(_ letter: String, with modifiers: UIKeyModifierFlags = []) -> [String] {
            shell.pressesBegan(Press.of(letter, with: modifiers), with: nil)
            return room.log.take()
        }
        #expect(type("a") == ["show second", "list focus 'a'"])
        #expect(type("A", with: .shift) == ["show second", "list focus 'A'"])
        for modifier in [UIKeyModifierFlags.command, .control, .alternate] {
            #expect(type("a", with: modifier).isEmpty)
        }
        room.queryList.onSearchActivated?()
        #expect(type("a").isEmpty)
        room.queryList.onSearchDeactivated?()
        shell.present(Sheet(), animated: false)
        #expect(type("a").isEmpty)
        shell.finishDismissing()

        for place in [Domain.flags, Domain.delivery] {
            tap(place)
            _ = room.log.take()
            #expect(type("a").isEmpty)
        }
        // The form is still open: also with the pocket's list in front.
        setWidth(of: window, narrow: true)
        _ = room.log.take()
        #expect(type("b").isEmpty)
        shell.focusQueryField()
        _ = room.log.take()
        #expect(type("b") == ["pocket list focus 'b'"])
        room.compactLayout.pretendsToShowList = false
        #expect(type("b").isEmpty)
    }

    @Test("Typing ends when the window changes width, so the next letter starts a query again")
    func typingAcrossWidths() {
        let (shell, window) = hosted()
        defer { unhost(window) }
        room.queryList.onSearchActivated?()
        for narrow in [true, false] {
            let ended = window.typingEnded
            setWidth(of: window, narrow: narrow)
            #expect(window.typingEnded == ended + 1)
            _ = room.log.take()
            shell.pressesBegan(Press.of("b"), with: nil)
            #expect(room.log.take() == (narrow ? ["pocket list focus 'b'"] : ["show second", "list focus 'b'"]))
            room.compactLayout.list.onSearchActivated?()
        }
    }

    // MARK: - The compact layout

    @Test("In a narrow window everything is asked of the compact layout and the columns stay")
    func compactRouting() {
        let (shell, window) = hosted(narrow: true)
        defer { unhost(window) }

        room.sidebar.onSourceSelected?(letters)
        shell.search(in: .collection("shelf-burnt"))
        shell.search(for: "fog")
        shell.focusQueryField()
        shell.openEntry(opening(harbour))
        shell.showPage(page(harbour), animated: true)
        shell.showSavedEntries()
        shell.showHistory()
        #expect(shell.openIncomingFile(URL(fileURLWithPath: "/post/box-9.delivery")))
        #expect(!shell.openIncomingFile(URL(fileURLWithPath: "/post/letter.txt")))
        #expect(room.log.take() == [
            "pocket search \(letters)", "pocket search \(all)", "pocket focus 'fog'", "pocket focus empty",
            "pocket entry \(harbour.key)", "pocket page \(harbour.key) animated", "pocket saved entries",
            "pocket history", "pocket file box-9.delivery in addSource",
        ])
        shell.searchInCollection(at: 1)
        shell.searchInNeighbour(.next)
        #expect(room.log.take() == ["shelf at 1", "pocket search \(shelf)", "shelf at 0", "pocket search \(all)"])

        // What is saved: the pocket's scope and pages in the arrangement of
        // the columns.
        shell.pageContainer.setLayoutMode(.list)

        room.compactLayout.pretended = ReaderHandOff(selection: room.spot(.collection(shelf)), pages: [page(harbour)],
                                                     currentPageIndex: 0, tab: .history)
        #expect(shell.sceneState.collectionID == shelf)
        #expect(shell.sceneState.pages.map(\.entry.key) == [harbour.key])
        #expect(shell.sceneState.layoutMode == PageLayoutMode.list.rawValue)
        room.pageContainer.onPagesEmptied?()
        #expect(room.log.take() == ["pocket hands over", "pocket hands over", "pocket hands over", "show second"])
    }

    @Test("Management that goes on while the window gets narrow ends at the sidebar, which shows before the columns change")
    func compactManagement() {
        let (shell, window) = hosted()
        defer { unhost(window) }
        func manage(_ place: SidebarDestination) {
            setWidth(of: window, narrow: false)
            tap(place)
            setWidth(of: window, narrow: true)
            _ = room.log.take()
        }
        let back = ["show first"] + toQueryAndPages

        manage(Domain.delivery)
        report(.showSecondary(.attachments("new")), from: .sourceInfo)
        #expect(room.log.take() == ["attachments shows attachments new", "show third"])
        report(.dismissed, from: .sourceInfo)
        #expect(room.log.take() == leaves + back + deselects)

        manage(Domain.delivery)
        report(.sourceEdited(id: ledgers), from: .sourceInfo)
        #expect(room.log.take() == ["sidebar browsing true", "sidebar cells"] + deselects
            + ["sidebar active \(ledgers)", "list load \(ledgers)"] + back)
        #expect(isSpot(shell.selection, room.spot(.source(ledgers))))
        manage(Domain.delivery)
        report(.sourceEdited(id: "box-lost"), from: .sourceInfo)
        #expect(room.log.take() == ["sidebar browsing true", "sidebar cells"] + deselects + back)

        manage(Domain.carpenter)
        report(.showSecondary(.collectionMembers(shelf)), from: .collectionInfo)
        #expect(room.log.take() == ["show third"])
        report(.collectionCreated(id: shelf), from: .collectionInfo)
        #expect(room.log.take() == ["sidebar reload", "sidebar browsing true", "sidebar cells", "pocket search \(shelf)"] + back)
        manage(Domain.carpenter)
        report(.collectionCreated(id: "shelf-burnt"), from: .collectionInfo)
        #expect(room.log.take() == ["sidebar reload", "sidebar browsing true", "sidebar cells"] + back)

        manage(Domain.delivery)
        FakeModalScreens.coversReportGoing
        report(.workStarted(message: "Carrying the box"), from: .sourceInfo)
        report(.sourceAdded(id: letters), from: .sourceInfo)
        shell.finishDismissing()
        #expect(room.log.take() == ["sidebar reload", "sidebar browsing true", "sidebar cells"] + deselects
            + ["sidebar active \(letters)", "list load \(letters)"] + back)

        // Text from outside leaves the form open behind the pocket; the
        // field's own command closes it.
        manage(Domain.delivery)
        shell.search(for: "fog")
        #expect(room.log.take() == ["pocket focus 'fog'"])
        #expect(shell.isManaging)
        shell.focusQueryField()
        #expect(room.log.take() == leaves + back + deselects + ["pocket focus empty"])
        #expect(!shell.isManaging)
    }

    @Test("A destination tapped in the compact layout reaches the app with the stack to push on")
    func compactDestinations() throws {
        final class Shell: ReaderSplitViewController {
            var opened: [(String, UINavigationController?)] = []
            override func openDestination(_ destination: SidebarDestination, pushingOn stack: UINavigationController?) {
                opened.append((destination.id, stack))
            }
        }
        let shell = Shell(domain: room, restoring: SceneState(pages: [], collectionID: "", layoutMode: 0))
        shell.loadViewIfNeeded()
        shell.compactLayout.loadViewIfNeeded()
        shell.compactLayout.librarySidebar.onDestinationSelected?(Domain.hours)
        shell.compactLayout.managementList.onSelect?(Domain.hours)
        shell.sidebar.onDestinationSelected?(Domain.hours)
        #expect(shell.opened.map(\.0) == ["hours", "hours", "hours"])
        let stack = try #require(shell.compactLayout.managementList.navigationController)
        #expect(shell.opened.map { $0.1 === stack } == [true, true, false])
        #expect(shell.opened.last?.1 == nil)
    }

    @Test("The field is activated without a tap in a narrow window only")
    func focusByItself() {
        let (shell, window) = hosted()
        defer { unhost(window) }
        room.focusesQueryFieldAutomatically = true
        shell.focusQueryFieldAutomatically()
        #expect(room.log.take().isEmpty)
        setWidth(of: window, narrow: true)
        _ = room.log.take()
        shell.focusQueryFieldAutomatically()
        #expect(room.log.take() == ["pocket focus by itself"])
    }

    // MARK: - Hand-over

    @Test("A window that starts narrow hands its pages over once and starts at the query list, or at the pages the user asked for")
    func startingNarrow() throws {
        let state = SceneState(pages: [page(harbour)], collectionID: shelf, layoutMode: 0)
        for asked in [false, true] {
            let room = FakeReadingRoom()
            let shell = FakeRoomShell(room: room, restoring: state)
            shell.isUserInitiatedScene = asked
            let window = host(shell, narrow: true)
            defer { unhost(window) }
            let log = room.log.take()
            let start = try #require(log.firstIndex(of: "offer setup"))
            #expect(Array(log[start...]) == [
                "offer setup", "pocket takes over \(shelf), [\"\(harbour.key)\"] at 0, query", "pages stop watching",
            ] + (asked ? [] : ["pocket query list"]))
            #expect(isSpot(room.compactLayout.takenOver?.selection, room.spot(.collection(shelf))))
            #expect(!shell.isUserInitiatedScene)

            // A modal screen was dismissed: the pages are the compact
            // layout's now.
            shell.viewDidAppear(false)
            #expect(room.log.take().isEmpty)
        }
    }

    @Test("Without pages a window that starts narrow hands nothing over")
    func startingNarrowWithoutPages() {
        let shell = FakeRoomShell(room: room)
        let window = host(shell, narrow: true)
        defer { unhost(window) }
        #expect(room.log.take().suffix(2) == ["offer setup", "pocket query list"])
        #expect(room.compactLayout.takenOver == nil)
    }

    @Test("Each pair of columns goes to its tab and back")
    func changesOfWidth() {
        let (shell, window) = hosted(pages: [page(harbour)])
        defer { unhost(window) }
        let key = harbour.key
        let taken = ["pocket hands over", "list load \(all)", "sidebar active \(all)", "list reset search",
                     "pages restore [\"\(key)\"] at 0"]
        let steps: [(SidebarDestination?, String)] = [
            (nil, "query"), (Domain.flags, "savedEntries"),
            (SidebarDestination(id: "readings", title: "", symbol: ""), "history"), (Domain.delivery, "management"),
        ]
        for (place, tab) in steps {
            if let place { tap(place) }
            let columns = shell.columns
            _ = room.log.take()
            setWidth(of: window, narrow: true)
            #expect(room.log.take() == ["pocket takes over \(all), [\"\(key)\"] at 0, \(tab)", "pages stop watching"])
            #expect(shell.isCollapsed)
            setWidth(of: window, narrow: false)
            #expect(room.log.take() == taken + ["pocket pages stop watching"])
            #expect(shell.columns == columns)
        }
    }

    @Test("The window keeps its spot through both widths, also when the archive has another one by then")
    func spotsAcrossWidths() {
        let (shell, window) = hosted()
        defer { unhost(window) }
        room.sidebar.onSourceSelected?(letters)
        let old = room.spot(.source(letters))
        room.replace(.source(letters))
        setWidth(of: window, narrow: true)
        #expect(isSpot(room.compactLayout.takenOver?.selection, old))
        setWidth(of: window, narrow: false)
        #expect(isSpot(shell.selection, old))
        #expect(room.queryList.loaded.last === old)
    }

    @Test("The reader stays on the same page through both widths")
    func pagesAcrossWidths() {
        let pages = [page(harbour), page(Domain.letters.papers[2])]
        let (_, window) = hosted(pages: pages)
        defer { unhost(window) }
        let keys = pages.map(\.entry.key)
        room.pageContainer.readerIsOn = 1
        setWidth(of: window, narrow: true)
        #expect(room.log.take().first == "pocket takes over \(all), \(keys) at 1, query")
        setWidth(of: window, narrow: false)
        #expect(room.log.take().contains("pages restore \(keys) at 1"))

        // Only a narrow window has a list to go back to.
        room.pageContainer.onPagesEmptied?()
        #expect(room.log.take().isEmpty)
    }

    @Test("What the user did in the narrow window is there in the wide one")
    func roundTrip() {
        let (shell, window) = hosted(pages: [page(harbour)])
        defer { unhost(window) }
        setWidth(of: window, narrow: true)
        shell.search(in: .source(letters))
        shell.openEntry(opening(Domain.letters.papers[2]))
        shell.showHistory()
        setWidth(of: window, narrow: false)
        #expect(isSpot(shell.selection, room.spot(.source(letters))))
        #expect(shell.pageContainer.allPages.map(\.entry.key) == [Domain.letters.papers[2].key, harbour.key])
        #expect(shell.columns == .history)
    }

    @Test("A wide window shows what the compact layout showed last")
    func takingBack() {
        let (shell, window) = hosted(pages: [page(harbour)])
        defer { unhost(window) }
        let spot = room.spot(.source(ledgers))
        func goThrough(_ tab: ReaderTab?, selection: FakeSpot?, pages: [PageItem] = []) -> [String] {
            setWidth(of: window, narrow: true)
            room.compactLayout.pretended = ReaderHandOff(selection: selection, pages: pages, currentPageIndex: 0, tab: tab)
            _ = room.log.take()
            setWidth(of: window, narrow: false)
            return room.log.take()
        }
        let head = ["pocket hands over", "list load \(ledgers)", "sidebar active \(ledgers)", "list reset search",
                    "pages restore [] at 0"]
        let end = ["pocket pages stop watching"]

        #expect(goThrough(.savedEntries, selection: spot) == head
            + ["second = nil", "second = saved entries", "saved entries reload", "sidebar row flags"] + end)
        #expect(isSpot(shell.selection, spot))
        #expect(shell.pageContainer.allPages.isEmpty)
        #expect(goThrough(.history, selection: spot) == head
            + ["second = nil", "second = history", "history reload", "sidebar row readings"] + end)
        // Management has no columns of its own unless they manage already.
        #expect(goThrough(.management, selection: spot) == head + toQuery + end)
        tap(Domain.flags)
        #expect(goThrough(nil, selection: spot) == head + toQuery + end)

        // Nothing selected there: the columns keep what they have.
        #expect(goThrough(.query, selection: nil) == ["pocket hands over", "list reset search", "pages restore [] at 0"] + end)
        #expect(isSpot(shell.selection, spot))

        // Another tab while the columns manage takes their place, and the
        // drafts are left alone.
        tap(Domain.delivery)
        #expect(goThrough(.history, selection: spot) == head
            + ["second = nil", "second = history", "third = nil", "third = pages", "history reload", "sidebar row readings"] + end)
        #expect(shell.isManaging)
    }

    @Test("The split view's own report hands back at most once")
    func reportedExpansion() {
        let (shell, window) = hosted(narrow: true)
        defer { unhost(window) }
        shell.delegate?.splitViewControllerDidExpand?(shell)
        #expect(room.log.take().first == "pocket hands over")
        shell.delegate?.splitViewControllerDidExpand?(shell)
        #expect(room.log.take().isEmpty)
        // Nor does the change of width that comes after it, or one to the
        // width the window has appeared in.
        setWidth(of: window, narrow: false)
        #expect(room.log.take().isEmpty)
        shell.pretendsToBeCollapsed = true
        shell.viewDidAppear(false)
        shell.pretendsToBeCollapsed = false
        #expect(room.log.take() == ["pocket query list"])
        setWidth(of: window, narrow: true)
        #expect(room.log.take().isEmpty)
        // UIKit asks the delegate nothing else.
        #expect((shell.delegate as? NSObject)?.responds(to: #selector(UISplitViewControllerDelegate.splitViewControllerDidCollapse(_:))) == false)
    }

    // MARK: - Diagnostics and lifetime

    @Test("The shell writes what it does, with the place it wrote it")
    func diagnostics() {
        let shell = FakeRoomShell(room: FakeReadingRoom(shelves: []))
        var lines: [String] = []
        shell.log = { message, file, _ in lines.append("\(file.split(separator: "/").last ?? "") \(message)") }
        shell.loadViewIfNeeded()
        #expect(lines == ["ReaderSplitViewController.swift Nothing to search in yet"])
    }

    @Test("The shell and its room are freed once the window lets go")
    func lifetime() async throws {
        weak var weakShell: FakeRoomShell?
        weak var weakRoom: FakeReadingRoom?
        weak var weakPocket: FakePocketLayout?
        autoreleasepool {
            let room = FakeReadingRoom()
            let shell = FakeRoomShell(room: room)
            let window = host(shell)
            room.sidebar.onDestinationSelected?(Domain.delivery)
            shell.search(in: .source(letters))
            setWidth(of: window, narrow: true)
            unhost(window)
            weakShell = shell
            weakRoom = room
            weakPocket = room.compactLayout
        }
        for _ in 0..<40 where weakShell != nil || weakRoom != nil || weakPocket != nil {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        #expect(weakShell == nil)
        #expect(weakRoom == nil)
        #expect(weakPocket == nil)
    }

    @Test("A shell and the compact layout it makes itself do not keep each other")
    func lifetimeOfPlainShell() async throws {
        weak var weakShell: ReaderSplitViewController?
        weak var weakLayout: ReaderTabBarController?
        autoreleasepool {
            let shell = ReaderSplitViewController(
                domain: FakeReadingRoom(), restoring: SceneState(pages: [], collectionID: "", layoutMode: 0))
            shell.loadViewIfNeeded()
            shell.compactLayout.loadViewIfNeeded()
            weakShell = shell
            weakLayout = shell.compactLayout
        }
        for _ in 0..<40 where weakShell != nil || weakLayout != nil {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        #expect(weakShell == nil)
        #expect(weakLayout == nil)
    }
}
#endif
