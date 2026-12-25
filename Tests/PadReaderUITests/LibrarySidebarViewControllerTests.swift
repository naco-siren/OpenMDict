#if os(iOS)
import Foundation
import Testing
import UIKit
import PadReaderCore
@testable import PadReaderUI

/// The archive's own sidebar, with places it can open and close.
@MainActor
private final class ArchiveSidebar: LibrarySidebarViewController {
    var places = FakeReferenceDomain.destinations
    var folded: Set<LibrarySidebarSection> = []
    private(set) var tappedSigns: [LibrarySidebarItem] = []
    private(set) var unavailable: [String] = []
    var onActivate: (() -> Void)?

    override var destinations: [SidebarDestination] { places }
    override var collapsedSections: Set<LibrarySidebarSection> { folded }
    override func syncStatusTapped(on item: LibrarySidebarItem) { tappedSigns.append(item) }
    override func sceneDidActivate() { onActivate?() }
    override func unavailableSourceTapped(_ id: String, details: Bool) {
        unavailable.append(details ? "details \(id)" : id)
    }
}

/// The entry point UIKit calls for a context menu, declared once more so
/// that a test calls it as UIKit does. The sidebar implements it although
/// iOS 16 deprecates it, because the app supports iOS 15.
@objc private protocol ContextMenuEntry {
    @objc(collectionView:contextMenuConfigurationForItemAtIndexPath:point:)
    func contextMenu(_ collectionView: UICollectionView, at indexPath: IndexPath,
                     point: CGPoint) -> UIContextMenuConfiguration?
}

/// Pins what the library sidebar shows and does over a library that notes
/// every edit: rows and their look in each phase, what each kind of change
/// redraws, selection by tap and from outside, editing, menus, the signs of
/// the sync, and that the sidebar is freed.
@MainActor
@Suite(.serialized)
struct LibrarySidebarViewControllerTests {

    typealias Domain = FakeReferenceDomain

    private let library = FakeLibrary()

    private let all = LibrarySidebarItem.collection("shelf-all", in: .sources)
    private let letters = LibrarySidebarItem.source("box-letters", of: "shelf-all", in: .sources)
    private let ledgers = LibrarySidebarItem.source("box-ledgers", of: "shelf-all", in: .sources)
    private let shelf = LibrarySidebarItem.collection("shelf-correspondence", in: .collections)
    private let member = LibrarySidebarItem.source("box-letters", of: "shelf-correspondence", in: .collections)
    private let shelvesHeader = LibrarySidebarItem.header(.collections)
    private let placesHeader = LibrarySidebarItem.header(.destinations)
    private let flags = LibrarySidebarItem.destination("flags", in: .destinations)
    private let hours = LibrarySidebarItem.destination("hours", in: .destinations)
    private let delivery = LibrarySidebarItem.destination("delivery", in: .destinations)
    private let inlineDelivery = LibrarySidebarItem.destination("delivery", in: .sources)
    private let inlineCarpenter = LibrarySidebarItem.destination("carpenter", in: .collections)

    // MARK: - Hosting

    private func makeSidebar() -> ArchiveSidebar {
        ArchiveSidebar(dataSource: library, strings: Domain.sidebarStrings, symbols: Domain.sidebarSymbols)
    }

    private func host(_ sidebar: UIViewController) -> UIWindow {
        PageInspection.hostController(UINavigationController(rootViewController: sidebar),
                                      size: CGSize(width: 400, height: 1200))
    }

    private func hosted() -> (ArchiveSidebar, UIWindow) {
        let sidebar = makeSidebar()
        let window = host(sidebar)
        layOut(sidebar)
        return (sidebar, window)
    }

    private func unhost(_ window: UIWindow) {
        window.isHidden = true
        window.rootViewController = nil
    }

    private func layOut(_ sidebar: LibrarySidebarViewController) {
        sidebar.view.layoutIfNeeded()
        sidebar.collectionView.layoutIfNeeded()
    }

    // MARK: - Inspection

    /// The rows not inside a folded one, section by section.
    private func shown(_ sidebar: LibrarySidebarViewController) -> [LibrarySidebarItem] {
        sidebar.rows.snapshot().itemIdentifiers
    }

    private func cell(_ sidebar: LibrarySidebarViewController, _ item: LibrarySidebarItem) throws -> LibrarySidebarCell {
        layOut(sidebar)
        let indexPath = try #require(sidebar.rows.indexPath(for: item))
        return try #require(sidebar.collectionView.cellForItem(at: indexPath) as? LibrarySidebarCell)
    }

    private func content(_ sidebar: LibrarySidebarViewController,
                         _ item: LibrarySidebarItem) throws -> UIListContentConfiguration {
        try #require(try cell(sidebar, item).contentConfiguration as? UIListContentConfiguration)
    }

    private func symbol(_ sidebar: LibrarySidebarViewController, _ item: LibrarySidebarItem) throws -> String? {
        PageInspection.symbolName(try content(sidebar, item).image)
    }

    private func background(_ sidebar: LibrarySidebarViewController, _ item: LibrarySidebarItem) throws -> UIColor? {
        try cell(sidebar, item).backgroundConfiguration?.backgroundColor
    }

    /// The row's shown buttons from left to right.
    private func buttons(_ sidebar: LibrarySidebarViewController, _ item: LibrarySidebarItem) throws -> [UIButton] {
        let cell = try cell(sidebar, item)
        return PageInspection.descendants(of: cell).compactMap { $0 as? UIButton }
            .filter { button in
                sequence(first: button as UIView) { $0.superview }.prefix { $0 !== cell }.allSatisfy { !$0.isHidden }
            }
            .sorted { $0.convert($0.bounds, to: cell).minX < $1.convert($1.bounds, to: cell).minX }
    }

    /// The sign of a sum that is syncing. Its symbol is missing before
    /// iOS 18, and the button is then empty.
    private var refreshSign: String? {
        if #available(iOS 18, *) { return "arrow.trianglehead.clockwise.icloud" }
        return nil
    }

    private func buttonSymbols(_ sidebar: LibrarySidebarViewController, _ item: LibrarySidebarItem) throws -> [String?] {
        try buttons(sidebar, item).map { PageInspection.symbolName($0.image(for: .normal)) }
    }

    private func isSpinning(_ sidebar: LibrarySidebarViewController, _ item: LibrarySidebarItem) throws -> Bool {
        PageInspection.descendants(of: try cell(sidebar, item)).contains {
            ($0 as? UIActivityIndicatorView)?.isAnimating == true
        }
    }

    private func selected(_ sidebar: LibrarySidebarViewController) -> [LibrarySidebarItem] {
        (sidebar.collectionView.indexPathsForSelectedItems ?? []).compactMap { sidebar.rows.itemIdentifier(for: $0) }
    }

    /// Folds or unfolds a row as its disclosure control does, which leaves
    /// the rows listed as they are.
    private func setFolded(_ folded: Bool, _ item: LibrarySidebarItem, in sidebar: LibrarySidebarViewController) {
        var snapshot = sidebar.rows.snapshot(for: item.section)
        if folded { snapshot.collapse([item]) } else { snapshot.expand([item]) }
        sidebar.rows.apply(snapshot, to: item.section, animatingDifferences: false)
    }

    // MARK: - Touches

    /// Taps a row as UIKit does, through the list's delegate. Returns
    /// whether the row let itself be selected.
    @discardableResult
    private func tap(_ sidebar: LibrarySidebarViewController, _ item: LibrarySidebarItem) throws -> Bool {
        let list = sidebar.collectionView
        let delegate = try #require(list.delegate)
        let indexPath = try #require(sidebar.rows.indexPath(for: item))
        guard delegate.collectionView?(list, shouldSelectItemAt: indexPath) == true else { return false }
        list.selectItem(at: indexPath, animated: false, scrollPosition: [])
        delegate.collectionView?(list, didSelectItemAt: indexPath)
        return true
    }

    /// The menu a long press on the row opens. The configuration keeps its
    /// provider under the key `actionProvider`.
    private func menu(_ sidebar: LibrarySidebarViewController, _ item: LibrarySidebarItem) throws -> UIMenu? {
        let list = sidebar.collectionView
        let indexPath = try #require(sidebar.rows.indexPath(for: item))
        let delegate = try #require(list.delegate)
        guard delegate.responds(to: #selector(ContextMenuEntry.contextMenu(_:at:point:))),
              let configuration = unsafeBitCast(delegate, to: ContextMenuEntry.self)
                  .contextMenu(list, at: indexPath, point: .zero) else { return nil }
        typealias Provider = @convention(block) ([UIMenuElement]) -> UIMenu?
        let provider = try #require(configuration.value(forKey: "actionProvider") as AnyObject?)
        return unsafeBitCast(provider, to: Provider.self)([])
    }

    private func actions(_ menu: UIMenu?) -> [UIAction] {
        (menu?.children ?? []).flatMap { ($0 as? UIMenu)?.children ?? [$0] }.compactMap { $0 as? UIAction }
    }

    /// Runs an action as a tap on it would. It keeps its handler under the
    /// key `handler`.
    private func run(_ title: String, in menu: UIMenu?) throws {
        let action = try #require(actions(menu).first { $0.title == title })
        typealias Handler = @convention(block) (UIAction) -> Void
        unsafeBitCast(try #require(action.value(forKey: "handler") as AnyObject?), to: Handler.self)(action)
    }

    private func run(_ action: UIAlertAction) throws {
        typealias Handler = @convention(block) (UIAlertAction) -> Void
        unsafeBitCast(try #require(action.value(forKey: "handler") as AnyObject?), to: Handler.self)(action)
    }

    // MARK: - Set-up

    @Test("The sidebar titles itself, offers the edit button and lists the library unfolded")
    func setUp() throws {
        let (sidebar, window) = hosted()
        defer { unhost(window) }

        #expect(sidebar.title == "Archive")
        #expect(sidebar.navigationItem.title == "Archive")
        #expect(sidebar.navigationItem.backButtonTitle == "Shelves")
        #expect(sidebar.navigationItem.backButtonDisplayMode == .minimal)
        #expect(sidebar.navigationItem.largeTitleDisplayMode == .always)
        #expect(sidebar.navigationController?.navigationBar.prefersLargeTitles == true)
        #expect(sidebar.navigationItem.rightBarButtonItem === sidebar.editButtonItem)
        #expect(sidebar.edgesForExtendedLayout == .all)
        #expect(shown(sidebar) == [
            all, letters, ledgers, shelvesHeader, shelf, member, placesHeader, flags, hours, delivery,
            .destination("carpenter", in: .destinations),
        ])
        #expect(try content(sidebar, shelvesHeader).text == "Own shelves")
        #expect(try content(sidebar, placesHeader).text == "Reading room")
        #expect(try content(sidebar, flags).text == "Flagged papers")
        #expect(try symbol(sidebar, flags) == "flag")
        #expect(selected(sidebar).isEmpty)
    }

    @Test("A compact sidebar starts below the bar and leaves the destinations out")
    func compact() throws {
        let sidebar = makeSidebar()
        sidebar.isCompactSidebarMode = true
        let window = host(sidebar)
        defer { unhost(window) }
        layOut(sidebar)

        #expect(sidebar.edgesForExtendedLayout == [])
        #expect(shown(sidebar) == [all, letters, ledgers, shelvesHeader, shelf, member])
        #expect(sidebar.rows.snapshot().sectionIdentifiers == LibrarySidebarSection.allCases)

        sidebar.setEditing(true, animated: false)
        #expect(shown(sidebar).contains(inlineDelivery))
        #expect(shown(sidebar).contains(inlineCarpenter))
        #expect(!shown(sidebar).contains(delivery))
    }

    @Test("Sections an app folds start folded and are unfolded on request")
    func foldedSections() throws {
        let sidebar = makeSidebar()
        sidebar.folded = [.sources, .collections]
        let window = host(sidebar)
        defer { unhost(window) }
        layOut(sidebar)
        #expect(Array(shown(sidebar).prefix(3)) == [all, shelvesHeader, placesHeader])

        sidebar.expand(.sources, animated: false)
        #expect(Array(shown(sidebar).prefix(4)) == [all, letters, ledgers, shelvesHeader])

        // What the app folds counts each time the rows are listed.
        sidebar.reloadData()
        #expect(Array(shown(sidebar).prefix(2)) == [all, shelvesHeader])
        sidebar.folded = []
        sidebar.reloadData()
        #expect(shown(sidebar).contains(member))
    }

    @Test("Before the view loads every call is harmless, and a collection chosen then is selected later")
    func beforeLoading() throws {
        let sidebar = makeSidebar()
        sidebar.reloadData()
        sidebar.selectDestination("flags")
        sidebar.deselect([flags])
        sidebar.setEditing(true, animated: false)
        sidebar.setEditing(false, animated: false)
        sidebar.setActiveSource("box-letters")
        sidebar.setActiveCollection("shelf-correspondence")
        sidebar.expand(.sources, animated: false)
        #expect(!sidebar.isViewLoaded)

        let window = host(sidebar)
        defer { unhost(window) }
        #expect(selected(sidebar) == [shelf])
        #expect(try background(sidebar, shelf) == .systemBlue)
    }

    @Test("A source chosen before the view loads is highlighted but not selected")
    func sourceBeforeLoading() throws {
        let sidebar = makeSidebar()
        sidebar.setActiveSource("box-letters")
        let window = host(sidebar)
        defer { unhost(window) }
        #expect(selected(sidebar).isEmpty)
        #expect(try background(sidebar, letters) == .systemBlue)
        #expect(try background(sidebar, member) == .tertiarySystemFill)
    }

    @Test("A scope selects its collection or its source")
    func scopeChosen() throws {
        let (sidebar, window) = hosted()
        defer { unhost(window) }

        sidebar.setActive(.collection("shelf-correspondence"))
        #expect(selected(sidebar) == [shelf])
        #expect(try background(sidebar, shelf) == .systemBlue)
        sidebar.setActive(.source("box-ledgers"))
        #expect(selected(sidebar) == [ledgers])
        #expect(try background(sidebar, ledgers) == .systemBlue)
        #expect(try background(sidebar, shelf) != .systemBlue)
    }

    // MARK: - Looks

    @Test("A source's row shows how far the source has come")
    func phases() throws {
        let (sidebar, window) = hosted()
        defer { unhost(window) }

        func look(_ phase: SourcePhase) throws -> [String?] {
            library.set(phase, for: "box-letters")
            library.send(.status)
            #expect(try isSpinning(sidebar, letters) == (phase == .loading))
            #expect(try isSpinning(sidebar, member) == (phase == .loading))
            return [try symbol(sidebar, letters), try symbol(sidebar, member)]
        }
        #expect(try look(.unloaded) == ["archivebox", "doc"])
        #expect(try content(sidebar, letters).textProperties.color == .secondaryLabel)
        #expect(try look(.loading) == ["archivebox", "doc"])
        #expect(try look(.described) == ["archivebox", "doc"])
        #expect(try content(sidebar, letters).textProperties.color == .secondaryLabel)
        #expect(try content(sidebar, letters).imageProperties.tintColor == .secondaryLabel)
        #expect(try look(.ready) == ["archivebox", "doc"])
        #expect(try content(sidebar, letters).textProperties.color == .label)
        #expect(try content(sidebar, letters).imageProperties.tintColor == .systemBlue)
        #expect(try look(.failed) == ["exclamationmark.triangle.fill", "exclamationmark.triangle"])
        #expect(try content(sidebar, letters).textProperties.color == .systemRed)
    }

    @Test("A selected source is open in every collection, and a selected collection opens its sources")
    func openSymbols() throws {
        let (sidebar, window) = hosted()
        defer { unhost(window) }

        try tap(sidebar, letters)
        #expect(try symbol(sidebar, letters) == "archivebox.fill")
        #expect(try background(sidebar, letters) == .systemBlue)
        #expect(try symbol(sidebar, member) == "doc.fill")
        #expect(try background(sidebar, member) == .tertiarySystemFill)
        #expect(try symbol(sidebar, ledgers) == "archivebox")

        try tap(sidebar, shelf)
        #expect(try symbol(sidebar, shelf) == "tray.fill")
        #expect(try symbol(sidebar, member) == "doc.fill")
        #expect(try background(sidebar, member) != .tertiarySystemFill)
        #expect(try symbol(sidebar, letters) == "archivebox")

        try tap(sidebar, all)
        #expect(try symbol(sidebar, all) == "building.columns")
        #expect(try background(sidebar, all) == .systemBlue)
        #expect(try symbol(sidebar, shelf) == "tray")
        #expect(try symbol(sidebar, letters) == "archivebox.fill")
        #expect(try symbol(sidebar, member) == "doc")
    }

    @Test("While the app does not browse the library nothing in it is highlighted")
    func notBrowsing() throws {
        let (sidebar, window) = hosted()
        defer { unhost(window) }
        try tap(sidebar, shelf)

        sidebar.isBrowsing = false
        sidebar.setNeedsUpdateAllCells()
        #expect(try symbol(sidebar, shelf) == "tray")
        #expect(try background(sidebar, shelf) == .clear)
        #expect(try symbol(sidebar, member) == "doc")
        #expect(selected(sidebar) == [shelf])

        // A destination is not part of the library.
        try tap(sidebar, flags)
        #expect(try background(sidebar, flags) == .systemBlue)

        sidebar.isBrowsing = true
        sidebar.setActiveCollection("shelf-correspondence")
        #expect(try symbol(sidebar, shelf) == "tray.fill")
    }

    // MARK: - Changes

    @Test("The same rows are redrawn, so what the user folded stays folded")
    func sameOutline() throws {
        let (sidebar, window) = hosted()
        defer { unhost(window) }
        setFolded(true, shelf, in: sidebar)
        #expect(!shown(sidebar).contains(member))

        library.set(.loading, for: "box-letters")
        library.send(.outline)
        #expect(!shown(sidebar).contains(member))
        #expect(try isSpinning(sidebar, letters))

        library.collections.append(SourceCollection(id: "shelf-new", name: "New"))
        library.send(.outline)
        #expect(shown(sidebar).contains(member))
        #expect(shown(sidebar).contains(.collection("shelf-new", in: .collections)))
    }

    @Test("A change of the outline or of names is handled before the library goes on; one of status waits for the layout")
    func synchronousChanges() throws {
        let (sidebar, window) = hosted()
        defer { unhost(window) }

        library.collections.removeLast()
        library.send(.outline)
        #expect(!shown(sidebar).contains(shelf))
        #expect(shown(sidebar).contains(inlineCarpenter))

        // Only the rows of sources and collections are redrawn at once.
        let row = try cell(sidebar, letters)
        library.sources["box-letters"] = SourceSummary(title: "Post", phase: .ready)
        #expect((row.contentConfiguration as? UIListContentConfiguration)?.text == "Letters, 1920–1931")
        library.send(.names)
        #expect((row.contentConfiguration as? UIListContentConfiguration)?.text == "Post")

        // A change of status only marks the rows; they are redrawn at the
        // next layout.
        let other = try cell(sidebar, ledgers)
        library.set(.failed, for: "box-ledgers")
        library.send(.status)
        #expect((other.contentConfiguration as? UIListContentConfiguration)?.textProperties.color == .label)
        layOut(sidebar)
        #expect((other.contentConfiguration as? UIListContentConfiguration)?.textProperties.color == .systemRed)
    }

    @Test("A renamed collection shows its name, also when the same change lists the rows again")
    func renamedCollections() throws {
        let (sidebar, window) = hosted()
        defer { unhost(window) }
        library.collections[1].name = "Post"
        library.collections[0].name = "All of it"
        library.send([.outline, .names])
        #expect(try content(sidebar, shelf).text == "Post")
        #expect(try content(sidebar, all).text == "All of it")

        library.collections[1].name = "Mail"
        library.collections.append(SourceCollection(id: "shelf-new", name: "New"))
        library.send([.outline, .names])
        #expect(try content(sidebar, shelf).text == "Mail")
    }

    @Test("A row whose source is gone keeps its look until the rows are listed again")
    func goneSource() throws {
        let (sidebar, window) = hosted()
        defer { unhost(window) }
        library.sources["box-letters"] = nil
        library.send([.names, .status])
        #expect(try content(sidebar, letters).text == "Letters, 1920–1931")
        #expect(try !tap(sidebar, letters))
        library.collections = library.collections.map {
            var left = $0
            left.sourceIDs.removeAll { $0 == "box-letters" }
            return left
        }
        library.send(.outline)
        #expect(!shown(sidebar).contains(letters))
    }

    @Test("Without a default collection the rows stay, and the library is listed when it has one again")
    func noDefaultCollection() throws {
        let (sidebar, window) = hosted()
        defer { unhost(window) }
        let before = shown(sidebar), kept = library.collections
        library.collections = []
        library.send(.outline)
        sidebar.reloadData()
        #expect(shown(sidebar) == before)
        #expect(try menu(sidebar, letters) == nil)
        library.collections = [kept[0]]
        library.send(.outline)
        #expect(!shown(sidebar).contains(shelf))
    }

    @Test("A scene that becomes active asks the app first, then brings the destinations offered since")
    func sceneActivation() async throws {
        let (sidebar, window) = hosted()
        defer { unhost(window) }
        var calls = 0
        sidebar.onActivate = { [weak sidebar] in
            calls += 1
            sidebar?.places = [Domain.hours]
        }
        library.send(.status)
        #expect(shown(sidebar).contains(flags))
        NotificationCenter.default.post(name: UIScene.didActivateNotification, object: nil)
        #expect(calls == 1)
        #expect(!shown(sidebar).contains(flags))
        #expect(shown(sidebar).last == hours)
    }

    @Test("A destination first offered after the view loaded shows what it says and opens")
    func laterDestination() throws {
        let (sidebar, window) = hosted()
        defer { unhost(window) }
        let hall = SidebarDestination(id: "hall", title: "New hall", symbol: "building")
        var opened: [SidebarDestination] = []
        sidebar.onDestinationSelected = { opened.append($0) }
        sidebar.places = [Domain.hours, hall]
        NotificationCenter.default.post(name: UIScene.didActivateNotification, object: nil)
        let row = LibrarySidebarItem.destination("hall", in: .destinations)
        #expect(try content(sidebar, row).text == "New hall")
        #expect(try symbol(sidebar, row) == "building")
        try tap(sidebar, row)
        #expect(opened == [hall])
    }

    @Test("A destination that says something else shows it once the destinations are read again")
    func renamedDestination() throws {
        let (sidebar, window) = hosted()
        defer { unhost(window) }
        let flagged = SidebarDestination(id: "flags", title: "Flagged papers (2)", symbol: "flag.fill",
                                         staysSelected: true)
        sidebar.places = [flagged, Domain.hours, Domain.delivery, Domain.carpenter]
        library.send(.status)
        #expect(try content(sidebar, flags).text == "Flagged papers")
        NotificationCenter.default.post(name: UIScene.didActivateNotification, object: nil)
        #expect(try content(sidebar, flags).text == "Flagged papers (2)")
        #expect(try symbol(sidebar, flags) == "flag.fill")
        var opened: [SidebarDestination] = []
        sidebar.onDestinationSelected = { opened.append($0) }
        try tap(sidebar, flags)
        #expect(opened == [flagged])
    }

    // MARK: - Taps

    @Test("A tap selects a collection or a ready source and says which")
    func taps() throws {
        let (sidebar, window) = hosted()
        defer { unhost(window) }
        var calls: [String] = []
        sidebar.onCollectionSelected = { calls.append("collection \($0)") }
        sidebar.onSourceSelected = { calls.append("source \($0)") }

        try tap(sidebar, all)
        try tap(sidebar, shelf)
        #expect(sidebar.activeCollectionID == "shelf-correspondence")
        try tap(sidebar, member)
        #expect(sidebar.activeCollectionID == nil)
        #expect(sidebar.activeSourceID == "box-letters")
        #expect(calls == ["collection shelf-all", "collection shelf-correspondence", "source box-letters"])
        #expect(selected(sidebar) == [member])

        #expect(try !tap(sidebar, shelvesHeader))
        for phase in [SourcePhase.unloaded, .loading, .described, .failed] {
            library.set(phase, for: "box-ledgers")
            #expect(try !tap(sidebar, ledgers))
        }
        #expect(calls.count == 3)
    }

    @Test("A destination that stays selected takes the place of the library's selection; another leaves it")
    func destinationTaps() throws {
        let (sidebar, window) = hosted()
        defer { unhost(window) }
        var opened: [SidebarDestination] = []
        sidebar.onDestinationSelected = { opened.append($0) }

        try tap(sidebar, shelf)
        try tap(sidebar, hours)
        #expect(opened == [Domain.hours])
        #expect(sidebar.activeCollectionID == "shelf-correspondence")
        #expect(selected(sidebar).isEmpty)

        try tap(sidebar, flags)
        #expect(opened == [Domain.hours, Domain.flags])
        #expect(sidebar.activeCollectionID == nil)
        #expect(selected(sidebar) == [flags])
        #expect(try background(sidebar, flags) == .systemBlue)
        #expect(try symbol(sidebar, shelf) == "tray")
        #expect(try symbol(sidebar, member) == "doc")
    }

    @Test("While editing, only the destinations below other rows can be tapped, which ends editing first")
    func tapsWhileEditing() throws {
        let (sidebar, window) = hosted()
        defer { unhost(window) }
        var calls: [String] = []
        sidebar.onEditingChanged = { calls.append("editing \($0)") }
        sidebar.onDestinationSelected = { calls.append($0.id) }
        try tap(sidebar, shelf)
        sidebar.setEditing(true, animated: false)

        for item in [all, letters, shelf, member, flags, hours, delivery, shelvesHeader] {
            #expect(try !tap(sidebar, item), "\(item)")
        }
        #expect(try content(sidebar, flags).textProperties.color == .tertiaryLabel)
        #expect(try content(sidebar, inlineDelivery).textProperties.color != .tertiaryLabel)
        #expect(try background(sidebar, shelf) == .clear)

        #expect(try tap(sidebar, inlineDelivery))
        #expect(calls == ["editing true", "editing false", "delivery"])
        #expect(!sidebar.isEditing)
        #expect(sidebar.activeCollectionID == nil)
        #expect(selected(sidebar).isEmpty)
        #expect(!shown(sidebar).contains(inlineDelivery))
    }

    @Test("The app hears that editing begins or ends before the rows change")
    func editingCallbackFirst() throws {
        let (sidebar, window) = hosted()
        defer { unhost(window) }
        var listed: [Bool] = []
        sidebar.onEditingChanged = { [inlineDelivery] _ in
            listed.append(sidebar.rows.snapshot().itemIdentifiers.contains(inlineDelivery))
        }
        sidebar.setEditing(true, animated: false)
        sidebar.setEditing(false, animated: false)
        #expect(listed == [false, true])
    }

    @Test("A tap that does nothing on a source that is not ready is reported, also on its details button")
    func unavailableTaps() throws {
        let (sidebar, window) = hosted()
        defer { unhost(window) }
        library.set(.loading, for: "box-letters")
        library.send(.status)
        #expect(try tap(sidebar, letters) == false)
        library.set(.ready, for: "box-letters")
        library.send(.status)
        #expect(try tap(sidebar, letters))
        #expect(sidebar.unavailable == ["box-letters"])

        library.set(.described, for: "box-letters")
        library.send(.status)
        sidebar.setEditing(true, animated: false)
        #expect(try tap(sidebar, letters) == false)
        PageInspection.tap(try #require(try buttons(sidebar, letters).last))
        library.sources["box-letters"] = nil
        PageInspection.tap(try #require(try buttons(sidebar, letters).last))
        sidebar.setEditing(false, animated: false)
        #expect(try tap(sidebar, letters) == false)
        #expect(sidebar.unavailable == ["box-letters", "details box-letters", "details box-letters"])
    }

    // MARK: - Selecting from outside

    @Test("Selecting from outside shows the selection without calling back")
    func selectingFromOutside() throws {
        let (sidebar, window) = hosted()
        defer { unhost(window) }
        sidebar.onCollectionSelected = { _ in Issue.record("called back") }
        sidebar.onSourceSelected = { _ in Issue.record("called back") }
        sidebar.onDestinationSelected = { _ in Issue.record("called back") }

        sidebar.setActiveCollection("shelf-all")
        #expect(selected(sidebar) == [all])
        sidebar.setActiveSource("box-letters")
        #expect(selected(sidebar) == [letters])
        setFolded(true, all, in: sidebar)
        sidebar.setActiveSource("box-letters")
        #expect(selected(sidebar) == [member])

        sidebar.selectDestination("delivery")
        #expect(selected(sidebar) == [delivery])
        #expect(sidebar.activeSourceID == nil)
        sidebar.selectDestination("no such place")
        #expect(selected(sidebar) == [delivery])
        sidebar.deselect([flags, inlineDelivery])
        #expect(selected(sidebar) == [delivery])
        sidebar.deselect([delivery])
        #expect(selected(sidebar).isEmpty)
    }

    @Test("A source selected from outside is highlighted in every collection at once")
    func outsideSourceLooks() throws {
        let (sidebar, window) = hosted()
        defer { unhost(window) }
        sidebar.setActiveCollection("shelf-all")
        #expect(try symbol(sidebar, letters) == "archivebox.fill")
        sidebar.setActiveSource("box-letters")
        #expect(try background(sidebar, member) == .tertiarySystemFill)
        #expect(try symbol(sidebar, ledgers) == "archivebox")

        // A collection chosen then ends the highlight of the source.
        sidebar.setActiveCollection("shelf-correspondence")
        #expect(try background(sidebar, letters) == .clear)
        #expect(try background(sidebar, member) != .tertiarySystemFill)

        // So does a destination chosen from outside.
        sidebar.setActiveSource("box-letters")
        sidebar.selectDestination("flags")
        #expect(try background(sidebar, member) != .tertiarySystemFill)
    }

    // MARK: - Editing

    @Test("While editing, rows offer their details and the signs of the sync")
    func editingButtons() throws {
        library.sourceStates = ["box-letters": .tooLarge]
        library.collectionHealth = ["shelf-correspondence": .syncing]
        library.sectionHealth = [.sources: .failed, .collections: .interrupted]
        let (sidebar, window) = hosted()
        defer { unhost(window) }
        for item in [all, letters, ledgers, shelf, member, shelvesHeader] {
            #expect(try buttons(sidebar, item).isEmpty)
        }

        sidebar.setEditing(true, animated: false)
        #expect(try buttonSymbols(sidebar, all) == ["exclamationmark.icloud", "info.circle"])
        #expect(try buttonSymbols(sidebar, letters) == ["xmark.icloud", "info.circle"])
        #expect(try buttonSymbols(sidebar, ledgers) == ["info.circle"])
        #expect(try buttonSymbols(sidebar, shelf) == [refreshSign, "info.circle"])
        #expect(try buttonSymbols(sidebar, member) == [])
        #expect(try buttonSymbols(sidebar, shelvesHeader) == ["bolt.horizontal.icloud"])
        #expect(try buttonSymbols(sidebar, placesHeader) == [])

        for item in [letters, all, shelf, shelvesHeader] {
            PageInspection.tap(try #require(try buttons(sidebar, item).first))
        }
        #expect(sidebar.tappedSigns == [letters, all, shelf, shelvesHeader])
        #expect(sidebar.isEditing)

        sidebar.setEditing(false, animated: false)
        #expect(try buttons(sidebar, all).isEmpty)
        #expect(try buttons(sidebar, letters).isEmpty)
    }

    @Test("Each state of the sync has its sign, and no state has none")
    func syncSigns() throws {
        let (sidebar, window) = hosted()
        defer { unhost(window) }
        sidebar.setEditing(true, animated: false)

        let states: [(SourceSyncState, String, UIColor)] = [
            (.synced, "checkmark.icloud", .secondaryLabel), (.pending, "arrow.clockwise.icloud", .secondaryLabel),
            (.tooLarge, "xmark.icloud", .systemOrange), (.failed, "exclamationmark.icloud", .systemRed),
        ]
        for (state, sign, color) in states {
            library.sourceStates = ["box-letters": state]
            library.send(.status)
            #expect(try buttonSymbols(sidebar, letters) == [sign, "info.circle"])
            #expect(try buttons(sidebar, letters).first?.tintColor == color)
        }
        let healths: [(SyncHealth, String?, UIColor)] = [
            (.healthy, "checkmark.icloud", .secondaryLabel), (.syncing, refreshSign, .secondaryLabel),
            (.interrupted, "bolt.horizontal.icloud", .systemOrange), (.failed, "exclamationmark.icloud", .systemRed),
        ]
        for (health, sign, color) in healths {
            library.sectionHealth = [.sources: health]
            library.send(.status)
            #expect(try buttonSymbols(sidebar, all) == [sign, "info.circle"])
            #expect(try buttons(sidebar, all).first?.tintColor == color)
        }
        library.sectionHealth = [:]
        library.send(.status)
        #expect(try buttonSymbols(sidebar, all) == ["info.circle"])
    }

    @Test("The details of a source wait for its content, though its button shows with its description")
    func infoButtons() throws {
        let (sidebar, window) = hosted()
        defer { unhost(window) }
        var calls: [String] = []
        sidebar.onEditingChanged = { calls.append("editing \($0)") }
        sidebar.onSourceInfoSelected = { calls.append("source \($0)") }
        sidebar.onCollectionInfoSelected = { calls.append("collection \($0)") }

        sidebar.setEditing(true, animated: false)
        for phase in [SourcePhase.unloaded, .loading, .failed] {
            library.set(phase, for: "box-letters")
            library.send(.status)
            #expect(try buttons(sidebar, letters).isEmpty)
        }
        library.set(.described, for: "box-letters")
        library.send(.status)
        PageInspection.tap(try #require(try buttons(sidebar, letters).last))
        #expect(calls == ["editing true"])
        #expect(sidebar.isEditing)

        library.set(.ready, for: "box-letters")
        library.send(.status)
        PageInspection.tap(try #require(try buttons(sidebar, letters).last))
        #expect(calls == ["editing true", "editing false", "source box-letters"])

        for (item, id) in [(all, "shelf-all"), (shelf, "shelf-correspondence")] {
            sidebar.setEditing(true, animated: false)
            calls = []
            PageInspection.tap(try #require(try buttons(sidebar, item).last))
            #expect(calls == ["editing false", "collection \(id)"])
        }
    }

    // MARK: - Menus

    @Test("A collection and a source of the default one have a menu")
    func menus() throws {
        let (sidebar, window) = hosted()
        defer { unhost(window) }
        var calls: [String] = []
        sidebar.onSourceInfoSelected = { calls.append("source \($0)") }
        sidebar.onCollectionInfoSelected = { calls.append("collection \($0)") }

        #expect(actions(try menu(sidebar, all)).map(\.title) == ["Read label"])
        #expect(actions(try menu(sidebar, letters)).map(\.title) == ["Relabel"])
        #expect(actions(try menu(sidebar, shelf)).map(\.title)
                == ["Relabel", "Shelve higher", "Shelve lower", "Dismantle shelf"])
        #expect(actions(try menu(sidebar, shelf)).last?.attributes.contains(.destructive) == true)
        for item in [member, shelvesHeader, flags] {
            #expect(try menu(sidebar, item) == nil)
        }

        // The menu leaves editing as it is, and offers the details of a
        // source in any phase.
        library.set(.loading, for: "box-letters")
        sidebar.setEditing(true, animated: false)
        try run("Read label", in: menu(sidebar, all))
        try run("Relabel", in: menu(sidebar, shelf))
        try run("Relabel", in: menu(sidebar, letters))
        #expect(calls == ["collection shelf-all", "collection shelf-correspondence", "source box-letters"])
        #expect(sidebar.isEditing)
    }

    @Test("A collection moves one place at a time and not past the ends")
    func moving() throws {
        library.collections += ["a", "b"].map { SourceCollection(id: $0, name: $0) }
        let (sidebar, window) = hosted()
        defer { unhost(window) }
        func shelves() -> [String] {
            shown(sidebar).filter { $0.kind == .collection && $0.section == .collections }.map(\.id)
        }
        func disabled(_ id: String) throws -> [String] {
            actions(try menu(sidebar, .collection(id, in: .collections)))
                .filter { $0.attributes.contains(.disabled) }.map(\.title)
        }
        #expect(try disabled("shelf-correspondence") == ["Shelve higher"])
        #expect(try disabled("a") == [])
        #expect(try disabled("b") == ["Shelve lower"])

        try run("Shelve lower", in: menu(sidebar, shelf))
        #expect(library.reordered == [["a", "shelf-correspondence", "b"]])
        #expect(shelves() == ["a", "shelf-correspondence", "b"])
        try run("Shelve higher", in: menu(sidebar, .collection("b", in: .collections)))
        #expect(shelves() == ["a", "b", "shelf-correspondence"])

        // The menu was open while the collection went.
        let open = try menu(sidebar, shelf)
        library.collections.removeLast()
        try run("Shelve higher", in: open)
        #expect(library.reordered.count == 2)
    }

    @Test("A collection is deleted only once that is confirmed, from its menu or a swipe")
    func deleting() throws {
        let (sidebar, window) = hosted()
        defer { unhost(window) }

        try run("Dismantle shelf", in: menu(sidebar, shelf))
        let alert = try #require(sidebar.presentedViewController as? UIAlertController)
        #expect(alert.title == "Dismantle shelf")
        #expect(alert.message == "Correspondence comes down")
        #expect(alert.actions.map(\.title) == ["Leave it", "Dismantle"])
        #expect(alert.actions.map(\.style) == [.cancel, .destructive])
        #expect(library.deleted.isEmpty)

        try run(alert.actions[1])
        #expect(library.deleted == ["shelf-correspondence"])
        #expect(!shown(sidebar).contains(shelf))
        #expect(shown(sidebar).contains(inlineCarpenter))
    }

    @Test("Only collections the user made can be swiped away")
    func swiping() throws {
        let (sidebar, window) = hosted()
        defer { unhost(window) }
        func swipe(_ item: LibrarySidebarItem) throws -> UIContextualAction? {
            let indexPath = try #require(sidebar.rows.indexPath(for: item))
            return sidebar.swipeActions(at: indexPath)?.actions.first
        }
        for item in [all, letters, member, shelvesHeader, flags] {
            #expect(try swipe(item) == nil)
        }
        let action = try #require(try swipe(shelf))
        #expect(action.title == "Dismantle")
        #expect(action.style == .destructive)
        var finished: [Bool] = []
        action.handler(action, UIView()) { finished.append($0) }
        #expect(finished == [true])
        #expect(sidebar.presentedViewController is UIAlertController)
        #expect(library.deleted.isEmpty)
    }

    // MARK: - Frames

    @Test("Frames are of the matching rows on screen, in the asked view")
    func frames() throws {
        let (sidebar, window) = hosted()
        defer { unhost(window) }
        let row = try cell(sidebar, shelf)
        #expect(sidebar.frames(in: window) { $0 == shelf } == [row.convert(row.bounds, to: window)])
        #expect(sidebar.frames(in: window) { $0.kind == .source }.count == 3)
        #expect(sidebar.frames(in: window) { $0 == inlineCarpenter }.isEmpty)
    }

    // MARK: - Lifetime

    @Test("The sidebar is freed after it was used, though the library lives on")
    func lifetime() async throws {
        weak var gone: LibrarySidebarViewController?
        weak var list: UICollectionView?
        func use() throws {
            let (sidebar, window) = hosted()
            gone = sidebar
            list = sidebar.collectionView
            sidebar.onSourceSelected = { _ in }
            sidebar.setEditing(true, animated: false)
            layOut(sidebar)
            _ = try menu(sidebar, shelf)
            _ = sidebar.swipeActions(at: try #require(sidebar.rows.indexPath(for: shelf)))
            library.send([.outline, .names, .status])
            sidebar.setEditing(false, animated: false)
            unhost(window)
        }
        try use()
        for _ in 0..<50 where gone != nil || list != nil {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        #expect(gone == nil)
        #expect(list == nil)
        library.send([.outline, .names, .status])
        NotificationCenter.default.post(name: UIScene.didActivateNotification, object: nil)
    }
}
#endif
