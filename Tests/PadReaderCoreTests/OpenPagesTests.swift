import Testing
import Foundation
@testable import PadReaderCore

//
//  Tests for `OpenPages`.
//
//  The file has six parts: stand-ins for the app's types, a whole-state
//  Reference transcribed from the app, a Rewired that uses `OpenPages` the
//  way the app does, a generator of operation scripts, coverage counters,
//  and the tests.
//
//  Provenance. The Reference is a transcription of the mutating functions of
//  `Apps/iOS/OpenMDict-iOS/OpenMDict-iOS/Screens/Detail/DetailContainerViewController.swift`
//  as of commit 2aa53872. Functions are named as they are named there. The
//  trailing `// NN` comments are line numbers of that file at that commit;
//  they go stale with the commit that wires the container to `OpenPages`.
//  The ops that follow `fixes` are handleEntryLink, the watch, the end of a
//  wait, and re-opening; with an empty set the Reference is the
//  transcription.
//

// MARK: - Stand-ins

/// Stands for `ArticleContentState` (ArticleDisplayItem.swift).
private enum ContentState: Equatable {
    case pending
    case loaded(html: String)
    case notFound
    case unavailable
    case failed
}

/// Stands for `MDictWordEntry`: the key the entry is stored under, its
/// content, and whether a lookup fallback found it under another key than
/// the one asked for.
private struct TestEntry {
    let key: String
    let html: String
    let fallback: String?
}

/// Stands for `ArticleDisplayItem` (ArticleDisplayItem.swift:36 onward).
/// The id is fixed at init as "dictId:word"; equality is written out over
/// every field but `origin`, as there.
private struct TestPage: Equatable, CustomStringConvertible {
    /// Stands for `ArticleOrigin`: opened by the user in this session, or
    /// read back from the saved scene state.
    enum Origin: Equatable {
        case opened
        case restored
    }

    let id: String
    let word: String
    let dictId: String
    let dictName: String
    var contentState: ContentState
    let resolvedFrom: String?
    var origin: Origin

    init(
        word: String, dictId: String, dictName: String,
        contentState: ContentState = .pending, resolvedFrom: String? = nil, origin: Origin = .opened
    ) {
        self.id = "\(dictId):\(word)"
        self.word = word
        self.dictId = dictId
        self.dictName = dictName
        self.contentState = contentState
        self.resolvedFrom = resolvedFrom
        self.origin = origin
    }

    static func pending(word: String, dictId: String, dictName: String, origin: Origin = .opened) -> TestPage {
        TestPage(word: word, dictId: dictId, dictName: dictName, origin: origin)
    }

    static func == (lhs: TestPage, rhs: TestPage) -> Bool {
        lhs.id == rhs.id && lhs.word == rhs.word && lhs.dictId == rhs.dictId
            && lhs.dictName == rhs.dictName && lhs.contentState == rhs.contentState
            && lhs.resolvedFrom == rhs.resolvedFrom
    }

    /// `ArticleDisplayItem.filled(with:)`: a direct hit keeps the id; a
    /// fallback hit builds a new page under the entry's key.
    func filled(with entry: TestEntry) -> TestPage {
        let content = ContentState.loaded(html: entry.html)
        guard entry.fallback == nil else {
            return TestPage(
                word: entry.key, dictId: dictId, dictName: dictName,
                contentState: content, resolvedFrom: word, origin: origin)
        }
        var filled = self
        filled.contentState = content
        return filled
    }

    var description: String {
        let state: String
        switch contentState {
        case .pending: state = "pending"
        case .loaded(let html): state = "loaded \(html)"
        case .notFound: state = "notFound"
        case .unavailable: state = "unavailable"
        case .failed: state = "failed"
        }
        return "\(id)(\(dictName))[\(state)]" + (resolvedFrom.map { "<-\($0)" } ?? "")
            + (origin == .restored ? "^r" : "")
    }
}

/// Stands for `MDict` (a class there too: the second-stage sink captures the
/// object). `lookup` gives nothing while the source is not loaded. A load
/// that failed (`.error` there) leaves the source not loaded for good.
private final class TestSource {
    let id: String
    let preferredTitle: String
    var isLoaded: Bool
    var hasFailed = false
    let entries: [String: TestEntry]
    /// The order in which its World made it. Two harnesses run the same
    /// script on Worlds of their own, so this, not the object, is what
    /// their subscription tables can agree on.
    var serial = 0

    init(id: String, preferredTitle: String, isLoaded: Bool, entries: [String: TestEntry]) {
        self.id = id
        self.preferredTitle = preferredTitle
        self.isLoaded = isLoaded
        self.entries = entries
    }

    func lookup(_ word: String) -> TestEntry? {
        guard isLoaded else { return nil }
        return entries[word]
    }
}

/// Stands for `DictionaryService.shared`: its published collection and
/// `dict(id:)`, and what the container can learn about a source that is not
/// in the collection. A source that is known but not in the collection is
/// absent; it can appear during a round, always as a new object, as an
/// import or a download makes one.
///
/// A source can also fail to load, leave the collection, or be replaced by
/// a new object under the same id. An object that leaves is kept: a sink
/// may still hold it, and a load it started may still finish.
///
/// Records and downloads are not modelled; whatever would make the
/// container expect a source that is not in the collection is folded into
/// `expected`.
private final class World {
    enum Status: Equatable { case loaded, notLoaded, failed, absent }

    /// Each known source as first built: an object that appears is made
    /// from it.
    private let known: [TestSource]
    private(set) var allDictionaries: [TestSource]
    /// Objects that left the collection, oldest first.
    private(set) var departed: [TestSource] = []
    private var made: Int
    /// Whether the library has been read into the collection.
    var listed: Bool
    /// Ids of sources not in the collection that may still join it.
    var expected: Set<String>

    init(sources: [TestSource], absent: Set<String> = [], listed: Bool = true, expected: Set<String> = []) {
        known = sources
        for (serial, source) in sources.enumerated() { source.serial = serial }
        made = sources.count
        allDictionaries = sources.filter { !absent.contains($0.id) }
        self.listed = listed
        self.expected = expected
    }

    func dict(id: String) -> TestSource? {
        allDictionaries.first { $0.id == id }
    }

    func status(of id: String) -> Status {
        guard let source = dict(id: id) else { return .absent }
        if source.isLoaded { return .loaded }
        return source.hasFailed ? .failed : .notLoaded
    }

    /// Ids with an object that left the collection while its load was
    /// still running, sorted.
    var departedStillLoading: [String] {
        Set(departed.filter { !$0.isLoaded && !$0.hasFailed }.map(\.id)).sorted()
    }

    /// A present source that was not loaded becomes loaded.
    func finishLoading(_ id: String) {
        dict(id: id)!.isLoaded = true
    }

    /// An absent source joins the collection as a new object, not loaded.
    func appear(_ id: String) {
        allDictionaries.append(makeObject(id))
    }

    /// The load of a present source that is not loaded ends in an error.
    func fail(_ id: String) {
        let source = dict(id: id)!
        precondition(!source.isLoaded)
        source.hasFailed = true
    }

    /// A present source leaves the collection.
    func remove(_ id: String) {
        let index = allDictionaries.firstIndex { $0.id == id }!
        departed.append(allDictionaries.remove(at: index))
    }

    /// A present source leaves the collection and a new object with the
    /// same id, not loaded, is appended to it.
    func replace(_ id: String) {
        remove(id)
        appear(id)
    }

    /// The oldest object of `id` that left the collection while loading
    /// finishes loading.
    func finishDepartedLoading(_ id: String) {
        departed.first { $0.id == id && !$0.isLoaded && !$0.hasFailed }!.isLoaded = true
    }

    private func makeObject(_ id: String) -> TestSource {
        let template = known.first { $0.id == id }!
        let source = TestSource(
            id: id, preferredTitle: template.preferredTitle, isLoaded: false, entries: template.entries)
        source.serial = made
        made += 1
        return source
    }
}

/// Stands for the `AnyCancellable` the container keeps under a source id
/// (`pendingDictSubscriptions`, `subscribeToDict`). `.stage1` is the
/// subscription to the first non-empty collection (the assignment before
/// the first sink); `.stage2` is the subscription to one source object's
/// load state (the assignment in the "exists, not loaded" branch). It holds
/// that object, as the sink captures it: an object that replaces it under
/// the same id does not reach it, and it still fires when the object it
/// holds finishes loading after leaving the collection.
///
/// With `Fix.watchFollowsCurrent` the two stages give way to one entry,
/// `.watch`, the `DictWatch` there: it holds the object the collection held
/// for the id at the last check (`bound`), or nil before the first check and
/// while the collection holds none. A check (`deliver`) can run at any time,
/// as any change to the collection or to the bound object's load state
/// triggers one. The World never frees an object, so `bound` stays as
/// assigned where the app's weak reference could read nil.
///
/// Two entries are equal when they hold the same stage and objects with the
/// same id and serial, so that the tables of two harnesses with Worlds of
/// their own can be compared.
private enum Stage: Equatable, CustomStringConvertible {
    case stage1
    case stage2(TestSource)
    case watch(TestSource?)

    static func == (lhs: Stage, rhs: Stage) -> Bool {
        switch (lhs, rhs) {
        case (.stage1, .stage1): return true
        case (.stage2(let left), .stage2(let right)): return left.id == right.id && left.serial == right.serial
        case (.watch(let left), .watch(let right)):
            return left?.id == right?.id && left?.serial == right?.serial
        default: return false
        }
    }

    var description: String {
        switch self {
        case .stage1: return "stage1"
        case .stage2(let source): return "stage2(\(source.id)#\(source.serial))"
        case .watch(let source): return "watch(\(source.map { "\($0.id)#\($0.serial)" } ?? "nil"))"
        }
    }

    var isWatch: Bool {
        if case .watch = self { return true }
        return false
    }

    /// Whether the sink can deliver now: the first stage once the
    /// collection is not empty, the second once its object is loaded, a
    /// watch always.
    func canFire(in world: World) -> Bool {
        switch self {
        case .stage1: return !world.allDictionaries.isEmpty
        case .stage2(let source): return source.isLoaded
        case .watch: return true
        }
    }
}

/// A change to the container's rules that a Reference can be built with,
/// on top of the transcription.
private enum Fix: Hashable {
    /// A link to an open page that shows nothing looks it up again while
    /// its source is listed, and a link to an open waiting page arms a
    /// watch.
    case linkRetries
    /// One watch per id replaces the two stages. Each check reads the object
    /// the collection holds now: it fills the pages from a ready object,
    /// keeps them waiting on one still opening (or failed, without
    /// `failedEnds`), keeps them
    /// waiting on none while the collection is empty, and removes them when
    /// the collection holds none otherwise. A check with no page waiting on
    /// the id drops the watch, and a check that ends the wait removes it
    /// before acting.
    case watchFollowsCurrent
    /// A source missing from the collection is expected only while the
    /// library has not been read or while the records still know it
    /// (`World.expected`), not merely while the collection is empty. A link
    /// also looks an open page that shows nothing up again when its source
    /// is missing but expected.
    case absenceJudged
    /// When the source of waiting pages is gone, a page opened in this
    /// session stays, marked not imported, and one restored is removed. A
    /// re-push or a link that moves an open page marks it opened. A link
    /// always looks an open not-imported page up again, and names a page of
    /// a source missing from the collection after an open page of that id.
    case gonePagesStay
    /// A check that finds the source failed marks every waiting page of the
    /// id as failed in place, instead of keeping it waiting.
    case failedEnds

    /// The fixes the app has now; the faithful Reference of the sweep and
    /// the grids is built with them.
    static let landed: Set<Fix> = [.linkRetries, .watchFollowsCurrent, .absenceJudged, .gonePagesStay, .failedEnds]
}

/// Which child the container shows: `activeChild` being nil, `articlesVC`
/// (many pages side by side) or `articleVC` (one page at a time).
private enum Child: Equatable {
    case none
    case regular
    case compact
}

/// A line the container hands to `debugLog`. The description is the app's
/// text with the instance id replaced by a fixed token.
private enum LogLine: Equatable, CustomStringConvertible {
    case removedDragged(id: String)
    case orphan(word: String, dictId: String)
    case dropped(pending: String, resolved: String)
    case loaded(word: String, sourceID: String)
    case wordNotFound(word: String, sourceID: String)
    case traits(shouldUseArticlesVC: Bool, activeChild: String)
    case sync(count: Int, activeChild: String, compactIdx: Int)
    case evicted(Int, capacity: Int)
    case restore(count: Int, currentIndex: Int, isViewLoaded: Bool, activeChild: String)
    case pendingCheck(id: String, action: PendingPageSource.Action)
    case notImported(word: String, dictId: String)
    case loadFailed(word: String, dictId: String)

    var description: String {
        switch self {
        case .removedDragged(let id):
            return "📤 [ID] Removed dragged article: \(id)"
        case .orphan(let word, let dictId):
            return "🗑️ Removing orphaned article: \(word) (dict \(dictId) not imported)"
        case .dropped(let pending, let resolved):
            return "📖 Pending article \(pending) found \(resolved), already shown; dropped"
        case .loaded(let word, let sourceID):
            return "📖 Loaded pending article: \(word) from \(sourceID)"
        case .wordNotFound(let word, let sourceID):
            return "⚠️ Word not found: \(word) in \(sourceID)"
        case .traits(let shouldUseArticlesVC, let activeChild):
            return "📐 [ID] DetailContainer.updateChildForTraits - shouldUseArticlesVC: \(shouldUseArticlesVC), current activeChild: \(activeChild)"
        case .sync(let count, let activeChild, let compactIdx):
            return "🔄 [ID] syncStateToActiveChild: \(count) articles, activeChild=\(activeChild), compactIdx=\(compactIdx)"
        case .evicted(let excess, let capacity):
            return "📦 [ID] Evicted \(excess) oldest articles (capacity: \(capacity))"
        case .restore(let count, let currentIndex, let isViewLoaded, let activeChild):
            return "🔄 [ID] restoreArticles: \(count) articles, currentIndex=\(currentIndex), isViewLoaded=\(isViewLoaded), activeChild=\(activeChild)"
        case .pendingCheck(let id, let action):
            return "⏳ [ID] Pending on \(id): \(action)"
        case .notImported(let word, let dictId):
            return "📭 Dictionary not imported: \(word) in \(dictId)"
        case .loadFailed(let word, let dictId):
            return "⚠️ Dictionary failed to load: \(word) in \(dictId)"
        }
    }
}

/// What a harness did that can be seen from outside the list: child calls,
/// callbacks, log lines and resolver arming, in order. Kept as values and
/// printed only when a comparison fails. Pages are printed with their state,
/// because the regular child is keyed by the whole page.
private enum Event: Equatable, CustomStringConvertible {
    case log(LogLine)
    case printed(String)
    case subscribe(String)
    case armed(String)
    case rearmed(String)
    case subscriptionsRemoveAll
    case subscriptionsRemove(String)
    case regularCreated
    case compactCreated
    case regularConfigure([TestPage], animated: Bool)
    case regularApplyLayout
    case regularScrollTo(TestPage, animated: Bool)
    case regularScrollFirstCell(anchor: String?)
    case compactConfigure([TestPage], index: Int)
    case compactScrollFirstPage(anchor: String?)
    case emptied
    case userActivity(TestPage)
    case history(String)

    var isCreation: Bool { self == .regularCreated || self == .compactCreated }

    var description: String {
        switch self {
        case .log(let line): return "log:\(line)"
        case .printed(let text): return "print:\(text)"
        case .subscribe(let id): return "subscribe(\(id))"
        case .armed(let id): return "armed(\(id))"
        case .rearmed(let id): return "rearmed(\(id))"
        case .subscriptionsRemoveAll: return "subscriptions.removeAll"
        case .subscriptionsRemove(let id): return "subscriptions.remove(\(id))"
        case .regularCreated: return "regular.created"
        case .compactCreated: return "compact.created"
        case .regularConfigure(let pages, let animated): return "regular.configure(\(pages), animated: \(animated))"
        case .regularApplyLayout: return "regular.applyLayout"
        case .regularScrollTo(let page, let animated): return "regular.scrollTo(\(page), animated: \(animated))"
        case .regularScrollFirstCell(let anchor): return "regular.scrollFirstCell(\(anchor ?? "nil"))"
        case .compactConfigure(let pages, let index): return "compact.configure(\(pages), index: \(index))"
        case .compactScrollFirstPage(let anchor): return "compact.scrollFirstPage(\(anchor ?? "nil"))"
        case .emptied: return "emptied"
        case .userActivity(let page): return "userActivity(\(page))"
        case .history(let word): return "history(\(word))"
        }
    }
}

private final class Recorder {
    private(set) var events: [Event] = []

    func record(_ event: Event) { events.append(event) }

    /// The events since the last call, without the two creation events.
    func drain() -> [Event] {
        defer { events.removeAll(keepingCapacity: true) }
        return events.filter { !$0.isCreation }
    }
}

/// Inputs a test sets from outside: what the regular child reports as its
/// visible page.
private final class Scenario {
    var visibleArticleIndex: Int?
}

/// Stands for `ArticlesViewController`.
private final class RegularStub {
    private let recorder: Recorder
    private let scenario: Scenario

    init(recorder: Recorder, scenario: Scenario) {
        self.recorder = recorder
        self.scenario = scenario
    }

    var visibleArticleIndex: Int? { scenario.visibleArticleIndex }

    func configure(articles: [TestPage], animated: Bool) {
        recorder.record(.regularConfigure(articles, animated: animated))
    }

    func applyLayout(animated: Bool) {
        recorder.record(.regularApplyLayout)
    }

    func scrollToArticle(_ article: TestPage, animated: Bool) {
        recorder.record(.regularScrollTo(article, animated: animated))
    }

    func scrollFirstCell(toAnchor fragment: String?) {
        recorder.record(.regularScrollFirstCell(anchor: fragment))
    }
}

/// Stands for `ArticleViewController`, the pager. `configure` keeps the
/// index it is given inside the list, as the pager's `configure` does, and
/// a swipe reports a page only when it changed, as its
/// `syncCurrentPageFromScroll` does.
private final class PagerStub {
    private let recorder: Recorder
    private(set) var articles: [TestPage] = []
    var currentPageIndex = 0

    init(recorder: Recorder) {
        self.recorder = recorder
    }

    func configure(articles: [TestPage], currentIndex: Int) {
        recorder.record(.compactConfigure(articles, index: currentIndex))
        self.articles = articles
        currentPageIndex = max(0, min(currentIndex, articles.count - 1))
    }

    func scrollFirstPage(toAnchor fragment: String?) {
        recorder.record(.compactScrollFirstPage(anchor: fragment))
    }

    /// The page to report to the container after the user swiped to
    /// `page`, or nil when nothing is reported.
    func syncCurrentPageFromScroll(page: Int) -> Int? {
        guard !articles.isEmpty else { return nil }
        let clamped = min(max(0, page), articles.count - 1)
        guard clamped != currentPageIndex else { return nil }
        currentPageIndex = clamped
        return clamped
    }
}

/// What the tests need from a harness, whichever way it keeps its list.
private protocol Container: AnyObject {
    var articles: [TestPage] { get }
    var currentCompactIndex: Int { get }
    var articlesCapacityLimit: Int { get }
    /// Settable so that a test can put a page in the state of one whose
    /// watch is gone.
    var pendingDictSubscriptions: [String: Stage] { get set }
    var isViewLoaded: Bool { get }
    var regularCreated: Bool { get }
    var compactCreated: Bool { get }
    /// The active child, read without creating either child.
    var child: Child { get }
    /// The pager's own page, or nil while the pager does not exist.
    var pagerPage: Int? { get }
    var recorder: Recorder { get }
    var world: World { get }
    var scenario: Scenario { get }

    func viewDidLoad(target: Child)
    func setLimit(_ newLimit: Int)
    func handleArticleMovedToNewScene(articleId: String)
    func fireStage1(_ id: String)
    func fireStage2(_ id: String)
    /// A trigger of the watch under `id` fires: `checkPendingDict`.
    func deliver(_ id: String)
    func stopWatchingDictionaries()
    func loadPendingArticlesIfReady()
    func updateChildForTraits(_ target: Child)
    func pushArticle(_ article: TestPage, animated: Bool)
    func preloadArticle(_ article: TestPage)
    func clearArticles()
    func restoreArticles(_ newArticles: [TestPage], currentIndex: Int)
    func closeArticle(_ article: TestPage)
    func handleEntryLink(word: String, fragment: String?, dictId: String)
    func didChangePage(_ index: Int)
    func userDidSwipe(to page: Int)
    func pagerJumped(to index: Int)
}

/// One statement of the Reference changed, to show that a test notices.
/// Each case names the wrong rule; the faithful rule is in the comment.
private enum Mutation: String, CaseIterable {
    /// a. Faithful: `closeArticle` leaves the index with the regular child.
    case closeShiftsIndexWithRegularChild
    /// b. Faithful: orphan removal only limits the index.
    case orphanRemovalShiftsIndex
    /// c. Faithful: the link path tests `=== articleVC`.
    case linkUsesPushFlag
    /// d. Faithful: preload refuses a page equal in every field.
    case preloadRefusesByID
    /// e. Faithful: `min(current, max(0, count - 1))`.
    case enforceCapacityClampsLikeRestore
    /// f. Faithful: restore does not trim.
    case restoreTrims
    /// g. Faithful: orphan removal returns early when nothing matched.
    case orphanRemovalAlwaysClamps
    /// h. Faithful: arming is decided before the trim.
    case pushArmsOnlySurvivors
    /// i. Faithful: push leaves the index with the regular child.
    case pushResetsIndexWithRegularChild
    /// j. Faithful (`Fix.linkRetries`): a link to an open missing page whose
    /// source is listed looks it up again.
    case linkToOpenMissingPageNotRetried
    /// k. Faithful: lookups by id take the first match.
    case byIDTakesLastMatch
    /// l. Faithful: close finds a page equal in every field.
    case closeFindsByID
    /// m. Faithful: preload needs `count < limit`.
    case preloadIgnoresLimit
    /// n. Faithful: the link insert removes the first same-id page only.
    case linkInsertRemovesEverySameID
    /// o. Faithful: `enforceCapacity` returns early when the list fits.
    case enforceCapacityAlwaysSyncs
    /// p. Faithful: the moved-away path always adjusts the index.
    case movedLeavesIndexWithRegularChild
    /// q. Faithful (`Fix.gonePagesStay`): when the source is gone, a waiting
    /// page opened in this session stays, marked not imported.
    case goneClosesOpenedPages
    /// r. Faithful (`Fix.gonePagesStay`): a re-push or a link that moves an
    /// open page marks it opened.
    case reopenKeepsRestoredOrigin
}

// MARK: - Reference

/// The container's list handling as of commit 2aa53872, statement for
/// statement, with the stand-ins above in place of UIKit, Combine and the
/// lookup service.
///
/// It calls `OpenPageIndex.afterRemoving`, `OpenPageIndex.excess`,
/// `PageRepush.decide` and `PendingPageResolution.resolve` exactly where the
/// app does at that commit (`handleArticleMovedToNewScene`, `closeArticle`,
/// `trimToCapacity`, `pushArticle`, `fillPendingArticles`) and does not
/// inline them. That these agree with the code before the policies existed
/// is shown by OpenPageIndexTests, PageRepushTests and
/// PendingPageResolutionTests.
///
/// It does not call `OpenPageIndex.limited` or `OpenPageIndex.afterTrim`:
/// the clamps in `removeOrphanedArticles`, `enforceCapacity` and
/// `restoreArticles` are the inline expressions they are at that commit.
///
/// Left out, on purpose:
/// - the nil guard and the window-session guard of
///   `handleArticleMovedToNewScene`, and the notification plumbing;
/// - installing the child view and the two log lines of
///   `updateChildForTraits` that print geometry;
/// - Combine itself. A sink is an explicit operation (`fireStage1`,
///   `fireStage2`, and `deliver` for the watch of `Fix.watchFollowsCurrent`),
///   so delivery timing is outside these tests: a value
///   already scheduled when the subscription is dropped, and the gap between
///   the two statements of the first sink. The second-stage entry holds the
///   object its sink captures, so a source that is replaced or leaves the
///   collection after that stage was armed is in the tests;
/// - the lookup service, replaced by `World`;
/// - `animated` values are recorded, not acted on.
///
/// `debugLog` evaluates its message only when `verbose` is true, as the
/// app's does only in a verbose build. Two messages read the lazy children,
/// so which children exist depends on it.
private final class Reference: Container {
    let mutation: Mutation?
    /// The fixes applied on top of the transcription.
    let fixes: Set<Fix>
    let recorder = Recorder()
    let world: World
    let scenario = Scenario()
    let verbose: Bool

    var articles: [TestPage] = []                                               // 21
    var currentCompactIndex: Int = 0                                            // 22
    var articlesCapacityLimit: Int                                              // 45
    var pendingDictSubscriptions: [String: Stage] = [:]                         // 80
    var isViewLoaded = false

    private(set) var regularCreated = false
    private(set) var compactCreated = false

    private lazy var articlesVC: RegularStub = {                                // 101
        regularCreated = true
        recorder.record(.regularCreated)
        return RegularStub(recorder: recorder, scenario: scenario)
    }()

    private lazy var articleVC: PagerStub = {                                   // 108
        compactCreated = true
        recorder.record(.compactCreated)
        return PagerStub(recorder: recorder)
    }()

    private var activeChild: AnyObject?                                         // 114

    init(mutation: Mutation? = nil, fixes: Set<Fix> = [], world: World, limit: Int, verbose: Bool = true) {
        self.mutation = mutation
        self.fixes = fixes
        self.world = world
        self.articlesCapacityLimit = limit
        self.verbose = verbose
    }

    // MARK: Harness plumbing (not transcribed)

    var child: Child {
        guard let activeChild else { return .none }
        return activeChild is RegularStub ? .regular : .compact
    }

    var pagerPage: Int? { compactCreated ? articleVC.currentPageIndex : nil }

    private func debugLog(_ message: @autoclosure () -> LogLine) {
        if verbose { recorder.record(.log(message())) }
    }

    private func onArticlesEmptied() { recorder.record(.emptied) }

    /// A fixture for the per-operation tests: the three stored properties
    /// are assigned and the child is put in place without a sync.
    static func fixture(
        _ pages: [TestPage], current: Int, limit: Int, child: Child,
        mutation: Mutation? = nil, fixes: Set<Fix> = Fix.landed, world: World = World(sources: [])
    ) -> Reference {
        let reference = Reference(mutation: mutation, fixes: fixes, world: world, limit: limit)
        reference.articles = pages
        reference.currentCompactIndex = current
        switch child {
        case .none: break
        case .regular: reference.activeChild = reference.articlesVC
        case .compact: reference.activeChild = reference.articleVC
        }
        _ = reference.recorder.drain()
        return reference
    }

    /// The first sink of `subscribeToDict` delivers the collection.
    func fireStage1(_ id: String) {
        precondition(pendingDictSubscriptions[id] == .stage1 && !world.allDictionaries.isEmpty)
        stage1Sink(id: id, dicts: world.allDictionaries)
    }

    /// The second sink of `subscribeToDict` delivers the loaded state of the
    /// object it captured, whether or not the collection still holds it.
    func fireStage2(_ id: String) {
        guard case .stage2(let dict)? = pendingDictSubscriptions[id], dict.isLoaded else {
            preconditionFailure("fireStage2 needs a second-stage entry whose object is loaded")
        }
        stage2Sink(dict)
    }

    /// A trigger of the watch fires (`Fix.watchFollowsCurrent`).
    func deliver(_ id: String) {
        precondition(pendingDictSubscriptions[id]?.isWatch == true, "deliver needs a watch entry")
        checkPendingDict(id: id)
    }

    /// `stopWatchingDictionaries`, which the transcription does not have:
    /// the table is emptied.
    func stopWatchingDictionaries() {
        pendingDictSubscriptions.removeAll()
        recorder.record(.subscriptionsRemoveAll)
    }

    /// The pager's `syncCurrentPageFromScroll` followed by its delegate
    /// call.
    func userDidSwipe(to page: Int) {
        if let reported = articleVC.syncCurrentPageFromScroll(page: page) {
            didChangePage(reported)
        }
    }

    /// The pager reports a page it does not have. The real pager cannot do
    /// this; it pins that `didChangePage` stores what it is given.
    func pagerJumped(to index: Int) {
        articleVC.currentPageIndex = index
        didChangePage(index)
    }

    // MARK: Lifecycle

    /// The tail of `viewDidLoad`.
    func viewDidLoad(target: Child) {
        isViewLoaded = true
        updateChildForTraits(target)                                            // 158
        loadPendingArticlesIfReady()                                            // 166
    }

    /// The tail of the limit observer in `subscribeToArticlesCapacityChanges`.
    func setLimit(_ newLimit: Int) {                                            // 277
        guard newLimit != self.articlesCapacityLimit else { return }            // 278
        self.articlesCapacityLimit = newLimit                                   // 279
        self.enforceCapacity()                                                  // 280
    }

    func handleArticleMovedToNewScene(articleId: String) {                      // 340
        let found: Int?
        if mutation == .byIDTakesLastMatch {
            found = articles.lastIndex(where: { $0.id == articleId })
        } else {
            found = articles.firstIndex(where: { $0.id == articleId })          // 352
        }
        if let index = found {
            articles.remove(at: index)                                          // 353
            debugLog(.removedDragged(id: articleId))                            // 354

            if mutation == .movedLeavesIndexWithRegularChild, activeChild === articlesVC {
                // Left as it is.
            } else {
                currentCompactIndex = OpenPageIndex.afterRemoving(              // 357
                    at: index, current: currentCompactIndex, remainingCount: articles.count)
            }

            syncStateToActiveChild()                                            // 360

            if articles.isEmpty {                                               // 362
                onArticlesEmptied()                                             // 363
            }
        }
    }

    // MARK: Pending Article Subscriptions

    private func subscribeToDict(id: String) {                                  // 374
        recorder.record(.subscribe(id))
        guard pendingDictSubscriptions[id] == nil else { return }               // 376

        if fixes.contains(.watchFollowsCurrent) {
            pendingDictSubscriptions[id] = .watch(nil)
        } else {
            pendingDictSubscriptions[id] = .stage1                              // 379
        }
        recorder.record(.armed(id))
    }

    /// `Fix.watchFollowsCurrent`: a check of the watch under `id`.
    private func checkPendingDict(id: String) {
        guard case .watch(let bound)? = pendingDictSubscriptions[id] else { return }
        let waits = articles.contains { article in
            if article.dictId == id, case .pending = article.contentState { return true }
            return false
        }
        guard waits else {
            pendingDictSubscriptions.removeValue(forKey: id)
            recorder.record(.subscriptionsRemove(id))
            return
        }
        let dict = world.dict(id: id)
        if dict == nil || dict !== bound {
            pendingDictSubscriptions[id] = .watch(dict)
            recorder.record(.rearmed(id))
        }
        let readiness: PendingPageSource.Readiness? = dict.map { source in
            if source.isLoaded { return .ready }
            return source.hasFailed && fixes.contains(.failedEnds) ? .failed : .opening
        }
        let action = PendingPageSource.decide(
            source: readiness, expected: dict == nil && isDictExpected(id: id))
        debugLog(.pendingCheck(id: id, action: action))
        guard action != .keepWaiting else { return }
        pendingDictSubscriptions.removeValue(forKey: id)
        recorder.record(.subscriptionsRemove(id))
        switch action {
        case .resolve: handleDictLoaded(dict!)
        case .giveUp: markLoadFailed(dictId: id)
        case .sourceGone:
            if fixes.contains(.gonePagesStay), mutation != .goneClosesOpenedPages {
                endWaitForGoneDict(dictId: id)
            } else {
                removeOrphanedArticles(dictId: id)
            }
        case .keepWaiting: break
        }
    }

    /// `Fix.gonePagesStay`: the waiting pages of `dictId` opened in this
    /// session are marked not imported in place; the restored ones are
    /// removed.
    private func endWaitForGoneDict(dictId: String) {
        var marked = false
        for index in articles.indices {
            let article = articles[index]
            guard article.dictId == dictId, case .pending = article.contentState,
                  article.origin == .opened else { continue }
            articles[index].contentState = .unavailable
            debugLog(.notImported(word: article.word, dictId: dictId))
            marked = true
        }
        if marked { syncStateToActiveChild() }
        removeOrphanedArticles(dictId: dictId)
    }

    /// `Fix.failedEnds`: every waiting page of `dictId` is marked failed in
    /// place.
    private func markLoadFailed(dictId: String) {
        var changed = false
        for index in articles.indices {
            let article = articles[index]
            guard article.dictId == dictId, case .pending = article.contentState else { continue }
            articles[index].contentState = .failed
            debugLog(.loadFailed(word: article.word, dictId: dictId))
            changed = true
        }
        if changed { syncStateToActiveChild() }
    }

    /// `Fix.gonePagesStay`: the front page, asked for again under `id`, counts
    /// as opened from now on.
    private func markOpened(id: String) {
        guard fixes.contains(.gonePagesStay), mutation != .reopenKeepsRestoredOrigin else { return }
        guard let front = articles.first, front.id == id, front.origin == .restored else { return }
        articles[0].origin = .opened
    }

    /// Whether a source missing from the collection may still join it.
    private func isDictExpected(id: String) -> Bool {
        if fixes.contains(.absenceJudged) {
            return !world.listed || world.expected.contains(id)
        }
        return world.allDictionaries.isEmpty
    }

    /// The body of the first sink (382-404).
    private func stage1Sink(id: String, dicts: [TestSource]) {
        self.pendingDictSubscriptions.removeValue(forKey: id)                   // 384
        recorder.record(.subscriptionsRemove(id))

        guard let dict = dicts.first(where: { $0.id == id }) else {             // 386
            self.removeOrphanedArticles(dictId: id)                             // 388
            return                                                              // 389
        }

        if dict.isLoaded {                                                      // 393
            self.handleDictLoaded(dict)                                         // 394
        } else {
            self.pendingDictSubscriptions[id] = .stage2(dict)                   // 396
            recorder.record(.rearmed(id))
        }
    }

    /// The body of the second sink (400-402).
    private func stage2Sink(_ dict: TestSource) {
        self.handleDictLoaded(dict)                                             // 401
    }

    func removeOrphanedArticles(dictId: String) {                               // 408
        var indicesToRemove: [Int] = []                                         // 409
        for (index, article) in articles.enumerated() {                         // 410
            if article.dictId == dictId, case .pending = article.contentState { // 411
                indicesToRemove.append(index)                                   // 412
            }
        }
        if mutation == .orphanRemovalAlwaysClamps {
            // No early return.
        } else {
            guard !indicesToRemove.isEmpty else { return }                      // 415
        }

        for index in indicesToRemove.reversed() {                               // 417
            debugLog(.orphan(word: articles[index].word, dictId: dictId))       // 418
            articles.remove(at: index)                                          // 419
        }

        if mutation == .orphanRemovalShiftsIndex {
            let inFront = indicesToRemove.filter { $0 < currentCompactIndex }.count
            currentCompactIndex = articles.isEmpty ? 0 : min(currentCompactIndex - inFront, articles.count - 1)
        } else {
            currentCompactIndex = articles.isEmpty ? 0 : min(currentCompactIndex, articles.count - 1) // 423
        }

        syncStateToActiveChild()                                                // 425

        if articles.isEmpty {                                                   // 427
            onArticlesEmptied()                                                 // 428
        }
    }

    private func handleDictLoaded(_ dict: TestSource) {                         // 433
        if fillPendingArticles(from: { $0.dictId == dict.id ? dict : nil }) {   // 434
            syncStateToActiveChild()                                            // 435
        }

        // With the watch, the check has removed the entry already.
        guard !fixes.contains(.watchFollowsCurrent) else { return }
        pendingDictSubscriptions.removeValue(forKey: dict.id)                   // 439
        recorder.record(.subscriptionsRemove(dict.id))
    }

    func loadPendingArticlesIfReady() {                                         // 444
        let loaded = fillPendingArticles(from: { article in                     // 445
            guard let dict = world.dict(id: article.dictId),                    // 446
                  dict.isLoaded else { return nil }                             // 447
            return dict                                                         // 448
        })
        if loaded {                                                             // 450
            syncStateToActiveChild()                                            // 451
        }
    }

    private func fillPendingArticles(from dictionary: (TestPage) -> TestSource?) -> Bool { // 461
        var sourceID = ""                                                       // 464
        let result = PendingPageResolution.resolve(                             // 465
            articles,                                                           // 466
            currentIndex: currentCompactIndex,                                  // 467
            id: { $0.id },                                                      // 468
            isPending: { article in                                             // 469
                if case .pending = article.contentState { return true }         // 470
                return false                                                    // 471
            },
            resolve: { article in                                               // 473
                guard let dict = dictionary(article) else { return nil }        // 474
                sourceID = dict.id                                              // 475
                if let entry = dict.lookup(article.word) {                      // 476
                    return .found(article.filled(with: entry))                  // 477
                }
                var missing = article                                           // 479
                missing.contentState = .notFound                                // 480
                return .missing(missing)                                        // 481
            },
            onStep: { step in                                                   // 483
                switch step {                                                   // 484
                case .dropped(_, let pending, let resolved):                    // 485
                    debugLog(.dropped(pending: pending.word, resolved: resolved.word)) // 486
                case .filled(_, let pending, _):                                // 487
                    debugLog(.loaded(word: pending.word, sourceID: sourceID))   // 488
                case .markedMissing(_, let pending):                            // 489
                    debugLog(.wordNotFound(word: pending.word, sourceID: sourceID)) // 490
                }
            }
        )
        if result.didChange {                                                   // 494
            articles = result.pages                                             // 495
            currentCompactIndex = result.currentIndex                           // 496
        }
        return result.didChange                                                 // 498
    }

    // MARK: Child Management

    /// `traits` is reduced to the child it asks for.
    func updateChildForTraits(_ target: Child) {                                // 503
        let shouldUseArticlesVC = target == .regular                            // 504
        let targetChild: AnyObject = shouldUseArticlesVC ? articlesVC : articleVC // 505

        debugLog(.traits(                                                       // 507
            shouldUseArticlesVC: shouldUseArticlesVC,
            activeChild: activeChild == nil ? "nil" : (activeChild === articlesVC ? "articlesVC" : "articleVC")))

        guard targetChild !== activeChild else {                                // 510
            recorder.record(.printed("[ID] 🔄 → Already correct child, skipping")) // 511
            return                                                              // 512
        }

        if activeChild === articleVC {                                          // 516
            currentCompactIndex = articleVC.currentPageIndex                    // 518
        } else if activeChild === articlesVC {                                  // 519
            currentCompactIndex = articlesVC.visibleArticleIndex ?? 0           // 521
        }

        activeChild = targetChild                                               // 543

        syncStateToActiveChild()                                                // 547
    }

    private func syncStateToActiveChild() {                                     // 550
        let childName = activeChild === articlesVC ? "articlesVC" : activeChild === articleVC ? "articleVC" : "nil" // 551
        debugLog(.sync(count: articles.count, activeChild: childName, compactIdx: currentCompactIndex)) // 552
        if activeChild === articlesVC {                                         // 553
            articlesVC.configure(articles: articles, animated: false)           // 554
            articlesVC.applyLayout(animated: false)                             // 555
        } else {
            articleVC.configure(articles: articles, currentIndex: currentCompactIndex) // 557
        }
    }

    // MARK: Articles Capacity

    private func trimToCapacity() {                                             // 703
        let excess = OpenPageIndex.excess(count: articles.count, limit: articlesCapacityLimit) // 704
        guard excess > 0 else { return }                                        // 705
        articles.removeLast(excess)                                             // 706
        debugLog(.evicted(excess, capacity: articlesCapacityLimit))             // 707
    }

    func enforceCapacity() {                                                    // 712
        if mutation == .enforceCapacityAlwaysSyncs {
            // No early return.
        } else {
            guard articles.count > articlesCapacityLimit else { return }        // 713
        }
        trimToCapacity()                                                        // 714
        if mutation == .enforceCapacityClampsLikeRestore {
            currentCompactIndex = articles.isEmpty ? 0 : min(currentCompactIndex, articles.count - 1)
        } else {
            currentCompactIndex = min(currentCompactIndex, max(0, articles.count - 1)) // 715
        }
        syncStateToActiveChild()                                                // 716
        if articles.isEmpty {                                                   // 717
            onArticlesEmptied()                                                 // 718
        }
    }

    // MARK: Public API

    func pushArticle(_ article: TestPage, animated: Bool) {                     // 724
        var shown = article                                                     // 727
        let found: Int?
        if mutation == .byIDTakesLastMatch {
            found = articles.lastIndex(where: { $0.id == article.id })
        } else {
            found = articles.firstIndex(where: { $0.id == article.id })         // 729
        }
        if let existingIndex = found {
            let existing = articles.remove(at: existingIndex)                   // 730
            let decision = PageRepush.decide(                                   // 731
                open: Self.repushPhase(of: existing.contentState),              // 732
                new: Self.repushPhase(of: article.contentState))                // 733
            if decision.choice == .keepOpen {                                   // 734
                shown = existing                                                // 735
            }
            articles.insert(shown, at: 0)                                       // 737
            if decision.needsResolver {                                         // 740
                if mutation == .pushArmsOnlySurvivors, articlesCapacityLimit <= 0 {
                    // The page is about to be trimmed: not armed.
                } else {
                    subscribeToDict(id: shown.dictId)                           // 741
                }
            }
        } else {
            articles.insert(article, at: 0)                                     // 744
            if case .pending = article.contentState {                           // 746
                if mutation == .pushArmsOnlySurvivors, articlesCapacityLimit <= 0 {
                    // The page is about to be trimmed: not armed.
                } else {
                    subscribeToDict(id: article.dictId)                         // 747
                }
            }
        }

        trimToCapacity()                                                        // 752
        markOpened(id: shown.id)

        if activeChild === articlesVC {                                         // 755
            if mutation == .pushResetsIndexWithRegularChild {
                currentCompactIndex = 0
            }
            articlesVC.configure(articles: articles, animated: animated)        // 756
            articlesVC.scrollToArticle(shown, animated: animated)               // 757
        } else {
            currentCompactIndex = 0                                             // 759
            articleVC.configure(articles: articles, currentIndex: 0)            // 760
        }

        recorder.record(.userActivity(shown))                                   // 764
    }

    private static func repushPhase(of state: ContentState) -> PageRepush.Phase { // 767
        if case .pending = state { return .waiting }                            // 768
        if case .notFound = state { return .missing }                           // 769
        if case .unavailable = state { return .missing }
        if case .failed = state { return .missing }
        return .shown                                                           // 770
    }

    func preloadArticle(_ article: TestPage) {                                  // 773
        if mutation == .preloadRefusesByID {
            guard !articles.contains(where: { $0.id == article.id }),
                  articles.count < articlesCapacityLimit else { return }
        } else if mutation == .preloadIgnoresLimit {
            guard !articles.contains(article) else { return }
        } else {
            guard !articles.contains(article),                                  // 774
                  articles.count < articlesCapacityLimit else { return }        // 775
        }
        articles.append(article)                                                // 776

        if case .pending = article.contentState {                               // 779
            subscribeToDict(id: article.dictId)                                 // 780
        }
    }

    func clearArticles() {                                                      // 786
        articles = []                                                           // 787
        currentCompactIndex = 0                                                 // 788
        pendingDictSubscriptions.removeAll()                                    // 789
        recorder.record(.subscriptionsRemoveAll)
        if isViewLoaded {                                                       // 790
            syncStateToActiveChild()                                            // 791
        }
    }

    func restoreArticles(_ newArticles: [TestPage], currentIndex: Int) {        // 799
        debugLog(.restore(                                                      // 800
            count: newArticles.count, currentIndex: currentIndex, isViewLoaded: isViewLoaded,
            activeChild: activeChild === articlesVC ? "articlesVC" : activeChild === articleVC ? "articleVC" : "nil"))

        pendingDictSubscriptions.removeAll()                                    // 803
        recorder.record(.subscriptionsRemoveAll)

        articles = newArticles                                                  // 805
        currentCompactIndex = newArticles.isEmpty ? 0 : min(currentIndex, newArticles.count - 1) // 806
        if mutation == .restoreTrims {
            trimToCapacity()
        }

        for article in articles {                                               // 810
            if case .pending = article.contentState {                           // 811
                subscribeToDict(id: article.dictId)                             // 812
            }
        }

        if isViewLoaded {                                                       // 816
            loadPendingArticlesIfReady()                                        // 817
            syncStateToActiveChild()                                            // 818
        }
    }

    func closeArticle(_ article: TestPage) {                                    // 822
        let found: Int?
        if mutation == .closeFindsByID {
            found = articles.firstIndex(where: { $0.id == article.id })
        } else {
            found = articles.firstIndex(of: article)                            // 823
        }
        guard let index = found else { return }
        articles.remove(at: index)                                              // 824

        if activeChild === articlesVC {                                         // 826
            if mutation == .closeShiftsIndexWithRegularChild {
                currentCompactIndex = OpenPageIndex.afterRemoving(
                    at: index, current: currentCompactIndex, remainingCount: articles.count)
            }
            articlesVC.configure(articles: articles, animated: true)            // 827
        } else {
            currentCompactIndex = OpenPageIndex.afterRemoving(                  // 830
                at: index, current: currentCompactIndex, remainingCount: articles.count)
            articleVC.configure(articles: articles, currentIndex: currentCompactIndex) // 832
        }

        if articles.isEmpty {                                                   // 835
            onArticlesEmptied()                                                 // 836
        }
    }

    // MARK: Delegate calls

    func handleEntryLink(word: String, fragment: String?, dictId: String) {     // 1151
        var shownWord = word                                                    // 1154
        let wantedID = "\(dictId):\(word)"
        let found: Int?
        if mutation == .byIDTakesLastMatch {
            found = articles.lastIndex(where: { $0.id == wantedID })
        } else {
            found = articles.firstIndex(where: { $0.id == wantedID })           // 1156
        }
        let retries = fixes.contains(.linkRetries)
            && found.map { linkRetries(articles[$0], dictId: dictId) } ?? false
        // Armed after the trim, which logs its eviction first.
        var armsMovedPage = false
        var moved = false
        if let existingIndex = found, !retries {
            let article = articles.remove(at: existingIndex)                    // 1158
            articles.insert(article, at: 0)                                     // 1159
            moved = true
            if fixes.contains(.linkRetries), case .pending = article.contentState {
                armsMovedPage = true
            }
        } else {
            let dict = world.dict(id: dictId)                                   // 1166
            let dictName: String
            if fixes.contains(.gonePagesStay) {
                dictName = dict?.preferredTitle
                    ?? articles.first(where: { $0.dictId == dictId })?.dictName
                    ?? dictId
            } else {
                dictName = dict?.preferredTitle ?? dictId                       // 1167
            }

            var article = TestPage.pending(word: word, dictId: dictId, dictName: dictName) // 1169
            if let dict = dict, let entry = dict.lookup(word) {                 // 1170
                article = article.filled(with: entry)                           // 1171
            } else {
                subscribeToDict(id: dictId)                                     // 1174
            }
            shownWord = article.word                                            // 1176
            // A retry that a fallback renamed leaves no page under the word's id.
            if retries, article.id != wantedID {
                let stale: Int?
                if mutation == .byIDTakesLastMatch {
                    stale = articles.lastIndex(where: { $0.id == wantedID })
                } else {
                    stale = articles.firstIndex(where: { $0.id == wantedID })
                }
                if let staleIndex = stale {
                    articles.remove(at: staleIndex)
                    currentCompactIndex = OpenPageIndex.afterRemoving(
                        at: staleIndex, current: currentCompactIndex, remainingCount: articles.count)
                }
            }
            if mutation == .linkInsertRemovesEverySameID {
                articles.removeAll(where: { $0.id == article.id })
            } else if mutation == .byIDTakesLastMatch {
                if let existingIndex = articles.lastIndex(where: { $0.id == article.id }) {
                    articles.remove(at: existingIndex)
                }
            } else {
                if let existingIndex = articles.firstIndex(where: { $0.id == article.id }) { // 1177
                    articles.remove(at: existingIndex)                          // 1179
                }
            }
            articles.insert(article, at: 0)                                     // 1181
        }

        trimToCapacity()                                                        // 1185
        if moved { markOpened(id: wantedID) }
        if armsMovedPage {
            subscribeToDict(id: dictId)
        }

        let showsOnePage: Bool
        if mutation == .linkUsesPushFlag {
            showsOnePage = activeChild !== articlesVC
        } else {
            showsOnePage = activeChild === articleVC                            // 1187
        }
        if showsOnePage {
            currentCompactIndex = 0                                             // 1188
            articleVC.configure(articles: articles, currentIndex: 0)            // 1189
            articleVC.scrollFirstPage(toAnchor: fragment)                       // 1190
        } else {
            articlesVC.configure(articles: articles, animated: true)            // 1192
            articlesVC.scrollToArticle(articles.first!, animated: true)         // 1193
            articlesVC.scrollFirstCell(toAnchor: fragment)                      // 1194
        }

        recorder.record(.history(shownWord))                                    // 1199
    }

    /// `Fix.linkRetries`: an open page is looked up again when a newcomer
    /// that waits would replace it and its source is listed, or, with
    /// `Fix.absenceJudged`, missing but expected. With `Fix.gonePagesStay` a
    /// not-imported page is always looked up again.
    private func linkRetries(_ open: TestPage, dictId: String) -> Bool {
        let phase = Self.repushPhase(of: open.contentState)
        guard PageRepush.decide(open: phase, new: .waiting).choice == .takeNew else { return false }
        if fixes.contains(.gonePagesStay), open.contentState == .unavailable { return true }
        if mutation == .linkToOpenMissingPageNotRetried { return false }
        if world.dict(id: dictId) != nil { return true }
        return fixes.contains(.absenceJudged) && isDictExpected(id: dictId)
    }

    func didChangePage(_ index: Int) {                                          // 1219
        currentCompactIndex = index                                             // 1220
        if index < articles.count {                                             // 1221
            recorder.record(.userActivity(articles[index]))                     // 1222
        }
    }
}

// MARK: - Rewired

/// The same container with its list kept in `OpenPages`. The bodies are the
/// ones the app's functions take when they are wired to the framework type,
/// apart from the stand-in types; the other functions are the app's bodies
/// with every fix applied, without the Reference's fix switches.
///
/// Rule for later edits: a change to the wired app functions updates this
/// type in the same commit.
private final class Rewired: Container {
    let recorder = Recorder()
    let world: World
    let scenario = Scenario()
    let verbose: Bool

    private var openPages: OpenPages<TestPage>
    var articles: [TestPage] { openPages.pages }
    var currentCompactIndex: Int {
        get { openPages.currentIndex }
        set { openPages.currentIndex = newValue }
    }
    var articlesCapacityLimit: Int {
        get { openPages.limit }
        set { openPages.limit = newValue }
    }
    var pendingDictSubscriptions: [String: Stage] = [:]
    var isViewLoaded = false

    private(set) var regularCreated = false
    private(set) var compactCreated = false

    private lazy var articlesVC: RegularStub = {
        regularCreated = true
        recorder.record(.regularCreated)
        return RegularStub(recorder: recorder, scenario: scenario)
    }()

    private lazy var articleVC: PagerStub = {
        compactCreated = true
        recorder.record(.compactCreated)
        return PagerStub(recorder: recorder)
    }()

    private var activeChild: AnyObject?

    init(world: World, limit: Int, verbose: Bool = true) {
        self.world = world
        self.openPages = OpenPages<TestPage>(limit: limit)
        self.verbose = verbose
    }

    // MARK: Harness plumbing

    var child: Child {
        guard let activeChild else { return .none }
        return activeChild is RegularStub ? .regular : .compact
    }

    var pagerPage: Int? { compactCreated ? articleVC.currentPageIndex : nil }

    private func debugLog(_ message: @autoclosure () -> LogLine) {
        if verbose { recorder.record(.log(message())) }
    }

    private func onArticlesEmptied() { recorder.record(.emptied) }

    func fireStage1(_ id: String) {
        preconditionFailure("Rewired keeps one watch per id, not stages")
    }

    func fireStage2(_ id: String) {
        preconditionFailure("Rewired keeps one watch per id, not stages")
    }

    func deliver(_ id: String) {
        precondition(pendingDictSubscriptions[id]?.isWatch == true, "deliver needs a watch entry")
        checkPendingDict(id: id)
    }

    func userDidSwipe(to page: Int) {
        if let reported = articleVC.syncCurrentPageFromScroll(page: page) {
            didChangePage(reported)
        }
    }

    func pagerJumped(to index: Int) {
        articleVC.currentPageIndex = index
        didChangePage(index)
    }

    // MARK: Helpers

    private nonisolated static func isPending(_ article: TestPage) -> Bool {
        if case .pending = article.contentState { return true }
        return false
    }

    private func logEviction(_ evicted: Int) {
        guard evicted > 0 else { return }
        debugLog(.evicted(evicted, capacity: articlesCapacityLimit))
    }

    // MARK: Lifecycle

    func viewDidLoad(target: Child) {
        isViewLoaded = true
        updateChildForTraits(target)
        loadPendingArticlesIfReady()
    }

    func setLimit(_ newLimit: Int) {
        guard newLimit != self.articlesCapacityLimit else { return }
        self.articlesCapacityLimit = newLimit
        self.enforceCapacity()
    }

    func handleArticleMovedToNewScene(articleId: String) {
        if openPages.removePage(withID: articleId, id: { $0.id }) != nil {
            debugLog(.removedDragged(id: articleId))
            syncStateToActiveChild()
            if articles.isEmpty { onArticlesEmptied() }
        }
    }

    // MARK: Pending Article Subscriptions

    private func subscribeToDict(id: String) {
        recorder.record(.subscribe(id))
        guard pendingDictSubscriptions[id] == nil else { return }
        pendingDictSubscriptions[id] = .watch(nil)
        recorder.record(.armed(id))
    }

    private func checkPendingDict(id: String) {
        guard case .watch(let bound)? = pendingDictSubscriptions[id] else { return }
        guard articles.contains(where: { $0.dictId == id && Self.isPending($0) }) else {
            pendingDictSubscriptions.removeValue(forKey: id)
            recorder.record(.subscriptionsRemove(id))
            return
        }
        let dict = world.dict(id: id)
        if dict == nil || dict !== bound {
            pendingDictSubscriptions[id] = .watch(dict)
            recorder.record(.rearmed(id))
        }
        let action = PendingPageSource.decide(
            source: dict.map { Self.readiness(of: $0) },
            expected: dict == nil && isDictExpected(id: id))
        debugLog(.pendingCheck(id: id, action: action))
        guard action != .keepWaiting else { return }
        pendingDictSubscriptions.removeValue(forKey: id)
        recorder.record(.subscriptionsRemove(id))
        switch action {
        case .resolve:
            if let dict { handleDictLoaded(dict) }
        case .giveUp:
            markLoadFailed(dictId: id)
        case .sourceGone:
            endWaitForGoneDict(dictId: id)
        case .keepWaiting:
            break
        }
    }

    private func markLoadFailed(dictId: String) {
        let changed = openPages.resolvePending(
            id: { $0.id },
            isPending: { Self.isPending($0) },
            resolve: { article in
                guard article.dictId == dictId else { return nil }
                var failed = article
                failed.contentState = .failed
                return .missing(failed)
            },
            onStep: { step in
                if case .markedMissing(_, let pending) = step {
                    debugLog(.loadFailed(word: pending.word, dictId: dictId))
                }
            })
        if changed { syncStateToActiveChild() }
    }

    private func endWaitForGoneDict(dictId: String) {
        let marked = openPages.resolvePending(
            id: { $0.id },
            isPending: { Self.isPending($0) },
            resolve: { article in
                guard article.dictId == dictId, article.origin == .opened else { return nil }
                var gone = article
                gone.contentState = .unavailable
                return .missing(gone)
            },
            onStep: { step in
                if case .markedMissing(_, let pending) = step {
                    debugLog(.notImported(word: pending.word, dictId: dictId))
                }
            })
        if marked { syncStateToActiveChild() }
        // What still waits on `dictId` was restored.
        removeOrphanedArticles(dictId: dictId)
    }

    private nonisolated static func readiness(of source: TestSource) -> PendingPageSource.Readiness {
        if source.isLoaded { return .ready }
        return source.hasFailed ? .failed : .opening
    }

    private func isDictExpected(id: String) -> Bool {
        !world.listed || world.expected.contains(id)
    }

    func stopWatchingDictionaries() {
        pendingDictSubscriptions.removeAll()
        recorder.record(.subscriptionsRemoveAll)
    }

    private func removeOrphanedArticles(dictId: String) {
        let removed = openPages.removePages { $0.dictId == dictId && Self.isPending($0) }
        guard !removed.isEmpty else { return }
        for article in removed.reversed() {
            debugLog(.orphan(word: article.word, dictId: dictId))
        }
        syncStateToActiveChild()
        if articles.isEmpty { onArticlesEmptied() }
    }

    private func handleDictLoaded(_ dict: TestSource) {
        if fillPendingArticles(from: { $0.dictId == dict.id ? dict : nil }) {
            syncStateToActiveChild()
        }
    }

    func loadPendingArticlesIfReady() {
        let loaded = fillPendingArticles(from: { article in
            guard let dict = world.dict(id: article.dictId),
                  dict.isLoaded else { return nil }
            return dict
        })
        if loaded {
            syncStateToActiveChild()
        }
    }

    private func fillPendingArticles(from dictionary: (TestPage) -> TestSource?) -> Bool {
        var sourceID = ""
        // The closures run while `openPages` is being changed: they must not
        // read `articles`, `currentCompactIndex` or `openPages`.
        return openPages.resolvePending(
            id: { $0.id },
            isPending: { Self.isPending($0) },
            resolve: { article in
                guard let dict = dictionary(article) else { return nil }
                sourceID = dict.id
                if let entry = dict.lookup(article.word) {
                    return .found(article.filled(with: entry))
                }
                var missing = article
                missing.contentState = .notFound
                return .missing(missing)
            },
            onStep: { step in
                switch step {
                case .dropped(_, let pending, let resolved):
                    debugLog(.dropped(pending: pending.word, resolved: resolved.word))
                case .filled(_, let pending, _):
                    debugLog(.loaded(word: pending.word, sourceID: sourceID))
                case .markedMissing(_, let pending):
                    debugLog(.wordNotFound(word: pending.word, sourceID: sourceID))
                }
            })
    }

    // MARK: Child Management

    func updateChildForTraits(_ target: Child) {
        let shouldUseArticlesVC = target == .regular
        let targetChild: AnyObject = shouldUseArticlesVC ? articlesVC : articleVC

        debugLog(.traits(
            shouldUseArticlesVC: shouldUseArticlesVC,
            activeChild: activeChild == nil ? "nil" : (activeChild === articlesVC ? "articlesVC" : "articleVC")))

        guard targetChild !== activeChild else {
            recorder.record(.printed("[ID] 🔄 → Already correct child, skipping"))
            return
        }

        if activeChild === articleVC {
            currentCompactIndex = articleVC.currentPageIndex
        } else if activeChild === articlesVC {
            currentCompactIndex = articlesVC.visibleArticleIndex ?? 0
        }

        activeChild = targetChild

        syncStateToActiveChild()
    }

    private func syncStateToActiveChild() {
        let childName = activeChild === articlesVC ? "articlesVC" : activeChild === articleVC ? "articleVC" : "nil"
        debugLog(.sync(count: articles.count, activeChild: childName, compactIdx: currentCompactIndex))
        if activeChild === articlesVC {
            articlesVC.configure(articles: articles, animated: false)
            articlesVC.applyLayout(animated: false)
        } else {
            articleVC.configure(articles: articles, currentIndex: currentCompactIndex)
        }
    }

    // MARK: Articles Capacity

    private func enforceCapacity() {
        let evicted = openPages.enforceLimit()
        guard evicted > 0 else { return }
        logEviction(evicted)
        syncStateToActiveChild()
        if articles.isEmpty { onArticlesEmptied() }
    }

    // MARK: Public API

    func pushArticle(_ article: TestPage, animated: Bool) {
        let pushed = openPages.push(
            article,
            id: { $0.id },
            phase: { Self.repushPhase(of: $0.contentState) },
            resetsCurrent: activeChild !== articlesVC)
        // The article that ends up in the list: the incoming one, or the
        // one already shown under the same id when that one knows more.
        let shown = pushed.shown
        markOpened(id: shown.id)
        // A pending article must always have its source watched,
        // or nothing would ever fill it.
        if pushed.needsResolver { subscribeToDict(id: shown.dictId) }
        logEviction(pushed.evicted)

        if activeChild === articlesVC {
            articlesVC.configure(articles: articles, animated: animated)
            articlesVC.scrollToArticle(shown, animated: animated)
        } else {
            articleVC.configure(articles: articles, currentIndex: 0)
        }
        recorder.record(.userActivity(shown))
    }

    private func markOpened(id: String) {
        guard let front = articles.first, front.id == id, front.origin == .restored else { return }
        var opened = front
        opened.origin = .opened
        _ = openPages.insertAtFront(opened, id: { $0.id }, resetsCurrent: false)
    }

    private nonisolated static func repushPhase(of state: ContentState) -> PageRepush.Phase {
        switch state {
        case .pending: return .waiting
        case .loaded: return .shown
        case .notFound, .unavailable, .failed: return .missing
        }
    }

    func preloadArticle(_ article: TestPage) {
        guard openPages.preload(article) else { return }
        if case .pending = article.contentState { subscribeToDict(id: article.dictId) }
    }

    func clearArticles() {
        openPages.clear()
        pendingDictSubscriptions.removeAll()
        recorder.record(.subscriptionsRemoveAll)
        if isViewLoaded {
            syncStateToActiveChild()
        }
    }

    func restoreArticles(_ newArticles: [TestPage], currentIndex: Int) {
        debugLog(.restore(
            count: newArticles.count, currentIndex: currentIndex, isViewLoaded: isViewLoaded,
            activeChild: activeChild === articlesVC ? "articlesVC" : activeChild === articleVC ? "articleVC" : "nil"))

        pendingDictSubscriptions.removeAll()
        recorder.record(.subscriptionsRemoveAll)

        openPages.restore(newArticles, currentIndex: currentIndex)

        for article in articles {
            if case .pending = article.contentState {
                subscribeToDict(id: article.dictId)
            }
        }

        if isViewLoaded {
            loadPendingArticlesIfReady()
            syncStateToActiveChild()
        }
    }

    func closeArticle(_ article: TestPage) {
        guard openPages.close(article, tracksCurrent: activeChild !== articlesVC) != nil else { return }

        if activeChild === articlesVC {
            articlesVC.configure(articles: articles, animated: true)
        } else {
            articleVC.configure(articles: articles, currentIndex: currentCompactIndex)
        }
        if articles.isEmpty { onArticlesEmptied() }
    }

    // MARK: Delegate calls

    func handleEntryLink(word: String, fragment: String?, dictId: String) {
        var shownWord = word
        let resetsCurrent = activeChild === articleVC
        let wantedID = "\(dictId):\(word)"
        // The page bringToFront would move (first match).
        let open = articles.first { $0.id == wantedID }
        let retries = open.map { linkRetries($0, dictId: dictId) } ?? false
        if let open, !retries,
           let evicted = openPages.bringToFront(withID: wantedID, id: { $0.id }, resetsCurrent: resetsCurrent) {
            logEviction(evicted)
            markOpened(id: wantedID)
            // A waiting page must have its source watched; harmless when it is.
            if Self.isPending(open) { subscribeToDict(id: dictId) }
        } else {
            let dict = world.dict(id: dictId)
            // A source missing from the collection has no title here; an open
            // page of it still carries its name.
            let dictName = dict?.preferredTitle
                ?? articles.first(where: { $0.dictId == dictId })?.dictName
                ?? dictId

            var article = TestPage.pending(word: word, dictId: dictId, dictName: dictName)
            if let dict = dict, let entry = dict.lookup(word) {
                article = article.filled(with: entry)
            } else {
                subscribeToDict(id: dictId)
            }
            shownWord = article.word
            // A fallback may have found it under another key: the page it
            // retries must not stay behind under the word's id.
            if open != nil, article.id != wantedID {
                _ = openPages.removePage(withID: wantedID, id: { $0.id })
            }
            // A fallback may have matched a key that is already shown; that page is replaced.
            logEviction(openPages.insertAtFront(article, id: { $0.id }, resetsCurrent: resetsCurrent))
        }

        if activeChild === articleVC {
            articleVC.configure(articles: articles, currentIndex: 0)
            articleVC.scrollFirstPage(toAnchor: fragment)
        } else {
            articlesVC.configure(articles: articles, animated: true)
            articlesVC.scrollToArticle(articles.first!, animated: true)
            articlesVC.scrollFirstCell(toAnchor: fragment)
        }

        recorder.record(.history(shownWord))
    }

    private func linkRetries(_ open: TestPage, dictId: String) -> Bool {
        let phase = Self.repushPhase(of: open.contentState)
        guard PageRepush.decide(open: phase, new: .waiting).choice == .takeNew else { return false }
        if open.contentState == .unavailable { return true }
        return world.dict(id: dictId) != nil || isDictExpected(id: dictId)
    }

    func didChangePage(_ index: Int) {
        currentCompactIndex = index
        if index < articles.count {
            recorder.record(.userActivity(articles[index]))
        }
    }
}

// MARK: - Generator

/// Linear congruential generator (Knuth's MMIX constants), fixed seed.
private struct Generator {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state >> 33
    }

    /// A value in `0..<bound`.
    mutating func below(_ bound: Int) -> Int {
        Int(next() % UInt64(bound))
    }

    /// A value in `range`.
    mutating func within(_ range: ClosedRange<Int>) -> Int {
        range.lowerBound + below(range.upperBound - range.lowerBound + 1)
    }

    mutating func pick<T>(_ items: [T]) -> T {
        items[below(items.count)]
    }
}

/// The sources and words every generated round draws from.
///
/// Each source holds `w1` and `w3` directly, finds `w1` for `w2` and `w3`
/// for `w4` through a fallback, and does not have `w5`. A page asked for as
/// `w2` therefore ends up with the id of `w1`, which is how ids collide.
private enum Fixtures {
    static let sourceIDs = ["a", "b", "c"]
    static let words = ["w1", "w2", "w3", "w4", "w5"]
    /// The word a fallback finds, by the word asked for.
    static let fallbackTargets = ["w2": "w1", "w4": "w3"]

    static func source(_ id: String, loaded: Bool) -> TestSource {
        TestSource(
            id: id, preferredTitle: id.uppercased(), isLoaded: loaded,
            entries: [
                "w1": TestEntry(key: "w1", html: "\(id)1", fallback: nil),
                "w2": TestEntry(key: "w1", html: "\(id)1", fallback: "form"),
                "w3": TestEntry(key: "w3", html: "\(id)3", fallback: nil),
                "w4": TestEntry(key: "w3", html: "\(id)3", fallback: "form"),
            ])
    }

    /// A fresh World; every harness gets its own, because sources change
    /// during a round.
    static func world(
        _ statuses: [World.Status], listed: Bool = true, expected: Set<String> = []
    ) -> World {
        var absent: Set<String> = []
        var sources: [TestSource] = []
        for (id, status) in zip(sourceIDs, statuses) {
            let source = source(id, loaded: status == .loaded)
            source.hasFailed = status == .failed
            sources.append(source)
            if status == .absent { absent.insert(id) }
        }
        return World(sources: sources, absent: absent, listed: listed, expected: expected)
    }
}

/// One step of a generated script.
private enum Op: CustomStringConvertible {
    case viewDidLoad(Child)
    case push(TestPage, animated: Bool)
    case preload(TestPage)
    case close(TestPage)
    case moved(String)
    case link(word: String, fragment: String?, dictId: String)
    case fireStage1(String)
    case fireStage2(String)
    /// A trigger of the watch under the id fires.
    case deliver(String)
    /// A layout transfer leaves the container.
    case stopWatching
    case sourceFinishesLoading(String)
    case sourceAppears(String)
    case sourceFails(String)
    case sourceRemoved(String)
    case sourceReplaced(String)
    case listingCompletes
    /// The records behind `World.expected` changed, and `expected` with
    /// them. Only the World changes here; the check it triggers in each
    /// watch is a `deliver` of its own, as the hop to the main queue makes
    /// it in the app.
    case recordsChanged(expected: Set<String>)
    /// An object that left the collection while loading finishes loading.
    case staleSourceFinishes(String)
    case loadPendingIfReady
    case setLimit(Int)
    case swipe(Int)
    case pagerJumped(Int)
    case switchChild(Child, visible: Int?)
    case clear
    case restore([TestPage], currentIndex: Int)

    var description: String {
        switch self {
        case .viewDidLoad(let target): return "viewDidLoad(\(target))"
        case .push(let page, let animated): return "push(\(page), animated: \(animated))"
        case .preload(let page): return "preload(\(page))"
        case .close(let page): return "close(\(page))"
        case .moved(let id): return "moved(\(id))"
        case .link(let word, let fragment, let dictId): return "link(\(word)#\(fragment ?? "nil") in \(dictId))"
        case .fireStage1(let id): return "fireStage1(\(id))"
        case .fireStage2(let id): return "fireStage2(\(id))"
        case .deliver(let id): return "deliver(\(id))"
        case .stopWatching: return "stopWatching"
        case .sourceFinishesLoading(let id): return "sourceFinishesLoading(\(id))"
        case .sourceAppears(let id): return "sourceAppears(\(id))"
        case .sourceFails(let id): return "sourceFails(\(id))"
        case .sourceRemoved(let id): return "sourceRemoved(\(id))"
        case .sourceReplaced(let id): return "sourceReplaced(\(id))"
        case .listingCompletes: return "listingCompletes"
        case .recordsChanged(let expected): return "recordsChanged(expected: \(expected.sorted()))"
        case .staleSourceFinishes(let id): return "staleSourceFinishes(\(id))"
        case .loadPendingIfReady: return "loadPendingArticlesIfReady"
        case .setLimit(let limit): return "setLimit(\(limit))"
        case .swipe(let page): return "swipe(\(page))"
        case .pagerJumped(let index): return "pagerJumped(\(index))"
        case .switchChild(let target, let visible): return "switchChild(\(target), visible: \(visible.map(String.init) ?? "nil"))"
        case .clear: return "clear"
        case .restore(let pages, let currentIndex): return "restore(\(pages), currentIndex: \(currentIndex))"
        }
    }
}

private func apply(_ op: Op, to container: any Container) {
    switch op {
    case .viewDidLoad(let target): container.viewDidLoad(target: target)
    case .push(let page, let animated): container.pushArticle(page, animated: animated)
    case .preload(let page): container.preloadArticle(page)
    case .close(let page): container.closeArticle(page)
    case .moved(let id): container.handleArticleMovedToNewScene(articleId: id)
    case .link(let word, let fragment, let dictId):
        container.handleEntryLink(word: word, fragment: fragment, dictId: dictId)
    case .fireStage1(let id): container.fireStage1(id)
    case .fireStage2(let id): container.fireStage2(id)
    case .deliver(let id): container.deliver(id)
    case .stopWatching: container.stopWatchingDictionaries()
    case .sourceFinishesLoading(let id): container.world.finishLoading(id)
    case .sourceAppears(let id): container.world.appear(id)
    case .sourceFails(let id): container.world.fail(id)
    case .sourceRemoved(let id): container.world.remove(id)
    case .sourceReplaced(let id): container.world.replace(id)
    case .listingCompletes: container.world.listed = true
    case .recordsChanged(let expected): container.world.expected = expected
    case .staleSourceFinishes(let id): container.world.finishDepartedLoading(id)
    case .loadPendingIfReady: container.loadPendingArticlesIfReady()
    case .setLimit(let limit): container.setLimit(limit)
    case .swipe(let page): container.userDidSwipe(to: page)
    case .pagerJumped(let index): container.pagerJumped(to: index)
    case .switchChild(let target, let visible):
        container.scenario.visibleArticleIndex = visible
        container.updateChildForTraits(target)
    case .clear: container.clearArticles()
    case .restore(let pages, let currentIndex): container.restoreArticles(pages, currentIndex: currentIndex)
    }
}

/// What a harness looks like between two operations, for the generator and
/// the coverage counters.
private struct State {
    let articles: [TestPage]
    let index: Int
    let limit: Int
    let table: [String: Stage]
    let child: Child
    let isViewLoaded: Bool
    let regularCreated: Bool
    let compactCreated: Bool
    let statuses: [String: World.Status]
    /// The serial of the object the collection holds under each id.
    let serials: [String: Int]
    let listed: Bool
    let expected: Set<String>
    /// Ids with an object that left the collection while loading.
    let departedStillLoading: [String]
    /// Ids whose subscription entry can deliver now.
    let deliverable: Set<String>

    init(_ container: any Container) {
        articles = container.articles
        index = container.currentCompactIndex
        limit = container.articlesCapacityLimit
        table = container.pendingDictSubscriptions
        child = container.child
        isViewLoaded = container.isViewLoaded
        regularCreated = container.regularCreated
        compactCreated = container.compactCreated
        var statuses: [String: World.Status] = [:]
        for id in Fixtures.sourceIDs { statuses[id] = container.world.status(of: id) }
        self.statuses = statuses
        var serials: [String: Int] = [:]
        for id in Fixtures.sourceIDs { serials[id] = container.world.dict(id: id)?.serial }
        self.serials = serials
        listed = container.world.listed
        expected = container.world.expected
        departedStillLoading = container.world.departedStillLoading
        deliverable = Set(table.filter { $0.value.canFire(in: container.world) }.keys)
    }

    var worldIsEmpty: Bool { !statuses.values.contains { $0 != .absent } }

    /// Whether the index names no page: negative, or beyond the last one
    /// (0 counts as in range for an empty list).
    var indexIsOutOfRange: Bool { index < 0 || index >= max(articles.count, 1) }

    func count(ofID id: String) -> Int { articles.filter { $0.id == id }.count }
}

/// Everything two harnesses must agree on after an operation.
private struct Snapshot: Equatable {
    let articles: [TestPage]
    /// Kept apart because page equality leaves the origin out.
    let origins: [TestPage.Origin]
    let index: Int
    let limit: Int
    let table: [String: Stage]
    let child: Child
    let isViewLoaded: Bool
    let pagerPage: Int?
    /// The events of the operation, without the creation events.
    let events: [Event]

    init(_ container: any Container, events: [Event]) {
        articles = container.articles
        origins = container.articles.map(\.origin)
        index = container.currentCompactIndex
        limit = container.articlesCapacityLimit
        table = container.pendingDictSubscriptions
        child = container.child
        isViewLoaded = container.isViewLoaded
        pagerPage = container.pagerPage
        self.events = events
    }
}

/// How one round starts.
private struct RoundPlan {
    let statuses: [World.Status]
    let listed: Bool
    let expected: Set<String>
    let startLimit: Int
    /// Whether limit 0 may occur in this round.
    let allowsLimitZero: Bool
    /// Operations the script begins with.
    let opening: [Op]
    let length: Int

    /// A fresh World for one harness of the round.
    func world() -> World {
        Fixtures.world(statuses, listed: listed, expected: expected)
    }
}

/// Draws scripts. It looks at the faithful Reference before every step, so
/// that an operation is only drawn when the app could meet it.
private struct ScriptWriter {
    var generator: Generator

    mutating func plan(round: Int) -> RoundPlan {
        // One round in eight starts with an empty World.
        var statuses: [World.Status] = []
        for _ in Fixtures.sourceIDs {
            let draw = generator.below(10)
            statuses.append(round % 8 == 5 ? .absent : draw < 4 ? .loaded : draw < 7 ? .notLoaded : .absent)
        }
        // Half of those start before the library is read; the collection
        // is empty until then.
        let listed = round % 16 != 5
        var expected: Set<String> = []
        for id in Fixtures.sourceIDs where generator.below(3) == 0 { expected.insert(id) }
        // One round in ten starts at limit 0 and may draw it again.
        let allowsLimitZero = round % 10 == 9
        let startLimit = allowsLimitZero ? 0 : generator.within(1...6)

        var opening: [Op] = []
        // Every fourth round starts with no child and the view not loaded;
        // half of those start from restored pages, as a cold start does.
        if round % 4 != 3 {
            opening.append(.viewDidLoad(generator.below(2) == 0 ? .regular : .compact))
        }
        // Three rounds in eight start from a restored list that is over the
        // limit, holds duplicate ids and has an index outside the list.
        if round % 4 == 1 || round % 8 == 7 {
            let pages = restoredPages(count: generator.within(startLimit + 1...startLimit + 4), duplicates: true)
            let index = generator.below(2) == 0 ? -generator.within(1...2) : pages.count + generator.within(0...2)
            opening.append(.restore(pages, currentIndex: index))
        }
        return RoundPlan(
            statuses: statuses, listed: listed, expected: expected,
            startLimit: startLimit, allowsLimitZero: allowsLimitZero,
            opening: opening, length: generator.within(12...40))
    }

    // MARK: Pages

    private mutating func anyState() -> ContentState {
        switch generator.below(10) {
        case 0..<4: return .pending
        case 4..<7: return .loaded(html: "x")
        case 7..<9: return .loaded(html: "y")
        default: return .notFound
        }
    }

    /// A state a page handed over by a restore can have: also not imported,
    /// which no newcomer has.
    private mutating func anyListedState() -> ContentState {
        generator.below(10) == 0 ? .unavailable : anyState()
    }

    private mutating func state(otherThan state: ContentState) -> ContentState {
        while true {
            let candidate = anyState()
            if candidate != state { return candidate }
        }
    }

    /// A page as every push source builds it: opened. With `listed`, a page
    /// as a restore hands it over: of either origin, and possibly not
    /// imported.
    private mutating func anyPage(listed: Bool = false) -> TestPage {
        let dictId = generator.pick(Fixtures.sourceIDs)
        return TestPage(
            word: generator.pick(Fixtures.words), dictId: dictId,
            dictName: generator.below(5) == 0 ? dictId : dictId.uppercased(),
            contentState: listed ? anyListedState() : anyState(),
            origin: listed && generator.below(2) == 0 ? .restored : .opened)
    }

    /// A list with one page per id, then, when asked, one or two pages
    /// repeated under their id with another state at another position.
    private mutating func restoredPages(count: Int, duplicates: Bool) -> [TestPage] {
        var pages: [TestPage] = []
        var attempts = 0
        while pages.count < count, attempts < 60 {
            attempts += 1
            let page = anyPage(listed: true)
            if !pages.contains(where: { $0.id == page.id }) { pages.append(page) }
        }
        if duplicates, !pages.isEmpty {
            for _ in 0..<generator.within(1...2) {
                var copy = generator.pick(pages)
                copy.contentState = state(otherThan: copy.contentState)
                pages.insert(copy, at: generator.below(pages.count + 1))
            }
        }
        return pages
    }

    // MARK: Operations

    /// The next operation. While the container is not `watching` (a layout
    /// transfer left it), only what does not come from the user in it is
    /// drawn: it is not on screen.
    mutating func nextOp(_ s: State, plan: RoundPlan, watching: Bool) -> Op {
        if !watching { return hiddenOp(s) }
        // A negative index only comes from a restore and seldom lives long;
        // lowering the limit while it lasts is drawn on purpose.
        if s.index < 0, generator.below(100) < 30 {
            return .setLimit(plan.allowsLimitZero && generator.below(2) == 0 ? 0 : generator.within(1...3))
        }
        // So is a push while the limit is 0.
        if s.limit == 0, generator.below(100) < 25 {
            return push(s)
        }
        // A view that is not loaded gets loaded sooner or later.
        if !s.isViewLoaded, generator.below(100) < 6 {
            return .viewDidLoad(generator.below(2) == 0 ? .regular : .compact)
        }
        // So is the library.
        if !s.listed, generator.below(100) < 10 {
            return .listingCompletes
        }
        while true {
            let draw = generator.below(110)
            switch draw {
            case 0..<20:
                return push(s)
            case 20..<28:
                return preload(s)
            case 28..<38:
                return close(s)
            case 38..<43:
                return moved(s)
            case 43..<58:
                // `articles.first!` must not meet an empty list.
                if s.limit > 0 || s.child == .compact { return link(s) }
            case 58..<73:
                let deliveries = deliveries(s)
                if !deliveries.isEmpty { return generator.pick(deliveries) }
            case 73..<78:
                let ids = Fixtures.sourceIDs.filter { s.statuses[$0] == .notLoaded }
                if !ids.isEmpty { return .sourceFinishesLoading(generator.pick(ids)) }
            case 78..<81:
                // A source joins only a library that has been read.
                let ids = Fixtures.sourceIDs.filter { s.statuses[$0] == .absent }
                if !ids.isEmpty, s.listed { return .sourceAppears(generator.pick(ids)) }
            case 81..<84:
                return .loadPendingIfReady
            case 84..<89:
                return .setLimit(plan.allowsLimitZero ? generator.within(0...6) : generator.within(1...6))
            case 89..<92:
                if s.child == .compact, !s.articles.isEmpty { return .swipe(generator.below(s.articles.count)) }
            case 92..<93:
                // Not something the real pager reports: a page beyond the end.
                if s.child == .compact { return .pagerJumped(s.articles.count + generator.within(0...2)) }
            case 93..<96:
                if s.isViewLoaded {
                    let target: Child
                    if generator.below(8) == 0 {
                        target = s.child
                    } else {
                        target = s.child == .regular ? .compact : .regular
                    }
                    let visible = generator.below(3) == 0 ? nil : generator.below(s.articles.count + 2)
                    return .switchChild(target, visible: visible)
                }
            case 96..<97:
                return .clear
            case 97..<100:
                let pages = restoredPages(count: generator.within(0...8), duplicates: generator.below(2) == 0)
                return .restore(pages, currentIndex: generator.within(-2...pages.count + 2))
            case 108..<110:
                return .stopWatching
            default:
                if let op = worldChange(s) { return op }
            }
        }
    }

    /// Every sink that can deliver now, in id order.
    private func deliveries(_ s: State) -> [Op] {
        s.table.keys.sorted().compactMap { key -> Op? in
            switch s.table[key]! {
            case .stage1: return s.worldIsEmpty ? nil : .fireStage1(key)
            case .stage2: return s.deliverable.contains(key) ? .fireStage2(key) : nil
            case .watch: return .deliver(key)
            }
        }
    }

    /// An operation for a container a layout transfer left: a change to
    /// the World, a delivery, or, one time in four, the restore or clear
    /// that rebuilds its pages and watches as a transfer back does.
    private mutating func hiddenOp(_ s: State) -> Op {
        while true {
            if generator.below(4) == 0 {
                if generator.below(4) == 0 { return .clear }
                let pages = restoredPages(count: generator.within(0...8), duplicates: generator.below(2) == 0)
                return .restore(pages, currentIndex: generator.within(-2...pages.count + 2))
            }
            switch generator.below(5) {
            case 0:
                let ids = Fixtures.sourceIDs.filter { s.statuses[$0] == .notLoaded }
                if !ids.isEmpty { return .sourceFinishesLoading(generator.pick(ids)) }
            case 1:
                let ids = Fixtures.sourceIDs.filter { s.statuses[$0] == .absent }
                if !ids.isEmpty, s.listed { return .sourceAppears(generator.pick(ids)) }
                if !s.listed { return .listingCompletes }
            case 2:
                let deliveries = deliveries(s)
                if !deliveries.isEmpty { return generator.pick(deliveries) }
            default:
                if let op = worldChange(s) { return op }
            }
        }
    }

    /// A source fails, leaves, is replaced or finishes loading after it
    /// left; or the records change.
    private mutating func worldChange(_ s: State) -> Op? {
        let present = Fixtures.sourceIDs.filter { s.statuses[$0] != .absent }
        switch generator.below(6) {
        case 0:
            let ids = Fixtures.sourceIDs.filter { s.statuses[$0] == .notLoaded }
            if !ids.isEmpty { return .sourceFails(generator.pick(ids)) }
        case 1:
            if !present.isEmpty { return .sourceRemoved(generator.pick(present)) }
        case 2:
            if !present.isEmpty { return .sourceReplaced(generator.pick(present)) }
        case 3:
            var expected: Set<String> = []
            for id in Fixtures.sourceIDs where generator.below(2) == 0 { expected.insert(id) }
            return .recordsChanged(expected: expected)
        default:
            if !s.departedStillLoading.isEmpty { return .staleSourceFinishes(generator.pick(s.departedStillLoading)) }
        }
        return nil
    }

    private mutating func push(_ s: State) -> Op {
        let animated = generator.below(2) == 0
        if !s.articles.isEmpty, generator.below(10) < 5 {
            // Re-push an open id in any of the three phases.
            let open = generator.pick(s.articles)
            let page = TestPage(
                word: open.word, dictId: open.dictId,
                dictName: generator.below(5) == 0 ? open.dictId : open.dictName,
                contentState: anyState())
            return .push(page, animated: animated)
        }
        return .push(anyPage(), animated: animated)
    }

    /// A preloaded page is read back from the saved scene state four times
    /// in five, and a continuation at a cold launch otherwise.
    private mutating func preload(_ s: State) -> Op {
        var open: TestPage?
        if !s.articles.isEmpty {
            switch generator.below(6) {
            case 0:
                open = generator.pick(s.articles)
            case 1, 2:
                var copy = generator.pick(s.articles)
                copy.contentState = state(otherThan: copy.contentState)
                open = copy
            default:
                break
            }
        }
        var page = open ?? anyPage()
        page.origin = generator.below(5) == 0 ? .opened : .restored
        return .preload(page)
    }

    private mutating func close(_ s: State) -> Op {
        if !s.articles.isEmpty {
            switch generator.below(10) {
            case 0..<6:
                return .close(generator.pick(s.articles))
            case 6..<9:
                var copy = generator.pick(s.articles)
                copy.contentState = state(otherThan: copy.contentState)
                return .close(copy)
            default:
                break
            }
        }
        return .close(anyPage())
    }

    private mutating func moved(_ s: State) -> Op {
        if !s.articles.isEmpty, generator.below(4) != 0 {
            return .moved(generator.pick(s.articles).id)
        }
        return .moved("\(generator.pick(Fixtures.sourceIDs)):\(generator.pick(Fixtures.words))")
    }

    private mutating func link(_ s: State) -> Op {
        let fragment: String? = generator.below(3) == 0 ? "frag" : nil
        let draw = generator.below(100)
        if draw < 35, !s.articles.isEmpty {
            let open = generator.pick(s.articles)
            return .link(word: open.word, fragment: fragment, dictId: open.dictId)
        }
        if draw < 60 {
            // A word whose fallback lands on an open id, repeated ids first.
            let targets = s.articles.filter { page in
                Fixtures.fallbackTargets.values.contains(page.word)
            }
            let repeated = targets.filter { s.count(ofID: $0.id) > 1 }
            if let target = repeated.isEmpty ? targets.first : generator.pick(repeated) {
                let word = Fixtures.fallbackTargets.first { $0.value == target.word }!.key
                return .link(word: word, fragment: fragment, dictId: target.dictId)
            }
        }
        return .link(
            word: generator.pick(Fixtures.words), fragment: fragment,
            dictId: generator.pick(Fixtures.sourceIDs))
    }
}

// MARK: - Coverage

/// Counts how often the generated scripts reached each case the tests are
/// meant to reach. Every name in `required` must be counted at least once.
private struct Coverage {
    private(set) var counts: [String: Int] = [:]
    /// Source ids whose watch was armed while the World was empty and is
    /// still there.
    private var armedInEmptyWorld: Set<String> = []

    static let phases: [PageRepush.Phase] = [.waiting, .shown, .missing]

    static let required: [String] =
        phases.flatMap { open in phases.map { "push: re-push open \(open) new \($0)" } } + [
            "push: new waiting", "push: new shown", "push: evicts", "push: evicts the pushed page itself",
            "push: waiting page armed and trimmed at limit 0",
            "push: index reset", "push: index untouched", "push: child none",
            "push: two or more open pages with the pushed id",
            "bringToFront: page waiting", "bringToFront: page missing", "bringToFront: trim above 0",
            "bringToFront: child none", "bringToFront: two or more pages with the wanted id",
            "insertAtFront: replaces an open page after a rename", "insertAtFront: inserted waiting",
            "insertAtFront: child none", "insertAtFront: two or more pages with that id",
            "link: direct hit", "link: source not loaded", "link: source absent", "link: loaded without the word",
            "link to an open missing page of an expected source retried",
            "close: removed in front of the current index, tracked",
            "close: removed at the current index, tracked",
            "close: removed behind the current index, tracked",
            "close: without tracking leaves the index out of range",
            "close: miss by a same-id copy with another state",
            "close: hit while a second page shares the id",
            "close: miss before any child exists",
            "removePage: found while the regular child is active", "removePage: not found",
            "removePage: two or more pages with the wanted id",
            "removePages: removal in front of the current index",
            "removePages: two or more removed in one call", "removePages: list emptied",
            "resolvePending: filled", "resolvePending: renamed", "resolvePending: dropped",
            "resolvePending: marked missing", "resolvePending: nothing ready",
            "watch: found the source ready", "watch: bound to the object listed now",
            "watch: followed an object that replaced the bound one",
            "watch: filled a page after the source finished loading",
            "watch: removed pages of a source that is gone",
            "watch: marked the pages of a failed source",
            "watch: checked after a source appeared in an empty World",
            "watch: dropped with nothing pending", "watch: stopped by a layout transfer",
            "hidden: the World changed while not watching", "hidden: ended by a restore or clear",
            "enforceLimit: no-op on a raised limit with an out-of-range index",
            "enforceLimit: trimmed with clamp",
            "enforceLimit: negative index survives with pages left",
            "enforceLimit: negative index survives with the list emptied",
            "preload: accepted", "preload: refused as equal", "preload: refused at the limit",
            "preload: second page with an open id admitted",
            "restore: over the limit kept", "restore: duplicate ids kept", "restore: negative index kept",
            "restore: empty",
            "raw index: page beyond the end stored", "child switch: nil visible page captured as 0", "clear",
            "world: source fails", "world: source removed", "world: source replaced",
            "world: listing completes", "world: records changed",
            "world: a source that left finishes loading",
            "gone: opened page kept", "gone: restored page closed",
            "re-open marks a restored page opened",
            "link to an open not-imported page retried",
            "link to an open not-imported page of an absent, unexpected source retried",
            "link to an absent source named after an open page",
        ]

    mutating func hit(_ name: String) {
        counts[name, default: 0] += 1
    }

    private static func phase(_ page: TestPage) -> PageRepush.Phase {
        switch page.contentState {
        case .pending: return .waiting
        case .loaded: return .shown
        case .notFound, .unavailable, .failed: return .missing
        }
    }

    private static func isPending(_ page: TestPage) -> Bool { page.contentState == .pending }

    /// Counts what `op` did, from the faithful Reference's state before and
    /// after it and the events it recorded. `hidden` says whether a layout
    /// transfer had left the container before the operation.
    mutating func observe(_ op: Op, pre: State, post: State, events: [Event], hidden: Bool) {
        var evicted = false
        var filled: [String] = []
        for event in events {
            switch event {
            case .log(.evicted): evicted = true
            case .log(.loaded(let word, _)):
                hit("resolvePending: filled")
                filled.append(word)
            case .log(.dropped): hit("resolvePending: dropped")
            case .log(.wordNotFound): hit("resolvePending: marked missing")
            case .log(.orphan): hit("watch: removed pages of a source that is gone")
            default: break
            }
        }
        if filled.contains(where: { word in
            post.articles.contains { $0.resolvedFrom == word } && !pre.articles.contains { $0.resolvedFrom == word }
        }) {
            hit("resolvePending: renamed")
        }

        switch op {
        case .push(let page, _):
            let matches = pre.articles.filter { $0.id == page.id }
            if let open = matches.first {
                hit("push: re-push open \(Self.phase(open)) new \(Self.phase(page))")
            } else if Self.phase(page) == .waiting {
                hit("push: new waiting")
            } else if Self.phase(page) == .shown {
                hit("push: new shown")
            }
            if evicted { hit("push: evicts") }
            if post.articles.isEmpty { hit("push: evicts the pushed page itself") }
            if post.articles.isEmpty, events.contains(where: { if case .subscribe = $0 { return true } else { return false } }) {
                hit("push: waiting page armed and trimmed at limit 0")
            }
            if pre.index != 0 { hit(pre.child == .regular ? "push: index untouched" : "push: index reset") }
            if pre.child == .none { hit("push: child none") }
            if matches.count >= 2 { hit("push: two or more open pages with the pushed id") }
            if let open = matches.first, open.origin == .restored,
               PageRepush.decide(open: Self.phase(open), new: Self.phase(page)).choice == .keepOpen,
               let front = post.articles.first, front == open, front.origin == .opened {
                hit("re-open marks a restored page opened")
            }

        case .link(let word, _, let dictId):
            let matches = pre.articles.filter { $0.id == "\(dictId):\(word)" }
            if let open = matches.first {
                // The rule the container's linkRetries applies: a retried link
                // takes the insertAtFront path, not bringToFront.
                let retried = Self.phase(open) == .missing
                    && (open.contentState == .unavailable || pre.statuses[dictId] != .absent
                        || !pre.listed || pre.expected.contains(dictId))
                if !retried {
                    if Self.phase(open) == .waiting { hit("bringToFront: page waiting") }
                    if Self.phase(open) == .missing { hit("bringToFront: page missing") }
                    if evicted { hit("bringToFront: trim above 0") }
                    if pre.child == .none { hit("bringToFront: child none") }
                    if matches.count >= 2 { hit("bringToFront: two or more pages with the wanted id") }
                }
                if Self.phase(open) == .missing, pre.statuses[dictId] == .absent,
                   !pre.listed || pre.expected.contains(dictId),
                   let front = post.articles.first, front.id == open.id, Self.isPending(front) {
                    hit("link to an open missing page of an expected source retried")
                }
                if open.origin == .restored, let front = post.articles.first, front == open,
                   front.origin == .opened {
                    hit("re-open marks a restored page opened")
                }
                if open.contentState == .unavailable, let front = post.articles.first, front != open {
                    hit("link to an open not-imported page retried")
                    if pre.statuses[dictId] == .absent, pre.listed, !pre.expected.contains(dictId),
                       front.id == open.id, Self.isPending(front) {
                        hit("link to an open not-imported page of an absent, unexpected source retried")
                    }
                }
            } else {
                if pre.child == .none { hit("insertAtFront: child none") }
                switch pre.statuses[dictId]! {
                case .absent: hit("link: source absent")
                case .notLoaded: hit("link: source not loaded")
                case .failed: break
                case .loaded:
                    if Fixtures.fallbackTargets[word] == nil {
                        hit(word == "w5" ? "link: loaded without the word" : "link: direct hit")
                    }
                }
                // The inserted page is at the front unless limit 0 trimmed it.
                if let inserted = post.articles.first {
                    if inserted.resolvedFrom != nil, pre.count(ofID: inserted.id) >= 1 {
                        hit("insertAtFront: replaces an open page after a rename")
                    }
                    if Self.isPending(inserted) { hit("insertAtFront: inserted waiting") }
                    if pre.count(ofID: inserted.id) >= 2 { hit("insertAtFront: two or more pages with that id") }
                }
            }
            // A page made for the link (a moved page that waits is not one).
            if pre.statuses[dictId] == .absent, matches.first?.contentState != .pending,
               let named = pre.articles.first(where: { $0.dictId == dictId }), named.dictName != dictId,
               let front = post.articles.first, front.dictId == dictId, Self.isPending(front),
               front.dictName == named.dictName {
                hit("link to an absent source named after an open page")
            }

        case .close(let page):
            if let index = pre.articles.firstIndex(of: page) {
                if pre.child != .regular {
                    if index < pre.index {
                        hit("close: removed in front of the current index, tracked")
                    } else if index == pre.index {
                        hit("close: removed at the current index, tracked")
                    } else {
                        hit("close: removed behind the current index, tracked")
                    }
                } else if post.indexIsOutOfRange {
                    hit("close: without tracking leaves the index out of range")
                }
                if pre.count(ofID: page.id) >= 2 { hit("close: hit while a second page shares the id") }
            } else {
                if pre.count(ofID: page.id) >= 1 { hit("close: miss by a same-id copy with another state") }
                if !pre.regularCreated, !pre.compactCreated { hit("close: miss before any child exists") }
            }

        case .moved(let id):
            let matches = pre.count(ofID: id)
            if matches == 0 { hit("removePage: not found") }
            if matches >= 1, pre.child == .regular { hit("removePage: found while the regular child is active") }
            if matches >= 2 { hit("removePage: two or more pages with the wanted id") }

        case .deliver(let id):
            guard case .watch(let bound)? = pre.table[id] else { break }
            let matched = pre.articles.indices.filter {
                pre.articles[$0].dictId == id && Self.isPending(pre.articles[$0])
            }
            if matched.isEmpty {
                if post.table[id] == nil { hit("watch: dropped with nothing pending") }
                break
            }
            if armedInEmptyWorld.contains(id), !pre.worldIsEmpty {
                hit("watch: checked after a source appeared in an empty World")
            }
            if let current = pre.serials[id] {
                if let bound {
                    if bound.serial != current { hit("watch: followed an object that replaced the bound one") }
                } else {
                    hit("watch: bound to the object listed now")
                }
            }
            switch pre.statuses[id]! {
            case .loaded:
                hit("watch: found the source ready")
                if bound != nil, bound?.serial == pre.serials[id], !filled.isEmpty {
                    hit("watch: filled a page after the source finished loading")
                }
            case .notLoaded:
                break
            case .failed:
                func failed(_ pages: [TestPage]) -> Int {
                    pages.filter { $0.dictId == id && $0.contentState == .failed }.count
                }
                if failed(post.articles) > failed(pre.articles) { hit("watch: marked the pages of a failed source") }
            case .absent:
                func notImported(_ pages: [TestPage]) -> Int {
                    pages.filter { $0.dictId == id && $0.contentState == .unavailable }.count
                }
                if notImported(post.articles) > notImported(pre.articles) { hit("gone: opened page kept") }
                guard post.articles.count < pre.articles.count else { break }
                // Only the restored pages are removed.
                let removed = matched.filter { pre.articles[$0].origin == .restored }
                if !removed.isEmpty { hit("gone: restored page closed") }
                if removed.contains(where: { $0 < pre.index }) {
                    hit("removePages: removal in front of the current index")
                }
                if removed.count >= 2 { hit("removePages: two or more removed in one call") }
                if post.articles.isEmpty { hit("removePages: list emptied") }
            }

        case .stopWatching:
            hit("watch: stopped by a layout transfer")

        case .fireStage1, .fireStage2:
            break

        case .loadPendingIfReady:
            if post.articles == pre.articles { hit("resolvePending: nothing ready") }

        case .setLimit(let limit):
            guard limit != pre.limit else { break }
            if pre.articles.count <= limit {
                if limit > pre.limit, pre.indexIsOutOfRange, post.index == pre.index {
                    hit("enforceLimit: no-op on a raised limit with an out-of-range index")
                }
            } else {
                if post.index < pre.index { hit("enforceLimit: trimmed with clamp") }
                if pre.index < 0, post.index == pre.index {
                    hit(post.articles.isEmpty
                        ? "enforceLimit: negative index survives with the list emptied"
                        : "enforceLimit: negative index survives with pages left")
                }
            }

        case .preload(let page):
            if post.articles.count == pre.articles.count + 1 {
                hit("preload: accepted")
                if pre.count(ofID: page.id) >= 1 { hit("preload: second page with an open id admitted") }
            } else if pre.articles.contains(page) {
                hit("preload: refused as equal")
            } else {
                hit("preload: refused at the limit")
            }

        case .restore(let pages, let currentIndex):
            if pages.count > pre.limit { hit("restore: over the limit kept") }
            if Set(pages.map(\.id)).count < pages.count { hit("restore: duplicate ids kept") }
            if currentIndex < 0, !pages.isEmpty, post.index == currentIndex { hit("restore: negative index kept") }
            if pages.isEmpty { hit("restore: empty") }
            if hidden { hit("hidden: ended by a restore or clear") }

        case .pagerJumped(let index):
            if index >= post.articles.count, post.index == index { hit("raw index: page beyond the end stored") }

        case .switchChild(let target, let visible):
            if pre.child == .regular, target == .compact, visible == nil {
                hit("child switch: nil visible page captured as 0")
            }

        case .clear:
            hit("clear")
            if hidden { hit("hidden: ended by a restore or clear") }

        case .sourceFails: hit("world: source fails")
        case .sourceRemoved: hit("world: source removed")
        case .sourceReplaced: hit("world: source replaced")
        case .listingCompletes: hit("world: listing completes")
        case .recordsChanged: hit("world: records changed")
        case .staleSourceFinishes: hit("world: a source that left finishes loading")

        case .viewDidLoad, .sourceFinishesLoading, .sourceAppears, .swipe:
            break
        }
        switch op {
        case .sourceFinishesLoading, .sourceAppears, .sourceFails, .sourceRemoved, .sourceReplaced,
             .listingCompletes, .recordsChanged, .staleSourceFinishes:
            if hidden { hit("hidden: the World changed while not watching") }
        default:
            break
        }

        // Keys whose watch was armed while no source was in the collection.
        for (key, stage) in post.table where stage.isWatch && pre.table[key] == nil && post.worldIsEmpty {
            armedInEmptyWorld.insert(key)
        }
        armedInEmptyWorld = armedInEmptyWorld.filter { post.table[$0] != nil }
    }
}

// MARK: - Fixtures for the direct tests

private func phase(_ page: TestPage) -> PageRepush.Phase {
    switch page.contentState {
    case .pending: return .waiting
    case .loaded: return .shown
    case .notFound, .unavailable, .failed: return .missing
    }
}

private func isPending(_ page: TestPage) -> Bool {
    page.contentState == .pending
}

private func shown(_ word: String, dict: String = "d", html: String = "h") -> TestPage {
    TestPage(word: word, dictId: dict, dictName: "D", contentState: .loaded(html: html))
}

private func waiting(_ word: String, dict: String = "d") -> TestPage {
    TestPage(word: word, dictId: dict, dictName: "D", contentState: .pending)
}

private func missing(_ word: String, dict: String = "d") -> TestPage {
    TestPage(word: word, dictId: dict, dictName: "D", contentState: .notFound)
}

/// `pages` is `private(set)`, so a list is put in place with `restore`;
/// `restore` limits the index from above, so the index is assigned after it.
private func openPages<Page>(_ pages: [Page], current: Int = 0, limit: Int = 10) -> OpenPages<Page> {
    var open = OpenPages<Page>(limit: limit)
    open.restore(pages, currentIndex: 0)
    open.currentIndex = current
    return open
}

private func evictedCount(in events: [Event]) -> Int {
    for case .log(.evicted(let count, _)) in events { return count }
    return 0
}

/// Delivers to every stage entry that can deliver, in id order, until none
/// can; then checks each watch once, in id order. Repeats while that
/// changes the pages or the table, so a watch that is left has seen the
/// World as it is.
private func deliverAll(_ container: any Container) {
    while true {
        if let id = container.pendingDictSubscriptions
            .filter({ !$0.value.isWatch && $0.value.canFire(in: container.world) }).keys.sorted().first {
            switch container.pendingDictSubscriptions[id]! {
            case .stage1: container.fireStage1(id)
            case .stage2: container.fireStage2(id)
            case .watch: break
            }
            continue
        }
        let pages = container.articles
        let table = container.pendingDictSubscriptions
        for id in table.keys.sorted() where container.pendingDictSubscriptions[id]?.isWatch == true {
            container.deliver(id)
        }
        if container.articles == pages, container.pendingDictSubscriptions == table { return }
    }
}

/// The Reference with the landed fixes and Rewired, each with its own World
/// from `world`, named for the messages of a failed expectation.
private func fixedHarnesses(_ world: () -> World) -> [(name: String, container: any Container)] {
    [
        ("Reference", Reference(fixes: Fix.landed, world: world(), limit: 10)),
        ("Rewired", Rewired(world: world(), limit: 10)),
    ]
}

// MARK: - Grid for the per-operation differentials

/// The small cases every operation is run on: both page populations by
/// every current index, limit and child.
private enum Grid {
    static let counts = Array(0...6)
    static let currents = Array(-2...8)
    static let limits = Array(0...7)
    static let children: [Child] = [.none, .regular, .compact]
    static let phases: [PageRepush.Phase] = [.waiting, .shown, .missing]

    /// One list and the targets an operation is aimed at on it.
    struct Setup<Target> {
        let pages: [TestPage]
        let targets: [Target]
    }

    struct Case {
        let pages: [TestPage]
        let current: Int
        let limit: Int
        let child: Child

        var label: String { "pages \(pages), current \(current), limit \(limit), child \(child)" }
    }

    struct Result {
        var comparisons = 0
        var differenceCount = 0
        var differences: [String] = []

        /// Counts one compared case; `mismatch` says what differed, or is
        /// nil when the two sides agree.
        mutating func record(_ mismatch: String?, _ label: @autoclosure () -> String) {
            comparisons += 1
            guard let mismatch else { return }
            differenceCount += 1
            if differences.count < 4 { differences.append("\(mismatch): \(label())") }
        }
    }

    static func content(_ phase: PageRepush.Phase, html: String) -> ContentState {
        switch phase {
        case .waiting: return .pending
        case .shown: return .loaded(html: html)
        case .missing: return .notFound
        }
    }

    /// `count` pages with one id each, in all three states.
    static func distinct(_ count: Int) -> [TestPage] {
        (0..<count).map { index in
            TestPage(
                word: "k\(index)", dictId: "d", dictName: "D",
                contentState: content(phases[(index + 1) % 3], html: "h\(index)"))
        }
    }

    static func pairs(_ count: Int) -> [(first: Int, second: Int)] {
        var pairs: [(first: Int, second: Int)] = []
        for first in 0..<count {
            for second in (first + 1)..<count { pairs.append((first, second)) }
        }
        return pairs
    }

    /// `count` pages where the page at `second` has the id of the page at
    /// `first` and another state, and a third copy of that id whose state
    /// matches neither. `rotation` chooses which state goes where.
    static func duplicates(
        _ count: Int, first: Int, second: Int, rotation: Int = 0
    ) -> (pages: [TestPage], third: TestPage) {
        var pages = distinct(count)
        let word = pages[first].word
        func copy(_ offset: Int) -> TestPage {
            TestPage(
                word: word, dictId: "d", dictName: "D",
                contentState: content(phases[(rotation + offset) % 3], html: "dup"))
        }
        pages[first] = copy(0)
        pages[second] = copy(1)
        return (pages, copy(2))
    }

    /// Every pair of positions of every count, as duplicate-id lists.
    static func duplicateLists(rotations: [Int] = [0]) -> [(pages: [TestPage], first: Int, second: Int, third: TestPage)] {
        var lists: [(pages: [TestPage], first: Int, second: Int, third: TestPage)] = []
        for count in counts {
            for pair in pairs(count) {
                for rotation in rotations {
                    let made = duplicates(count, first: pair.first, second: pair.second, rotation: rotation)
                    lists.append((made.pages, pair.first, pair.second, made.third))
                }
            }
        }
        return lists
    }

    /// A page no list of the grid holds.
    static let absentPage = TestPage(word: "zz", dictId: "d", dictName: "D", contentState: .loaded(html: "new"))

    /// Setups whose targets are pages compared in every field: each live
    /// element and a page that is not open; for a duplicate-id list the
    /// live element at either position and the third copy.
    static func pageTargets() -> [Setup<TestPage>] {
        var setups: [Setup<TestPage>] = []
        for count in counts {
            let pages = distinct(count)
            setups.append(Setup(pages: pages, targets: pages + [absentPage]))
        }
        for list in duplicateLists() {
            setups.append(Setup(
                pages: list.pages, targets: [list.pages[list.first], list.pages[list.second], list.third]))
        }
        return setups
    }

    /// Setups whose targets are words looked up by id: the word of every
    /// position and one that is not open (nil).
    static func wordTargets() -> [Setup<String?>] {
        var setups: [Setup<String?>] = []
        for count in counts {
            let pages = distinct(count)
            setups.append(Setup(pages: pages, targets: pages.map { Optional($0.word) } + [nil]))
        }
        for list in duplicateLists() {
            setups.append(Setup(pages: list.pages, targets: list.pages.map { Optional($0.word) } + [nil]))
        }
        return setups
    }

    /// Setups with nothing to aim at.
    static func listsOnly() -> [Setup<Bool>] {
        counts.map { Setup(pages: distinct($0), targets: [true]) }
            + duplicateLists().map { Setup(pages: $0.pages, targets: [true]) }
    }

    static func targetCount<Target>(_ setups: [Setup<Target>]) -> Int {
        setups.reduce(0) { $0 + $1.targets.count }
    }

    /// Runs `body` on every case of `setups` by current index, limit and
    /// child. A mutated run stops at the first difference.
    static func run<Target>(
        _ setups: [Setup<Target>], limits: [Int] = Grid.limits, stopAtFirstDifference: Bool,
        _ body: (Case, Target, inout Result) -> Void
    ) -> Result {
        var result = Result()
        for setup in setups {
            for target in setup.targets {
                for current in currents {
                    for limit in limits {
                        for child in children {
                            body(Case(pages: setup.pages, current: current, limit: limit, child: child), target, &result)
                            if stopAtFirstDifference, result.differenceCount > 0 { return result }
                        }
                    }
                }
            }
        }
        return result
    }

    // MARK: One function per operation

    static func push(mutation: Mutation? = nil) -> (result: Result, expected: Int) {
        var setups: [Setup<TestPage>] = []
        func pushed(_ word: String, _ new: PageRepush.Phase) -> TestPage {
            // Another name than the open page's, so that the two can be
            // told apart whatever their states.
            TestPage(word: word, dictId: "d", dictName: "new", contentState: content(new, html: "new"))
        }
        for count in counts {
            for target in 0..<count {
                for open in phases {
                    var pages = distinct(count)
                    pages[target].contentState = content(open, html: "old")
                    setups.append(Setup(pages: pages, targets: phases.map { pushed(pages[target].word, $0) }))
                }
            }
            setups.append(Setup(pages: distinct(count), targets: phases.map { pushed("zz", $0) }))
        }
        for list in duplicateLists(rotations: [0, 1, 2]) {
            setups.append(Setup(
                pages: list.pages, targets: [list.pages[list.first], list.pages[list.second], list.third]))
        }
        let result = run(setups, stopAtFirstDifference: mutation != nil) { test, page, result in
            let reference = Reference.fixture(
                test.pages, current: test.current, limit: test.limit, child: test.child, mutation: mutation)
            reference.pushArticle(page, animated: false)
            let events = reference.recorder.drain()

            var open = openPages(test.pages, current: test.current, limit: test.limit)
            let pushed = open.push(
                page, id: { $0.id }, phase: { phase($0) }, resetsCurrent: test.child != .regular)

            var mismatch: String?
            if reference.articles != open.pages {
                mismatch = "pages \(reference.articles) and \(open.pages)"
            } else if reference.currentCompactIndex != open.currentIndex {
                mismatch = "index \(reference.currentCompactIndex) and \(open.currentIndex)"
            } else if events.last != .userActivity(pushed.shown) {
                mismatch = "shown \(pushed.shown)"
            } else if events.contains(.subscribe(pushed.shown.dictId)) != pushed.needsResolver {
                mismatch = "needsResolver \(pushed.needsResolver)"
            } else if evictedCount(in: events) != pushed.evicted {
                mismatch = "evicted \(pushed.evicted)"
            }
            result.record(mismatch, "push \(page) on \(test.label)")
        }
        return (result, targetCount(setups) * currents.count * limits.count * children.count)
    }

    static func enforceLimit(mutation: Mutation? = nil) -> (result: Result, expected: Int) {
        let setups = listsOnly()
        let result = run(setups, stopAtFirstDifference: mutation != nil) { test, _, result in
            let reference = Reference.fixture(
                test.pages, current: test.current, limit: test.limit, child: test.child, mutation: mutation)
            reference.enforceCapacity()
            let events = reference.recorder.drain()

            var open = openPages(test.pages, current: test.current, limit: test.limit)
            let evicted = open.enforceLimit()

            var mismatch: String?
            if reference.articles != open.pages {
                mismatch = "pages \(reference.articles) and \(open.pages)"
            } else if reference.currentCompactIndex != open.currentIndex {
                mismatch = "index \(reference.currentCompactIndex) and \(open.currentIndex)"
            } else if evictedCount(in: events) != evicted {
                mismatch = "evicted \(evicted)"
            } else if events.isEmpty != (evicted == 0) {
                mismatch = "synced without a trim"
            }
            result.record(mismatch, "enforceLimit on \(test.label)")
        }
        return (result, targetCount(setups) * currents.count * limits.count * children.count)
    }

    static func removePage(mutation: Mutation? = nil) -> (result: Result, expected: Int) {
        let setups = wordTargets()
        let result = run(setups, stopAtFirstDifference: mutation != nil) { test, word, result in
            let wanted = "d:\(word ?? "zz")"
            let reference = Reference.fixture(
                test.pages, current: test.current, limit: test.limit, child: test.child, mutation: mutation)
            reference.handleArticleMovedToNewScene(articleId: wanted)
            let events = reference.recorder.drain()

            var open = openPages(test.pages, current: test.current, limit: test.limit)
            let removed = open.removePage(withID: wanted, id: { $0.id })

            var mismatch: String?
            if reference.articles != open.pages {
                mismatch = "pages \(reference.articles) and \(open.pages)"
            } else if reference.currentCompactIndex != open.currentIndex {
                mismatch = "index \(reference.currentCompactIndex) and \(open.currentIndex)"
            } else if removed != test.pages.firstIndex(where: { $0.id == wanted }) {
                mismatch = "returned \(String(describing: removed))"
            } else if events.contains(.log(.removedDragged(id: wanted))) != (removed != nil) {
                mismatch = "found \(removed != nil)"
            }
            result.record(mismatch, "removePage \(wanted) on \(test.label)")
        }
        return (result, targetCount(setups) * currents.count * limits.count * children.count)
    }

    static func close(mutation: Mutation? = nil) -> (result: Result, expected: Int) {
        let setups = pageTargets()
        let result = run(setups, stopAtFirstDifference: mutation != nil) { test, page, result in
            let reference = Reference.fixture(
                test.pages, current: test.current, limit: test.limit, child: test.child, mutation: mutation)
            reference.closeArticle(page)
            let events = reference.recorder.drain()

            var open = openPages(test.pages, current: test.current, limit: test.limit)
            let closed = open.close(page, tracksCurrent: test.child != .regular)

            var mismatch: String?
            if reference.articles != open.pages {
                mismatch = "pages \(reference.articles) and \(open.pages)"
            } else if reference.currentCompactIndex != open.currentIndex {
                mismatch = "index \(reference.currentCompactIndex) and \(open.currentIndex)"
            } else if closed != test.pages.firstIndex(of: page) {
                mismatch = "returned \(String(describing: closed))"
            } else if events.isEmpty != (closed == nil) {
                mismatch = "closed \(closed != nil)"
            }
            result.record(mismatch, "close \(page) on \(test.label)")
        }
        return (result, targetCount(setups) * currents.count * limits.count * children.count)
    }

    /// Lists for `removePages`: which pages wait for source "x" is varied
    /// over every subset of every count, and over the three ways two pages
    /// with one id can match.
    static func removePagesSetups() -> [Setup<Bool>] {
        func bystander(_ index: Int) -> TestPage {
            index % 2 == 0
                ? TestPage(word: "k\(index)", dictId: "x", dictName: "X", contentState: .loaded(html: "h"))
                : TestPage(word: "k\(index)", dictId: "y", dictName: "Y", contentState: .pending)
        }
        func orphan(_ index: Int, name: String = "X") -> TestPage {
            TestPage(word: "k\(index)", dictId: "x", dictName: name, contentState: .pending)
        }
        var setups: [Setup<Bool>] = []
        for count in counts {
            for mask in 0..<(1 << count) {
                let pages = (0..<count).map { mask & (1 << $0) != 0 ? orphan($0) : bystander($0) }
                setups.append(Setup(pages: pages, targets: [true]))
            }
            for pair in pairs(count) {
                for way in 0..<3 {
                    var pages = (0..<count).map { bystander($0) }
                    let kept = TestPage(
                        word: "k\(pair.first)", dictId: "x", dictName: "X", contentState: .loaded(html: "h"))
                    pages[pair.first] = way == 1 ? kept : orphan(pair.first)
                    pages[pair.second] = way == 0 ? kept : orphan(pair.first, name: "other")
                    setups.append(Setup(pages: pages, targets: [true]))
                }
            }
        }
        return setups
    }

    static let removePagesLimits = [7]

    static func removePages(mutation: Mutation? = nil) -> (result: Result, expected: Int) {
        let setups = removePagesSetups()
        let result = run(setups, limits: removePagesLimits, stopAtFirstDifference: mutation != nil) { test, _, result in
            let reference = Reference.fixture(
                test.pages, current: test.current, limit: test.limit, child: test.child, mutation: mutation)
            reference.removeOrphanedArticles(dictId: "x")
            let events = reference.recorder.drain()

            var open = openPages(test.pages, current: test.current, limit: test.limit)
            let removed = open.removePages { $0.dictId == "x" && isPending($0) }

            // The app logs each removed page, last one first.
            var logged: [String] = []
            for case .log(.orphan(let word, _)) in events { logged.append(word) }

            var mismatch: String?
            if reference.articles != open.pages {
                mismatch = "pages \(reference.articles) and \(open.pages)"
            } else if reference.currentCompactIndex != open.currentIndex {
                mismatch = "index \(reference.currentCompactIndex) and \(open.currentIndex)"
            } else if logged != removed.reversed().map(\.word) {
                mismatch = "removed \(removed)"
            } else if removed != test.pages.filter({ $0.dictId == "x" && isPending($0) }) {
                mismatch = "removed \(removed) is not the matching pages in list order"
            } else if events.isEmpty != removed.isEmpty {
                mismatch = "synced without a removal"
            }
            result.record(mismatch, "removePages on \(test.label)")
        }
        return (result, targetCount(setups) * currents.count * removePagesLimits.count * children.count)
    }

    /// The link path reaches `articles.first!` on an empty list when the
    /// limit is 0 and the regular branch runs; those cases are left out.
    static func linkCaseIsLeftOut(_ test: Case) -> Bool {
        test.limit == 0 && test.child != .compact
    }

    static func linkCasesPerTarget() -> Int {
        var cases = 0
        for limit in limits {
            for child in children where !(limit == 0 && child != .compact) { cases += 1 }
        }
        return cases * currents.count
    }

    static func bringToFront(mutation: Mutation? = nil) -> (result: Result, expected: Int) {
        let setups = wordTargets()
        let result = run(setups, stopAtFirstDifference: mutation != nil) { test, word, result in
            guard !linkCaseIsLeftOut(test) else { return }
            let word = word ?? "zz"
            // bringToFront's contract is the transcription's move.
            let reference = Reference.fixture(
                test.pages, current: test.current, limit: test.limit, child: test.child,
                mutation: mutation, fixes: [])
            reference.handleEntryLink(word: word, fragment: nil, dictId: "d")
            let events = reference.recorder.drain()

            var open = openPages(test.pages, current: test.current, limit: test.limit)
            let resetsCurrent = test.child == .compact
            var mismatch: String?
            var evicted = open.bringToFront(withID: "d:\(word)", id: { $0.id }, resetsCurrent: resetsCurrent)
            if (evicted != nil) != test.pages.contains(where: { $0.id == "d:\(word)" }) {
                mismatch = "found \(evicted != nil)"
            }
            if evicted == nil {
                // No open page has the id: nothing changed, and the app
                // goes on to insert a page that waits (the World is empty).
                if open != openPages(test.pages, current: test.current, limit: test.limit) {
                    mismatch = "a miss changed the list"
                }
                evicted = open.insertAtFront(
                    TestPage.pending(word: word, dictId: "d", dictName: "d"),
                    id: { $0.id }, resetsCurrent: resetsCurrent)
            }
            if mismatch != nil {
                // Reported as it is.
            } else if reference.articles != open.pages {
                mismatch = "pages \(reference.articles) and \(open.pages)"
            } else if reference.currentCompactIndex != open.currentIndex {
                mismatch = "index \(reference.currentCompactIndex) and \(open.currentIndex)"
            } else if evictedCount(in: events) != evicted {
                mismatch = "evicted \(String(describing: evicted))"
            }
            result.record(mismatch, "bringToFront \(word) on \(test.label)")
        }
        return (result, targetCount(setups) * linkCasesPerTarget())
    }

    static func insertAtFront(mutation: Mutation? = nil) -> (result: Result, expected: Int) {
        let setups = wordTargets()
        let result = run(setups, stopAtFirstDifference: mutation != nil) { test, word, result in
            guard !linkCaseIsLeftOut(test) else { return }
            // The link asks for "q", which is not open. The source finds it
            // under the target's word through a fallback, or directly when
            // there is no target.
            let entry = word.map { TestEntry(key: $0, html: "f", fallback: "form") }
                ?? TestEntry(key: "q", html: "f", fallback: nil)
            let source = TestSource(id: "d", preferredTitle: "D", isLoaded: true, entries: ["q": entry])
            let reference = Reference.fixture(
                test.pages, current: test.current, limit: test.limit, child: test.child,
                mutation: mutation, world: World(sources: [source]))
            reference.handleEntryLink(word: "q", fragment: nil, dictId: "d")
            let events = reference.recorder.drain()

            let page = TestPage.pending(word: "q", dictId: "d", dictName: "D").filled(with: entry)
            var open = openPages(test.pages, current: test.current, limit: test.limit)
            let evicted = open.insertAtFront(page, id: { $0.id }, resetsCurrent: test.child == .compact)

            var mismatch: String?
            if reference.articles != open.pages {
                mismatch = "pages \(reference.articles) and \(open.pages)"
            } else if reference.currentCompactIndex != open.currentIndex {
                mismatch = "index \(reference.currentCompactIndex) and \(open.currentIndex)"
            } else if evictedCount(in: events) != evicted {
                mismatch = "evicted \(evicted)"
            }
            result.record(mismatch, "insertAtFront \(page) on \(test.label)")
        }
        return (result, targetCount(setups) * linkCasesPerTarget())
    }

    static func preload(mutation: Mutation? = nil) -> (result: Result, expected: Int) {
        let setups = pageTargets()
        let result = run(setups, stopAtFirstDifference: mutation != nil) { test, page, result in
            let reference = Reference.fixture(
                test.pages, current: test.current, limit: test.limit, child: test.child, mutation: mutation)
            reference.preloadArticle(page)

            var open = openPages(test.pages, current: test.current, limit: test.limit)
            let added = open.preload(page)

            var mismatch: String?
            if reference.articles != open.pages {
                mismatch = "pages \(reference.articles) and \(open.pages)"
            } else if reference.currentCompactIndex != open.currentIndex {
                mismatch = "index \(reference.currentCompactIndex) and \(open.currentIndex)"
            } else if added != (reference.articles.count == test.pages.count + 1) {
                mismatch = "added \(added)"
            }
            result.record(mismatch, "preload \(page) on \(test.label)")
        }
        return (result, targetCount(setups) * currents.count * limits.count * children.count)
    }

    static func restore(mutation: Mutation? = nil) -> (result: Result, expected: Int) {
        let setups = listsOnly()
        // What the list held before plays no part.
        let before = [shown("old1"), waiting("old2")]
        let result = run(setups, stopAtFirstDifference: mutation != nil) { test, _, result in
            let reference = Reference.fixture(
                before, current: 1, limit: test.limit, child: test.child, mutation: mutation)
            reference.restoreArticles(test.pages, currentIndex: test.current)

            var open = openPages(before, current: 1, limit: test.limit)
            open.restore(test.pages, currentIndex: test.current)

            var mismatch: String?
            if reference.articles != open.pages {
                mismatch = "pages \(reference.articles) and \(open.pages)"
            } else if reference.currentCompactIndex != open.currentIndex {
                mismatch = "index \(reference.currentCompactIndex) and \(open.currentIndex)"
            } else if open.limit != test.limit {
                mismatch = "limit \(open.limit)"
            }
            result.record(mismatch, "restore to \(test.label)")
        }
        return (result, targetCount(setups) * currents.count * limits.count * children.count)
    }
}

// MARK: - The sequence sweep

/// What a sweep over generated scripts found.
private struct SweepResult {
    var operations = 0
    var comparisons = 0
    var coverage = Coverage()
    /// Rounds in which a mutated Reference differed from the faithful one.
    var noticedAgainstReference: [Mutation: Int] = [:]
    /// Rounds in which a mutated Reference differed from Rewired.
    var noticedAgainstRewired: [Mutation: Int] = [:]
    /// Closes of a page that is not open after which Rewired holds the
    /// regular child and the Reference does not.
    var closeMissCreatedRegularEarly = 0
    /// Points at which the quiescence invariant was asserted.
    var quiescentPoints = 0
}

/// What is wrong with the waiting pages of a watching container whose every
/// watch has been checked since the last change, with the library read, or
/// nil when nothing is: no page waits on a source that is ready, failed, or
/// missing and not expected, and every page that waits has a watch.
private func quiescenceViolation(_ container: any Container) -> String? {
    let world = container.world
    for page in container.articles where page.contentState == .pending {
        let id = page.dictId
        switch world.status(of: id) {
        case .loaded, .failed:
            return "\(page) waits on a source that is \(world.status(of: id))"
        case .absent where !world.expected.contains(id):
            return "\(page) waits on a source that is gone"
        case .notLoaded, .absent:
            if container.pendingDictSubscriptions[id] == nil { return "\(page) waits with no watch" }
        }
    }
    return nil
}

private func describeDifference(_ a: Snapshot, _ b: Snapshot) -> String {
    if a.articles != b.articles { return "articles \(a.articles) and \(b.articles)" }
    if a.origins != b.origins { return "origins \(a.origins) and \(b.origins)" }
    if a.index != b.index { return "index \(a.index) and \(b.index)" }
    if a.limit != b.limit { return "limit \(a.limit) and \(b.limit)" }
    if a.table != b.table { return "subscriptions \(a.table) and \(b.table)" }
    if a.child != b.child { return "child \(a.child) and \(b.child)" }
    if a.isViewLoaded != b.isViewLoaded { return "isViewLoaded" }
    if a.pagerPage != b.pagerPage { return "pager page \(String(describing: a.pagerPage)) and \(String(describing: b.pagerPage))" }
    return "events\n  \(a.events.map(\.description).joined(separator: "\n  "))\nand\n  \(b.events.map(\.description).joined(separator: "\n  "))"
}

/// Runs `rounds` generated scripts on the faithful Reference and Rewired
/// side by side, comparing them after every operation, then replays each
/// script on every mutated Reference.
private func sweep(rounds: Int, seed: UInt64, verbose: Bool, mutations: [Mutation]) -> SweepResult {
    var result = SweepResult()
    var writer = ScriptWriter(generator: Generator(seed: seed))

    for round in 0..<rounds {
        let plan = writer.plan(round: round)
        let reference = Reference(fixes: Fix.landed, world: plan.world(), limit: plan.startLimit, verbose: verbose)
        let rewired = Rewired(world: plan.world(), limit: plan.startLimit, verbose: verbose)

        var script: [Op] = []
        var referenceSnapshots: [Snapshot] = []
        var rewiredSnapshots: [Snapshot] = []
        // Set once a close found no equal page while the Reference had no
        // regular child: from then on Rewired may hold it alone.
        var regularMayBeEarly = false
        var agreed = true
        // Cleared by a layout transfer that leaves the container, set again
        // by the restore or clear that rebuilds it; `hiddenSince` is the
        // snapshot taken when it was cleared.
        var watching = true
        var hiddenSince: Snapshot?
        // Watched ids not checked since the last operation that was not a
        // check. A check changes only the pages of its own id.
        var unchecked: Set<String> = []

        for step in 0..<plan.length {
            let pre = State(reference)
            let op = step < plan.opening.count
                ? plan.opening[step] : writer.nextOp(pre, plan: plan, watching: watching)
            let wasEarly = rewired.regularCreated && !reference.regularCreated

            apply(op, to: reference)
            apply(op, to: rewired)
            result.operations += 1

            let expected = Snapshot(reference, events: reference.recorder.drain())
            let actual = Snapshot(rewired, events: rewired.recorder.drain())
            result.comparisons += 1
            if expected != actual {
                Issue.record("round \(round) op \(step): \(op): \(describeDifference(expected, actual)); script \(script)")
                agreed = false
                break
            }

            // Which children exist, apart from the event log.
            if case .close(let page) = op, !pre.articles.contains(page), !pre.regularCreated {
                regularMayBeEarly = true
            }
            if reference.compactCreated != rewired.compactCreated {
                Issue.record("round \(round) op \(step): \(op): the pager exists in one harness only")
            }
            if reference.regularCreated != rewired.regularCreated {
                if rewired.regularCreated, regularMayBeEarly {
                    if !wasEarly { result.closeMissCreatedRegularEarly += 1 }
                } else {
                    Issue.record("round \(round) op \(step): \(op): the regular child exists in one harness only")
                }
            }

            // A container a transfer left neither changes its pages nor
            // reports that it emptied, whatever the World does.
            let wasHidden = !watching
            switch op {
            case .stopWatching:
                watching = false
                hiddenSince = expected
            case .restore, .clear:
                watching = true
                hiddenSince = nil
            default:
                if let hiddenSince {
                    if expected.events.contains(.emptied) {
                        Issue.record("round \(round) op \(step): \(op): a container not watching reported that it emptied")
                    }
                    if expected.articles != hiddenSince.articles || expected.index != hiddenSince.index {
                        Issue.record("round \(round) op \(step): \(op): a container not watching changed its pages; script \(script)")
                    }
                }
            }

            // A watching container whose every watch has been checked since
            // the last change leaves no page waiting for nothing. While it is
            // not watching its pages have no watches, by design, and the
            // check above holds instead.
            if case .deliver(let id) = op {
                unchecked.remove(id)
            } else {
                unchecked = Set(reference.pendingDictSubscriptions.keys)
            }
            unchecked.formIntersection(reference.pendingDictSubscriptions.keys)
            if watching, reference.world.listed, unchecked.isEmpty {
                result.quiescentPoints += 1
                if let violation = quiescenceViolation(reference) {
                    Issue.record("round \(round) op \(step): \(op): \(violation); script \(script)")
                }
            }

            result.coverage.observe(op, pre: pre, post: State(reference), events: expected.events, hidden: wasHidden)
            script.append(op)
            referenceSnapshots.append(expected)
            rewiredSnapshots.append(actual)
        }
        guard agreed else { continue }

        for mutation in mutations {
            let mutant = Reference(
                mutation: mutation, fixes: Fix.landed, world: plan.world(), limit: plan.startLimit, verbose: verbose)
            // Up to the first difference the mutant is in the state the
            // script was drawn for, so every operation is still valid.
            for (step, op) in script.enumerated() {
                apply(op, to: mutant)
                let snapshot = Snapshot(mutant, events: mutant.recorder.drain())
                let differsFromReference = snapshot != referenceSnapshots[step]
                let differsFromRewired = snapshot != rewiredSnapshots[step]
                if differsFromReference { result.noticedAgainstReference[mutation, default: 0] += 1 }
                if differsFromRewired { result.noticedAgainstRewired[mutation, default: 0] += 1 }
                if differsFromReference || differsFromRewired { break }
            }
        }
    }
    return result
}

// MARK: - Tests

@Suite
struct OpenPagesTests {

    // MARK: Capacity

    @Test("A new list is empty, with the current index at 0 and the limit it was given")
    func newList() {
        let open = OpenPages<TestPage>(limit: 7)
        #expect(open.pages.isEmpty)
        #expect(open.currentIndex == 0)
        #expect(open.limit == 7)
    }

    @Test("Assigning the limit removes nothing; enforceLimit then trims the tail and limits the index")
    func loweringTheLimit() {
        let pages = [shown("a"), shown("b"), waiting("c"), shown("d"), missing("e")]
        var open = openPages(pages, current: 4, limit: 10)
        open.limit = 2
        #expect(open.pages == pages)
        #expect(open.currentIndex == 4)

        let trimmed = open.enforceLimit()
        #expect(trimmed == 3)
        #expect(open.pages == [shown("a"), shown("b")])
        #expect(open.currentIndex == 1)
        #expect(open.limit == 2)
    }

    @Test("enforceLimit does nothing when the list fits, and does not limit the index either")
    func enforceLimitWhenTheListFits() {
        var open = openPages([shown("a"), shown("b")], current: 9, limit: 1)
        open.limit = 2
        let trimmed = open.enforceLimit()
        #expect(trimmed == 0)
        #expect(open.pages == [shown("a"), shown("b")])
        #expect(open.currentIndex == 9)

        open.limit = 5
        let trimmed2 = open.enforceLimit()
        #expect(trimmed2 == 0)
        #expect(open.currentIndex == 9)
    }

    @Test("enforceLimit limits the index from above only: a negative index stays, even with no page left")
    func enforceLimitKeepsANegativeIndex() {
        var open = openPages([shown("a"), shown("b"), shown("c")], current: -2, limit: 1)
        let trimmed = open.enforceLimit()
        #expect(trimmed == 2)
        #expect(open.currentIndex == -2)

        open.limit = 0
        let trimmed2 = open.enforceLimit()
        #expect(trimmed2 == 1)
        #expect(open.pages.isEmpty)
        #expect(open.currentIndex == -2)

        // An index beyond the end goes to 0 when the list is emptied.
        var other = openPages([shown("a")], current: 5, limit: 0)
        let trimmed3 = other.enforceLimit()
        #expect(trimmed3 == 1)
        #expect(other.currentIndex == 0)
    }

    // MARK: Opening

    @Test("push puts a new page at the front; a resolver is needed exactly when it waits")
    func pushANewPage() {
        var open = openPages([shown("a"), shown("b")], current: 1)
        let first = open.push(shown("c"), id: { $0.id }, phase: { phase($0) }, resetsCurrent: false)
        #expect(open.pages == [shown("c"), shown("a"), shown("b")])
        #expect(first.shown == shown("c"))
        #expect(!first.needsResolver)
        #expect(first.evicted == 0)

        let second = open.push(waiting("d"), id: { $0.id }, phase: { phase($0) }, resetsCurrent: false)
        #expect(open.pages.first == waiting("d"))
        #expect(second.needsResolver)

        let third = open.push(missing("e"), id: { $0.id }, phase: { phase($0) }, resetsCurrent: false)
        #expect(open.pages.first == missing("e"))
        #expect(!third.needsResolver)
    }

    @Test("push of an open id takes that page out and lets PageRepush choose which goes to the front")
    func pushAnOpenID() {
        var cells = 0
        for openPhase in Grid.phases {
            for newPhase in Grid.phases {
                let existing = TestPage(
                    word: "b", dictId: "d", dictName: "open", contentState: Grid.content(openPhase, html: "old"))
                let incoming = TestPage(
                    word: "b", dictId: "d", dictName: "new", contentState: Grid.content(newPhase, html: "new"))
                var open = openPages([shown("a"), existing, shown("c")])
                let pushed = open.push(incoming, id: { $0.id }, phase: { phase($0) }, resetsCurrent: false)

                let decision = PageRepush.decide(open: openPhase, new: newPhase)
                let chosen = decision.choice == .keepOpen ? existing : incoming
                #expect(pushed.shown == chosen, "open \(openPhase), new \(newPhase)")
                #expect(pushed.needsResolver == decision.needsResolver, "open \(openPhase), new \(newPhase)")
                #expect(open.pages == [chosen, shown("a"), shown("c")], "open \(openPhase), new \(newPhase)")
                cells += 1
            }
        }
        #expect(cells == 9)

        // Spelled out for the cells that keep the open page.
        var open = openPages([shown("a"), shown("b", html: "old")])
        let kept = open.push(waiting("b"), id: { $0.id }, phase: { phase($0) }, resetsCurrent: false)
        #expect(kept.shown == shown("b", html: "old"))
        #expect(!kept.needsResolver)
        #expect(open.pages == [shown("b", html: "old"), shown("a")])
    }

    @Test("push takes out only the first page with the id; later ones stay")
    func pushWithTwoPagesOfOneID() {
        var open = openPages([shown("a"), shown("b", html: "1"), shown("c"), missing("b")])
        let pushed = open.push(shown("b", html: "2"), id: { $0.id }, phase: { phase($0) }, resetsCurrent: false)
        #expect(pushed.shown == shown("b", html: "2"))
        #expect(open.pages == [shown("b", html: "2"), shown("a"), shown("c"), missing("b")])
    }

    @Test("push trims the tail to the limit and says how many pages went")
    func pushTrims() {
        var open = openPages([shown("a"), shown("b"), shown("c")], limit: 3)
        let pushed = open.push(shown("d"), id: { $0.id }, phase: { phase($0) }, resetsCurrent: false)
        #expect(pushed.evicted == 1)
        #expect(open.pages == [shown("d"), shown("a"), shown("b")])

        // A list that is already over the limit is cut down in one go.
        var over = openPages([shown("a"), shown("b"), shown("c"), shown("d")], limit: 2)
        let again = over.push(shown("a", html: "2"), id: { $0.id }, phase: { phase($0) }, resetsCurrent: false)
        #expect(again.evicted == 2)
        #expect(over.pages == [shown("a", html: "2"), shown("b")])
    }

    @Test("With limit 0 push empties the list and still reports the resolver: it is decided before the trim")
    func pushAtLimitZero() {
        var open = openPages([TestPage](), limit: 0)
        let pushed = open.push(waiting("a"), id: { $0.id }, phase: { phase($0) }, resetsCurrent: true)
        #expect(open.pages.isEmpty)
        #expect(pushed.shown == waiting("a"))
        #expect(pushed.needsResolver)
        #expect(pushed.evicted == 1)

        // The same for a kept open page that waits.
        var kept = openPages([waiting("a")], limit: 0)
        let again = kept.push(waiting("a"), id: { $0.id }, phase: { phase($0) }, resetsCurrent: true)
        #expect(kept.pages.isEmpty)
        #expect(again.needsResolver)
        #expect(again.evicted == 1)
    }

    @Test("push sets the index to 0 when the caller follows it, and leaves it stale when not")
    func pushAndTheIndex() {
        var followed = openPages([shown("a"), shown("b"), shown("c")], current: 2)
        _ = followed.push(shown("d"), id: { $0.id }, phase: { phase($0) }, resetsCurrent: true)
        #expect(followed.currentIndex == 0)

        var stale = openPages([shown("a"), shown("b"), shown("c")], current: 2)
        _ = stale.push(shown("d"), id: { $0.id }, phase: { phase($0) }, resetsCurrent: false)
        #expect(stale.currentIndex == 2)

        // Not brought back in range either.
        var beyond = openPages([shown("a"), shown("b"), shown("c")], current: 7, limit: 2)
        _ = beyond.push(shown("d"), id: { $0.id }, phase: { phase($0) }, resetsCurrent: false)
        #expect(beyond.currentIndex == 7)
        var negative = openPages([shown("a")], current: -3)
        _ = negative.push(shown("d"), id: { $0.id }, phase: { phase($0) }, resetsCurrent: false)
        #expect(negative.currentIndex == -3)
    }

    @Test("The old position of a re-opened page plays no part in the index")
    func pushIgnoresTheOldPosition() {
        for position in 0..<4 {
            let pages = [shown("a"), shown("b"), shown("c"), shown("d")]
            var open = openPages(pages, current: 2)
            _ = open.push(pages[position], id: { $0.id }, phase: { phase($0) }, resetsCurrent: false)
            #expect(open.currentIndex == 2)
            #expect(open.pages.first == pages[position])
        }
    }

    @Test("preload adds a page at the tail and leaves the index alone")
    func preloadAdds() {
        var open = openPages([shown("a"), shown("b")], current: 5, limit: 3)
        let added = open.preload(waiting("c"))
        #expect(added)
        #expect(open.pages == [shown("a"), shown("b"), waiting("c")])
        #expect(open.currentIndex == 5)
    }

    @Test("preload refuses a page equal in every field, and a page when the list is full; no page is pushed out")
    func preloadRefuses() {
        var open = openPages([shown("a"), shown("b")], current: 1, limit: 3)
        let added = open.preload(shown("b"))
        #expect(!added)
        #expect(open.pages == [shown("a"), shown("b")])

        let added2 = open.preload(shown("c"))
        #expect(added2)
        let added3 = open.preload(shown("d"))
        #expect(!added3)
        #expect(open.pages == [shown("a"), shown("b"), shown("c")])

        // Over the limit after a restore: still refused, nothing trimmed.
        var over = openPages([shown("a"), shown("b"), shown("c")], limit: 1)
        let overIndex = over.currentIndex
        let added4 = over.preload(shown("d"))
        #expect(!added4)
        #expect(over.pages.count == 3)
        #expect(over.currentIndex == overIndex)
    }

    @Test("preload admits a second page with an open id when the content differs")
    func preloadAdmitsASecondPageWithAnOpenID() {
        var open = openPages([shown("a", html: "1")], limit: 3)
        let added = open.preload(waiting("a"))
        #expect(added)
        #expect(open.pages == [shown("a", html: "1"), waiting("a")])
        #expect(open.pages.map(\.id) == ["d:a", "d:a"])
    }

    // MARK: Following a link

    @Test("bringToFront moves the first page with the id to the front exactly as it is")
    func bringToFrontMoves() {
        for page in [shown("c"), waiting("c"), missing("c")] {
            var open = openPages([shown("a"), shown("b"), page, shown("d")], current: 3)
            let moved = open.bringToFront(withID: "d:c", id: { $0.id }, resetsCurrent: false)
            #expect(moved == 0)
            #expect(open.pages == [page, shown("a"), shown("b"), shown("d")])
            #expect(open.currentIndex == 3)
        }
        // Two pages with the id: the first moves, the second stays.
        var open = openPages([shown("a"), waiting("c"), shown("b"), shown("c")])
        let moved2 = open.bringToFront(withID: "d:c", id: { $0.id }, resetsCurrent: false)
        #expect(moved2 == 0)
        #expect(open.pages == [waiting("c"), shown("a"), shown("b"), shown("c")])
    }

    @Test("bringToFront gives nil and changes nothing, the index and an over-limit tail included, when the id is not open")
    func bringToFrontMiss() {
        var open = openPages([shown("a"), shown("b"), shown("c")], current: 6, limit: 1)
        let before = open
        let moved = open.bringToFront(withID: "d:zz", id: { $0.id }, resetsCurrent: true)
        #expect(moved == nil)
        #expect(open == before)
    }

    @Test("bringToFront trims an over-limit list and sets the index to 0 only when the caller follows it")
    func bringToFrontTrimsAndResets() {
        var open = openPages([shown("a"), shown("b"), shown("c"), shown("d")], current: 3, limit: 2)
        let moved = open.bringToFront(withID: "d:c", id: { $0.id }, resetsCurrent: true)
        #expect(moved == 2)
        #expect(open.pages == [shown("c"), shown("a")])
        #expect(open.currentIndex == 0)

        var stale = openPages([shown("a"), shown("b"), shown("c"), shown("d")], current: 3, limit: 2)
        let moved2 = stale.bringToFront(withID: "d:c", id: { $0.id }, resetsCurrent: false)
        #expect(moved2 == 2)
        #expect(stale.currentIndex == 3)
    }

    @Test("bringToFront reports no resolver for a waiting page and does not retry a missing one")
    func bringToFrontWeighsNothing() {
        // The result is a count of trimmed pages and nothing else; the page
        // is moved in the state it has.
        var open = openPages([shown("a"), waiting("b"), missing("c")])
        let waitingResult: Int? = open.bringToFront(withID: "d:b", id: { $0.id }, resetsCurrent: false)
        #expect(waitingResult == 0)
        #expect(open.pages == [waiting("b"), shown("a"), missing("c")])
        let missingResult: Int? = open.bringToFront(withID: "d:c", id: { $0.id }, resetsCurrent: false)
        #expect(missingResult == 0)
        #expect(open.pages == [missing("c"), waiting("b"), shown("a")])
    }

    @Test("insertAtFront discards the first open page with the id, whatever it showed, and keeps later ones")
    func insertAtFrontReplaces() {
        // A shown page gives way to a waiting one: nothing is weighed.
        var open = openPages([shown("a"), shown("b"), shown("c")], current: 2)
        let evicted = open.insertAtFront(waiting("b"), id: { $0.id }, resetsCurrent: false)
        #expect(evicted == 0)
        #expect(open.pages == [waiting("b"), shown("a"), shown("c")])
        #expect(open.currentIndex == 2)

        var twice = openPages([shown("a"), shown("b", html: "1"), missing("b"), shown("c")])
        let evicted2 = twice.insertAtFront(shown("b", html: "2"), id: { $0.id }, resetsCurrent: false)
        #expect(evicted2 == 0)
        #expect(twice.pages == [shown("b", html: "2"), shown("a"), missing("b"), shown("c")])

        var fresh = openPages([shown("a")])
        let evicted3 = fresh.insertAtFront(shown("z"), id: { $0.id }, resetsCurrent: false)
        #expect(evicted3 == 0)
        #expect(fresh.pages == [shown("z"), shown("a")])
    }

    @Test("insertAtFront trims the tail and sets the index to 0 only when the caller follows it")
    func insertAtFrontTrimsAndResets() {
        var open = openPages([shown("a"), shown("b"), shown("c")], current: 2, limit: 3)
        let evicted = open.insertAtFront(shown("z"), id: { $0.id }, resetsCurrent: true)
        #expect(evicted == 1)
        #expect(open.pages == [shown("z"), shown("a"), shown("b")])
        #expect(open.currentIndex == 0)

        var stale = openPages([shown("a"), shown("b"), shown("c")], current: 2, limit: 3)
        let evicted2 = stale.insertAtFront(shown("z"), id: { $0.id }, resetsCurrent: false)
        #expect(evicted2 == 1)
        #expect(stale.currentIndex == 2)

        var none = openPages([shown("a")], current: 0, limit: 0)
        let evicted3 = none.insertAtFront(shown("z"), id: { $0.id }, resetsCurrent: true)
        #expect(evicted3 == 2)
        #expect(none.pages.isEmpty)
    }

    // MARK: Replacing

    @Test("restore keeps duplicate ids and an over-limit list")
    func restoreTakesThePagesAsGiven() {
        let pages = [shown("a", html: "1"), waiting("a"), shown("b"), shown("a", html: "1")]
        var open = openPages([shown("old")], current: 0, limit: 2)
        open.restore(pages, currentIndex: 1)
        #expect(open.pages == pages)
        #expect(open.currentIndex == 1)
        #expect(open.limit == 2)
    }

    @Test("restore sets the index to 0 for an empty list, limits it from above otherwise and keeps a negative one")
    func restoreAndTheIndex() {
        var open = OpenPages<TestPage>(limit: 5)
        open.restore([], currentIndex: 4)
        #expect(open.currentIndex == 0)
        open.restore([], currentIndex: -4)
        #expect(open.currentIndex == 0)
        open.restore([shown("a"), shown("b")], currentIndex: 1)
        #expect(open.currentIndex == 1)
        open.restore([shown("a"), shown("b")], currentIndex: 2)
        #expect(open.currentIndex == 1)
        open.restore([shown("a"), shown("b")], currentIndex: -4)
        #expect(open.currentIndex == -4)
    }

    @Test("clear empties the list, sets the index to 0 and keeps the limit")
    func clearEmpties() {
        var open = openPages([shown("a"), shown("b")], current: -1, limit: 4)
        open.clear()
        #expect(open.pages.isEmpty)
        #expect(open.currentIndex == 0)
        #expect(open.limit == 4)
    }

    // MARK: Taking out

    @Test("removePage takes out the first page with the id and returns where it was")
    func removePageByID() {
        var open = openPages([shown("a"), waiting("b"), shown("c"), shown("b")], current: 2)
        let removedAt = open.removePage(withID: "d:b", id: { $0.id })
        #expect(removedAt == 1)
        #expect(open.pages == [shown("a"), shown("c"), shown("b")])
        #expect(open.currentIndex == 1)

        let before = open
        let removedAt2 = open.removePage(withID: "d:zz", id: { $0.id })
        #expect(removedAt2 == nil)
        #expect(open == before)
    }

    @Test("removePages takes out every match, returns them in list order and only limits the index")
    func removePagesInBulk() {
        let pages = [waiting("a"), shown("b"), waiting("c"), shown("d"), waiting("e")]
        var open = openPages(pages, current: 3)
        var asked: [String] = []
        let removed = open.removePages { page in
            asked.append(page.word)
            return isPending(page)
        }
        #expect(removed == [waiting("a"), waiting("c"), waiting("e")])
        #expect(open.pages == [shown("b"), shown("d")])
        // Limited to the last page that is left.
        #expect(open.currentIndex == 1)
        // The predicate is called once per page, in list order.
        #expect(asked == ["a", "b", "c", "d", "e"])

        // Not shifted: the index now names another page.
        var front = openPages([waiting("a"), shown("b"), shown("c"), shown("d")], current: 1)
        let fromTheFront = front.removePages { isPending($0) }
        #expect(fromTheFront == [waiting("a")])
        #expect(front.currentIndex == 1)
        #expect(front.pages[front.currentIndex] == shown("c"))

        var emptied = openPages([waiting("a"), waiting("b")], current: 1)
        let removed2 = emptied.removePages { _ in true }
        #expect(removed2.count == 2)
        #expect(emptied.currentIndex == 0)
    }

    @Test("removePages changes nothing when no page matches, an out-of-range index included")
    func removePagesWithoutAMatch() {
        for current in [-2, 0, 9] {
            var open = openPages([shown("a"), shown("b")], current: current)
            let removed = open.removePages { isPending($0) }
            #expect(removed.isEmpty)
            #expect(open.pages == [shown("a"), shown("b")])
            #expect(open.currentIndex == current)
        }
    }

    @Test("close takes out the first page equal in every field; a same-id copy in another state closes nothing")
    func closeByEquality() {
        var open = openPages([shown("a"), shown("b", html: "1"), shown("c"), shown("b", html: "1")], current: 3)
        let before = open
        let closed = open.close(waiting("b"), tracksCurrent: true)
        #expect(closed == nil)
        let closed2 = open.close(shown("b", html: "2"), tracksCurrent: true)
        #expect(closed2 == nil)
        #expect(open == before)

        let closed3 = open.close(shown("b", html: "1"), tracksCurrent: true)
        #expect(closed3 == 1)
        #expect(open.pages == [shown("a"), shown("c"), shown("b", html: "1")])
        #expect(open.currentIndex == 2)
    }

    @Test("close without tracking leaves the index beyond the end")
    func closeWithoutTracking() {
        var open = openPages([shown("a"), shown("b")], current: 1)
        let closed = open.close(shown("a"), tracksCurrent: false)
        #expect(closed == 0)
        #expect(open.currentIndex == 1)
        let closed2 = open.close(shown("b"), tracksCurrent: false)
        #expect(closed2 == 0)
        #expect(open.pages.isEmpty)
        #expect(open.currentIndex == 1)

        var tracked = openPages([shown("a"), shown("b")], current: 1)
        let closed3 = tracked.close(shown("a"), tracksCurrent: true)
        #expect(closed3 == 0)
        #expect(tracked.currentIndex == 0)
    }

    // MARK: Filling in

    @Test("resolvePending fills, drops and marks pages, and stores nothing when no page changed")
    func resolvePendingStores() {
        var open = openPages([waiting("a"), shown("k"), waiting("q"), waiting("m"), waiting("later")], current: 4)
        var steps = 0
        let changed = open.resolvePending(
            id: { $0.id },
            isPending: { isPending($0) },
            resolve: { page in
                switch page.word {
                case "a": return .found(shown("a", html: "filled"))
                case "q": return .found(shown("k", html: "renamed"))
                case "m": return .missing(missing("m"))
                default: return nil
                }
            },
            onStep: { _ in steps += 1 })
        #expect(changed)
        #expect(steps == 3)
        #expect(open.pages == [shown("a", html: "filled"), shown("k"), missing("m"), waiting("later")])
        #expect(open.currentIndex == 3)

        let before = open
        let again = open.resolvePending(
            id: { $0.id }, isPending: { isPending($0) }, resolve: { _ in nil }, onStep: { _ in })
        #expect(!again)
        #expect(open == before)
    }

    @Test("A missing outcome with another id leaves two pages with one id")
    func missingOutcomeWithAnotherID() {
        // The limit of what the list promises: a page reported as missing
        // is stored as given.
        var open = openPages([shown("a"), waiting("b")])
        let changed = open.resolvePending(
            id: { $0.id },
            isPending: { isPending($0) },
            resolve: { _ in .missing(missing("a")) },
            onStep: { _ in })
        #expect(changed)
        #expect(open.pages == [shown("a"), missing("a")])
        #expect(open.pages.map(\.id) == ["d:a", "d:a"])
    }

    // MARK: Raw index

    @Test("Assigning the current index stores any value, unchecked")
    func rawIndex() {
        var open = openPages([shown("a"), shown("b")])
        for value in [-5, 0, 1, 2, 40] {
            open.currentIndex = value
            #expect(open.currentIndex == value)
            #expect(open.pages == [shown("a"), shown("b")])
        }
    }

    @Test("A copy is independent of the list it was taken from")
    func valueSemantics() {
        var open = openPages([shown("a"), shown("b")], current: 1, limit: 4)
        let copy = open
        _ = open.push(shown("c"), id: { $0.id }, phase: { phase($0) }, resetsCurrent: true)
        open.limit = 1
        _ = open.enforceLimit()
        #expect(copy.pages == [shown("a"), shown("b")])
        #expect(copy.currentIndex == 1)
        #expect(copy.limit == 4)
        #expect(copy != open)
    }

    @Test("The page type is free")
    func thePageTypeIsFree() {
        // Whole numbers as pages; the id is the number of tens.
        var open = OpenPages<Int>(limit: 3)
        let first = open.push(11, id: { $0 / 10 }, phase: { _ in .shown }, resetsCurrent: true)
        #expect(first == OpenPages<Int>.Pushed(shown: 11, needsResolver: false, evicted: 0))
        _ = open.push(25, id: { $0 / 10 }, phase: { _ in .shown }, resetsCurrent: true)
        let added = open.preload(31)
        #expect(added)
        let added2 = open.preload(31)
        #expect(!added2)
        let added3 = open.preload(47)
        #expect(!added3)
        #expect(open.pages == [25, 11, 31])
        let moved = open.bringToFront(withID: 3, id: { $0 / 10 }, resetsCurrent: false)
        #expect(moved == 0)
        let evicted = open.insertAtFront(12, id: { $0 / 10 }, resetsCurrent: false)
        #expect(evicted == 0)
        #expect(open.pages == [12, 31, 25])
        let closed = open.close(13, tracksCurrent: true)
        #expect(closed == nil)
        let closed2 = open.close(31, tracksCurrent: true)
        #expect(closed2 == 1)
        let removedAt = open.removePage(withID: 2, id: { $0 / 10 })
        #expect(removedAt == 1)
        let removed = open.removePages { $0 > 100 }
        #expect(removed.isEmpty)
        #expect(open.pages == [12])
    }

    // MARK: Composition checks

    @Test("close with tracking and removePage move the index as OpenPageIndex.afterRemoving does")
    func removalFollowsAfterRemoving() {
        var checked = 0
        for count in 1...6 {
            for current in -2...8 {
                for removed in 0..<count {
                    let pages = Grid.distinct(count)
                    let expected = OpenPageIndex.afterRemoving(
                        at: removed, current: current, remainingCount: count - 1)

                    var closing = openPages(pages, current: current)
                    let closed = closing.close(pages[removed], tracksCurrent: true)
                    #expect(closed == removed)
                    #expect(closing.currentIndex == expected, "count \(count), current \(current), removed \(removed)")

                    var removing = openPages(pages, current: current)
                    let removedAt = removing.removePage(withID: pages[removed].id, id: { $0.id })
                    #expect(removedAt == removed)
                    #expect(removing.currentIndex == expected, "count \(count), current \(current), removed \(removed)")
                    #expect(removing.pages == closing.pages)

                    var untracked = openPages(pages, current: current)
                    let closed2 = untracked.close(pages[removed], tracksCurrent: false)
                    #expect(closed2 == removed)
                    #expect(untracked.currentIndex == current)
                    checked += 1
                }
            }
        }
        #expect(checked == (1...6).reduce(0, +) * 11)
    }

    @Test("resolvePending is PendingPageResolution.resolve with its result stored when it reports a change")
    func resolvePendingIsThePolicy() {
        var generator = Generator(seed: 0x0F1E_2D3C_4B5A)
        var changed = 0
        var unchanged = 0
        var dropped = 0
        for _ in 0..<1_500 {
            let count = generator.within(0...6)
            let pages = (0..<count).map { index -> TestPage in
                generator.below(2) == 0 ? waiting("k\(index)") : shown("k\(index)")
            }
            let current = generator.within(-2...count + 1)
            // What each waiting page resolves to: nothing, itself filled,
            // the id of another position, or missing.
            let plan = (0..<count).map { _ in generator.below(4) }
            let renamedTo = (0..<count).map { _ in generator.below(max(count, 1)) }
            func resolve(_ page: TestPage) -> PendingPageResolution.Outcome<TestPage>? {
                let index = Int(page.word.dropFirst())!
                switch plan[index] {
                case 0: return nil
                case 1: return .found(shown(page.word, html: "filled"))
                case 2: return .found(shown("k\(renamedTo[index])", html: "renamed"))
                default: return .missing(missing(page.word))
                }
            }

            var expectedSteps: [PendingPageResolution.Step<TestPage>] = []
            let expected = PendingPageResolution.resolve(
                pages, currentIndex: current, id: { $0.id }, isPending: { isPending($0) },
                resolve: resolve, onStep: { expectedSteps.append($0) })

            var open = openPages(pages, current: current)
            var steps: [PendingPageResolution.Step<TestPage>] = []
            let didChange = open.resolvePending(
                id: { $0.id }, isPending: { isPending($0) }, resolve: resolve, onStep: { steps.append($0) })

            #expect(didChange == expected.didChange)
            #expect(steps == expectedSteps)
            if expected.didChange {
                #expect(open.pages == expected.pages)
                #expect(open.currentIndex == expected.currentIndex)
                changed += 1
                if expected.pages.count < pages.count { dropped += 1 }
            } else {
                #expect(open.pages == pages)
                #expect(open.currentIndex == current)
                unchanged += 1
            }
        }
        #expect(changed > 0)
        #expect(unchanged > 0)
        #expect(dropped > 0)
    }

    // MARK: Per-operation differentials

    /// The grid sizes, written out so that a grid that shrinks fails.
    private static let distinctLists = 7
    private static let duplicateLists = 35
    private static let positionsWithAbsent = 28
    private static let casesPerTarget = 11 * 8 * 3

    private static func expectAgreement(
        _ run: (result: Grid.Result, expected: Int), count: Int, sourceLocation: SourceLocation = #_sourceLocation
    ) {
        #expect(run.result.differences.isEmpty, "\(run.result.differences)", sourceLocation: sourceLocation)
        #expect(run.result.differenceCount == 0, sourceLocation: sourceLocation)
        #expect(run.result.comparisons == run.expected, sourceLocation: sourceLocation)
        #expect(run.result.comparisons == count, sourceLocation: sourceLocation)
    }

    @Test("The grid has the sizes the counts below are written for")
    func gridSizes() {
        #expect(Grid.counts.count == Self.distinctLists)
        #expect(Grid.duplicateLists().count == Self.duplicateLists)
        #expect(Grid.counts.reduce(0) { $0 + $1 + 1 } == Self.positionsWithAbsent)
        #expect(Grid.currents.count * Grid.limits.count * Grid.children.count == Self.casesPerTarget)
        #expect(Grid.linkCasesPerTarget() == 11 * (8 * 3 - 2))
    }

    @Test("push matches pushArticle on every small case")
    func pushDifferential() {
        // Every position by 3 open and 3 new phases, 3 new phases with no
        // open page; every duplicate pair in 3 rotations, aimed 3 ways.
        let targets = (21 * 9 + 7 * 3) + Self.duplicateLists * 3 * 3
        Self.expectAgreement(Grid.push(), count: targets * Self.casesPerTarget)
    }

    @Test("enforceLimit matches enforceCapacity on every small case")
    func enforceLimitDifferential() {
        Self.expectAgreement(
            Grid.enforceLimit(), count: (Self.distinctLists + Self.duplicateLists) * Self.casesPerTarget)
    }

    @Test("removePage matches handleArticleMovedToNewScene on every small case")
    func removePageDifferential() {
        // 210 = every position and one absent id, over the duplicate lists.
        Self.expectAgreement(
            Grid.removePage(), count: (Self.positionsWithAbsent + 210) * Self.casesPerTarget)
    }

    @Test("close matches closeArticle on every small case")
    func closeDifferential() {
        Self.expectAgreement(
            Grid.close(), count: (Self.positionsWithAbsent + Self.duplicateLists * 3) * Self.casesPerTarget)
    }

    @Test("removePages matches removeOrphanedArticles on every small case")
    func removePagesDifferential() {
        // Every subset of every count, and three ways per duplicate pair.
        Self.expectAgreement(
            Grid.removePages(), count: (127 + Self.duplicateLists * 3) * 11 * 3)
    }

    @Test("bringToFront matches the open-page branch of handleEntryLink on every small case")
    func bringToFrontDifferential() {
        Self.expectAgreement(
            Grid.bringToFront(), count: (Self.positionsWithAbsent + 210) * Grid.linkCasesPerTarget())
    }

    @Test("insertAtFront matches the new-page branch of handleEntryLink on every small case")
    func insertAtFrontDifferential() {
        Self.expectAgreement(
            Grid.insertAtFront(), count: (Self.positionsWithAbsent + 210) * Grid.linkCasesPerTarget())
    }

    @Test("preload matches preloadArticle on every small case")
    func preloadDifferential() {
        Self.expectAgreement(
            Grid.preload(), count: (Self.positionsWithAbsent + Self.duplicateLists * 3) * Self.casesPerTarget)
    }

    @Test("restore matches restoreArticles on every small case")
    func restoreDifferential() {
        Self.expectAgreement(
            Grid.restore(), count: (Self.distinctLists + Self.duplicateLists) * Self.casesPerTarget)
    }

    @Test("Each wrong rule is noticed by the grid of its operation")
    func perOperationSensitivity() {
        let runs: [(Mutation, String, (Mutation) -> Grid.Result)] = [
            (.closeShiftsIndexWithRegularChild, "close", { Grid.close(mutation: $0).result }),
            (.closeFindsByID, "close", { Grid.close(mutation: $0).result }),
            (.orphanRemovalShiftsIndex, "removePages", { Grid.removePages(mutation: $0).result }),
            (.orphanRemovalAlwaysClamps, "removePages", { Grid.removePages(mutation: $0).result }),
            (.preloadRefusesByID, "preload", { Grid.preload(mutation: $0).result }),
            (.preloadIgnoresLimit, "preload", { Grid.preload(mutation: $0).result }),
            (.enforceCapacityClampsLikeRestore, "enforceLimit", { Grid.enforceLimit(mutation: $0).result }),
            (.restoreTrims, "restore", { Grid.restore(mutation: $0).result }),
            (.pushArmsOnlySurvivors, "push", { Grid.push(mutation: $0).result }),
            (.pushResetsIndexWithRegularChild, "push", { Grid.push(mutation: $0).result }),
            (.byIDTakesLastMatch, "push", { Grid.push(mutation: $0).result }),
            (.byIDTakesLastMatch, "removePage", { Grid.removePage(mutation: $0).result }),
            (.byIDTakesLastMatch, "bringToFront", { Grid.bringToFront(mutation: $0).result }),
            (.byIDTakesLastMatch, "insertAtFront", { Grid.insertAtFront(mutation: $0).result }),
            (.linkInsertRemovesEverySameID, "insertAtFront", { Grid.insertAtFront(mutation: $0).result }),
            (.movedLeavesIndexWithRegularChild, "removePage", { Grid.removePage(mutation: $0).result }),
        ]
        for (mutation, operation, run) in runs {
            let result = run(mutation)
            #expect(result.differenceCount > 0, "\(mutation.rawValue) is not noticed by the \(operation) grid")
        }
        // The five that live in the container's own glue are judged by the
        // sequence sweep only.
        let covered = Set(runs.map { $0.0 })
        let glueOnly: Set<Mutation> = [
            .linkUsesPushFlag, .linkToOpenMissingPageNotRetried, .enforceCapacityAlwaysSyncs,
            .goneClosesOpenedPages, .reopenKeepsRestoredOrigin,
        ]
        #expect(covered.union(glueOnly) == Set(Mutation.allCases))
        #expect(covered.isDisjoint(with: glueOnly))
    }

    // MARK: Invariants (what holds today, pinned; nothing is enforced)

    @Test("With a resolver that keeps the id of a missing page, one page per id in gives one page per id out")
    func uniqueIDsArePreserved() {
        var generator = Generator(seed: 0x1D5_0F_0A6E5)
        var perOperation = [Int](repeating: 0, count: 9)
        for round in 0..<2_000 {
            let count = generator.within(0...6)
            let pages = (0..<count).map { index -> TestPage in
                switch generator.below(3) {
                case 0: return waiting("k\(index)")
                case 1: return shown("k\(index)")
                default: return missing("k\(index)")
                }
            }
            var open = openPages(pages, current: generator.within(-2...8), limit: generator.within(0...7))
            let word = "k\(generator.below(8))"
            let follows = generator.below(2) == 0
            let operation = round % 9
            switch operation {
            case 0:
                let page = generator.pick([waiting(word), shown(word, html: "new"), missing(word)])
                _ = open.push(page, id: { $0.id }, phase: { phase($0) }, resetsCurrent: follows)
            case 1:
                _ = open.bringToFront(withID: "d:\(word)", id: { $0.id }, resetsCurrent: follows)
            case 2:
                _ = open.insertAtFront(shown(word, html: "new"), id: { $0.id }, resetsCurrent: follows)
            case 3:
                _ = open.removePage(withID: "d:\(word)", id: { $0.id })
            case 4:
                _ = open.removePages { isPending($0) }
            case 5:
                _ = open.enforceLimit()
            case 6:
                _ = open.close(generator.pick(pages + [shown(word, html: "new")]), tracksCurrent: follows)
            case 7:
                open.clear()
            default:
                let target = "k\(generator.below(8))"
                _ = open.resolvePending(
                    id: { $0.id },
                    isPending: { isPending($0) },
                    resolve: { page in
                        switch (Int(page.word.dropFirst())! + round) % 3 {
                        case 0: return .found(shown(page.word, html: "filled"))
                        case 1: return .found(shown(target, html: "renamed"))
                        default: return .missing(missing(page.word))
                        }
                    },
                    onStep: { _ in })
            }
            let ids = open.pages.map(\.id)
            #expect(Set(ids).count == ids.count, "operation \(operation) on \(pages) left \(open.pages)")
            perOperation[operation] += 1
        }
        #expect(perOperation.allSatisfy { $0 > 0 })
        #expect(perOperation.reduce(0, +) == 2_000)
    }

    @Test("A negative index survives enforceLimit, removePages and resolvePending")
    func aNegativeIndexSurvives() {
        var overLimit = openPages([shown("a"), shown("b"), shown("c")], current: -1, limit: 2)
        let trimmed = overLimit.enforceLimit()
        #expect(trimmed == 1)
        #expect(overLimit.currentIndex == -1)

        var orphaned = openPages([waiting("a"), shown("b"), waiting("c")], current: -1)
        let removed = orphaned.removePages { isPending($0) }
        #expect(removed.count == 2)
        #expect(orphaned.currentIndex == -1)

        // One page is filled and one is dropped for an id that is open.
        var resolved = openPages([shown("k"), waiting("a"), waiting("q")], current: -1)
        let changed = resolved.resolvePending(
            id: { $0.id },
            isPending: { isPending($0) },
            resolve: { $0.word == "a" ? .found(shown("a")) : .found(shown("k", html: "again")) },
            onStep: { _ in })
        #expect(changed)
        #expect(resolved.pages == [shown("k"), shown("a")])
        #expect(resolved.currentIndex == -1)
    }

    // MARK: Waiting pages (what holds today, pinned)

    // Each page is preloaded, as one restored at launch is, and is built as
    // restored.

    @Test("A page preloaded while the listed collection is empty is removed: its source is not expected")
    func pinWaitWithNoSourceListed() {
        for (name, container) in fixedHarnesses({ World(sources: [], listed: true) }) {
            let page = TestPage.pending(word: "w1", dictId: "a", dictName: "A", origin: .restored)
            container.preloadArticle(page)
            container.viewDidLoad(target: .compact)
            _ = container.recorder.drain()
            deliverAll(container)
            #expect(container.articles.isEmpty, "\(name)")
            #expect(container.pendingDictSubscriptions.isEmpty, "\(name)")
            let events = container.recorder.drain()
            #expect(events.contains(.log(.orphan(word: "w1", dictId: "a"))), "\(name)")
            #expect(events.contains(.emptied), "\(name)")
        }
    }

    @Test("A page whose source fails while it waits is marked failed, and a later page of that source arms a new watch")
    func pinWaitOnAFailedSource() {
        for (name, container) in fixedHarnesses({ Fixtures.world([.notLoaded]) }) {
            let page = TestPage.pending(word: "w1", dictId: "a", dictName: "A", origin: .restored)
            container.preloadArticle(page)
            container.viewDidLoad(target: .compact)
            deliverAll(container)
            guard case .watch(_?)? = container.pendingDictSubscriptions["a"] else {
                Issue.record("\(name): no watch bound to an object for a")
                continue
            }
            container.world.fail("a")
            _ = container.recorder.drain()
            deliverAll(container)
            var failed = page
            failed.contentState = .failed
            #expect(container.articles == [failed], "\(name)")
            #expect(container.articles.map(\.origin) == [.restored], "\(name)")
            #expect(container.pendingDictSubscriptions.isEmpty, "\(name)")
            let events = container.recorder.drain()
            #expect(events.contains(.log(.loadFailed(word: "w1", dictId: "a"))), "\(name)")
            #expect(!events.contains(.emptied), "\(name)")

            // Another page of the source arms a watch of its own, which marks
            // it failed too.
            let another = TestPage.pending(word: "w3", dictId: "a", dictName: "A")
            container.pushArticle(another, animated: false)
            let pushed = container.recorder.drain()
            #expect(pushed.contains(.subscribe("a")), "\(name)")
            #expect(pushed.contains(.armed("a")), "\(name)")
            deliverAll(container)
            var anotherFailed = another
            anotherFailed.contentState = .failed
            #expect(container.articles == [anotherFailed, failed], "\(name)")
            #expect(container.pendingDictSubscriptions.isEmpty, "\(name)")
        }
    }

    @Test("A page whose source leaves while it waits is removed when another source is listed")
    func pinWaitOnARemovedSource() {
        for (name, container) in fixedHarnesses({ Fixtures.world([.notLoaded, .loaded]) }) {
            let page = TestPage.pending(word: "w1", dictId: "a", dictName: "A", origin: .restored)
            container.preloadArticle(page)
            container.viewDidLoad(target: .compact)
            deliverAll(container)
            guard case .watch(_?)? = container.pendingDictSubscriptions["a"] else {
                Issue.record("\(name): no watch bound to an object for a")
                continue
            }
            container.world.remove("a")
            _ = container.recorder.drain()
            deliverAll(container)
            #expect(container.world.dict(id: "b") != nil, "\(name)")
            #expect(container.articles.isEmpty, "\(name)")
            #expect(container.pendingDictSubscriptions.isEmpty, "\(name)")
            let events = container.recorder.drain()
            #expect(events.contains(.log(.orphan(word: "w1", dictId: "a"))), "\(name)")
            #expect(events.contains(.emptied), "\(name)")
        }
    }

    @Test("The frozen second stage delivers for the object it holds, not for one that replaced it")
    func secondStageHoldsItsObject() {
        let reference = Reference(world: Fixtures.world([.notLoaded]), limit: 10)
        let page = TestPage.pending(word: "w1", dictId: "a", dictName: "A")
        reference.preloadArticle(page)
        deliverAll(reference)
        guard case .stage2(let bound)? = reference.pendingDictSubscriptions["a"] else {
            Issue.record("no second-stage entry for a")
            return
        }

        // The replacement loads; the entry cannot deliver.
        reference.world.replace("a")
        reference.world.finishLoading("a")
        #expect(reference.world.dict(id: "a") !== bound)
        deliverAll(reference)
        #expect(reference.articles == [page])

        // The object that left finishes loading and fills the page.
        #expect(reference.world.departedStillLoading == ["a"])
        reference.world.finishDepartedLoading("a")
        #expect(reference.world.departedStillLoading.isEmpty)
        deliverAll(reference)
        #expect(reference.articles == [page.filled(with: bound.entries["w1"]!)])
        #expect(reference.pendingDictSubscriptions.isEmpty)
    }

    // MARK: The watch follows the object listed now

    @Test("A preloaded page waiting on an opening source is removed once that source leaves; another page stays")
    func watchRemovesPagesOfALeavingSource() {
        for (name, container) in fixedHarnesses({ Fixtures.world([.notLoaded, .loaded]) }) {
            container.viewDidLoad(target: .compact)
            let kept = TestPage(word: "w3", dictId: "b", dictName: "B", contentState: .loaded(html: "b3"))
            let page = TestPage.pending(word: "w1", dictId: "a", dictName: "A", origin: .restored)
            container.restoreArticles([kept], currentIndex: 0)
            container.preloadArticle(page)
            container.deliver("a")
            #expect(container.articles == [kept, page], "\(name)")
            container.world.remove("a")
            _ = container.recorder.drain()
            container.deliver("a")
            #expect(container.articles == [kept], "\(name)")
            #expect(container.pendingDictSubscriptions.isEmpty, "\(name)")
            #expect(!container.recorder.drain().contains(.emptied), "\(name)")
        }
    }

    @Test("An object that left the collection fills nothing when its load finishes")
    func staleObjectFillsNothing() {
        // Replaced: the watch follows the new object.
        for (name, container) in fixedHarnesses({ Fixtures.world([.notLoaded]) }) {
            let page = TestPage.pending(word: "w1", dictId: "a", dictName: "A", origin: .restored)
            container.preloadArticle(page)
            container.viewDidLoad(target: .compact)
            deliverAll(container)
            container.world.replace("a")
            deliverAll(container)
            container.world.finishDepartedLoading("a")
            deliverAll(container)
            #expect(container.articles == [page], "\(name) after a replacement")
            #expect(container.pendingDictSubscriptions == ["a": .watch(container.world.dict(id: "a"))], "\(name)")
        }
        // Removed but still expected: the page waits on nothing listed.
        for (name, container) in fixedHarnesses({ Fixtures.world([.notLoaded], expected: ["a"]) }) {
            let page = TestPage.pending(word: "w1", dictId: "a", dictName: "A", origin: .restored)
            container.preloadArticle(page)
            container.viewDidLoad(target: .compact)
            deliverAll(container)
            container.world.remove("a")
            deliverAll(container)
            container.world.finishDepartedLoading("a")
            deliverAll(container)
            #expect(container.articles == [page], "\(name) after a removal")
            #expect(container.pendingDictSubscriptions == ["a": .watch(nil)], "\(name)")
        }
    }

    @Test("A page waiting on a replaced source fills when the new object finishes loading")
    func watchFollowsAReplacement() {
        for (name, container) in fixedHarnesses({ Fixtures.world([.notLoaded]) }) {
            let page = TestPage.pending(word: "w1", dictId: "a", dictName: "A", origin: .restored)
            container.preloadArticle(page)
            container.viewDidLoad(target: .compact)
            deliverAll(container)
            guard case .watch(let first?)? = container.pendingDictSubscriptions["a"] else {
                Issue.record("\(name): no watch bound to an object for a")
                continue
            }
            container.world.replace("a")
            container.deliver("a")
            guard case .watch(let second?)? = container.pendingDictSubscriptions["a"] else {
                Issue.record("\(name): the watch lost its object")
                continue
            }
            #expect(second !== first, "\(name)")
            #expect(second === container.world.dict(id: "a"), "\(name)")
            container.world.finishLoading("a")
            deliverAll(container)
            #expect(container.articles == [page.filled(with: second.entries["w1"]!)], "\(name)")
            #expect(container.pendingDictSubscriptions.isEmpty, "\(name)")
        }
    }

    @Test("A watch with no page waiting on it is dropped at its next check")
    func watchDroppedWhenNothingWaits() {
        for (name, container) in fixedHarnesses({ Fixtures.world([.notLoaded]) }) {
            container.viewDidLoad(target: .regular)
            let page = TestPage.pending(word: "w1", dictId: "a", dictName: "A")
            container.pushArticle(page, animated: false)
            container.deliver("a")
            container.closeArticle(page)
            #expect(container.pendingDictSubscriptions["a"] != nil, "\(name)")
            _ = container.recorder.drain()
            container.deliver("a")
            #expect(container.pendingDictSubscriptions.isEmpty, "\(name)")
            #expect(container.recorder.drain() == [.subscriptionsRemove("a")], "\(name)")
        }
    }

    @Test("A container that stopped watching keeps its pages when their source leaves, until a restore watches again")
    func stoppedContainerChangesNothing() {
        for (name, container) in fixedHarnesses({ Fixtures.world([.notLoaded, .loaded]) }) {
            container.viewDidLoad(target: .compact)
            let page = TestPage.pending(word: "w1", dictId: "a", dictName: "A")
            container.pushArticle(page, animated: false)
            deliverAll(container)
            container.stopWatchingDictionaries()
            #expect(container.pendingDictSubscriptions.isEmpty, "\(name)")

            container.world.remove("a")
            _ = container.recorder.drain()
            deliverAll(container)
            #expect(container.articles == [page], "\(name)")
            #expect(container.recorder.drain().isEmpty, "\(name)")

            // The transfer back restores the pages and watches again; the
            // page was pushed, so it stays and says its source is not imported.
            container.restoreArticles([page], currentIndex: 0)
            #expect(container.pendingDictSubscriptions == ["a": .watch(nil)], "\(name)")
            deliverAll(container)
            var gone = page
            gone.contentState = .unavailable
            #expect(container.articles == [gone], "\(name)")
        }
    }

    // MARK: A link to an open page that shows nothing

    @Test("A link to an open missing page whose listed source now has the word fills it at the front")
    func linkRetriesAMissingPage() {
        for (name, container) in fixedHarnesses({ Fixtures.world([.loaded, .loaded]) }) {
            container.viewDidLoad(target: .compact)
            let other = TestPage(word: "w3", dictId: "b", dictName: "B", contentState: .loaded(html: "b3"))
            let gone = TestPage(word: "w1", dictId: "a", dictName: "A", contentState: .notFound)
            container.restoreArticles([other, gone], currentIndex: 1)
            _ = container.recorder.drain()

            container.handleEntryLink(word: "w1", fragment: nil, dictId: "a")
            let filled = TestPage(word: "w1", dictId: "a", dictName: "A", contentState: .loaded(html: "a1"))
            #expect(container.articles == [filled, other], "\(name)")
            #expect(container.currentCompactIndex == 0, "\(name)")
            #expect(container.pendingDictSubscriptions.isEmpty, "\(name)")
            #expect(container.recorder.drain().last == .history("w1"), "\(name)")
        }
    }

    @Test("A retry that a fallback finds under another key leaves only that key's page")
    func linkRetryUnderAFallbackKey() {
        for (name, container) in fixedHarnesses({ Fixtures.world([.loaded]) }) {
            container.viewDidLoad(target: .compact)
            let gone = TestPage(word: "w2", dictId: "a", dictName: "A", contentState: .notFound)
            let key = TestPage(word: "w1", dictId: "a", dictName: "A", contentState: .loaded(html: "old"))
            let other = TestPage(word: "w3", dictId: "a", dictName: "A", contentState: .loaded(html: "a3"))
            container.restoreArticles([other, gone, key], currentIndex: 2)
            _ = container.recorder.drain()

            container.handleEntryLink(word: "w2", fragment: nil, dictId: "a")
            let found = TestPage(
                word: "w1", dictId: "a", dictName: "A", contentState: .loaded(html: "a1"), resolvedFrom: "w2")
            #expect(container.articles == [found, other], "\(name)")
            #expect(container.currentCompactIndex == 0, "\(name)")
            #expect(container.recorder.drain().last == .history("w1"), "\(name)")
        }
    }

    @Test("A link to an open missing page whose source left moves it to the front unchanged")
    func linkMovesAMissingPageOfAnUnlistedSource() {
        // The library has been read and nothing expects the source.
        for (name, container) in fixedHarnesses({ Fixtures.world([.loaded, .loaded], listed: true, expected: []) }) {
            container.viewDidLoad(target: .regular)
            let other = TestPage(word: "w3", dictId: "b", dictName: "B", contentState: .loaded(html: "b3"))
            let gone = TestPage(word: "w1", dictId: "a", dictName: "A", contentState: .notFound)
            container.restoreArticles([other, gone], currentIndex: 0)
            container.world.remove("a")
            _ = container.recorder.drain()

            container.handleEntryLink(word: "w1", fragment: nil, dictId: "a")
            #expect(container.articles == [gone, other], "\(name)")
            #expect(container.pendingDictSubscriptions.isEmpty, "\(name)")
            #expect(!container.recorder.drain().contains(.subscribe("a")), "\(name)")
        }
    }

    @Test("A link to an open waiting page whose watch is gone arms one, and a later load fills the page")
    func linkArmsAWaitingPage() {
        for (name, container) in fixedHarnesses({ Fixtures.world([.notLoaded]) }) {
            container.viewDidLoad(target: .compact)
            let other = TestPage(word: "w3", dictId: "a", dictName: "A", contentState: .loaded(html: "a3"))
            let page = TestPage.pending(word: "w1", dictId: "a", dictName: "A")
            container.restoreArticles([other, page], currentIndex: 0)
            container.pendingDictSubscriptions.removeAll()

            container.handleEntryLink(word: "w1", fragment: nil, dictId: "a")
            #expect(container.articles == [page, other], "\(name)")
            #expect(container.pendingDictSubscriptions == ["a": .watch(nil)], "\(name)")

            deliverAll(container)
            container.world.finishLoading("a")
            deliverAll(container)
            let filled = TestPage(word: "w1", dictId: "a", dictName: "A", contentState: .loaded(html: "a1"))
            #expect(container.articles == [filled, other], "\(name)")
            #expect(container.pendingDictSubscriptions.isEmpty, "\(name)")
        }
    }

    // MARK: A page whose source is not imported

    @Test("Pushing a waiting page over an open not-imported page takes the newcomer and watches its source")
    func pushReplacesAnUnavailablePage() {
        for (name, container) in fixedHarnesses({ Fixtures.world([.notLoaded, .loaded]) }) {
            container.viewDidLoad(target: .regular)
            let other = TestPage(word: "w3", dictId: "b", dictName: "B", contentState: .loaded(html: "b3"))
            let gone = TestPage(word: "w1", dictId: "a", dictName: "A", contentState: .unavailable)
            container.restoreArticles([other, gone], currentIndex: 0)
            #expect(container.pendingDictSubscriptions.isEmpty, "\(name)")

            let page = TestPage.pending(word: "w1", dictId: "a", dictName: "A")
            container.pushArticle(page, animated: false)
            #expect(container.articles == [page, other], "\(name)")
            #expect(container.pendingDictSubscriptions == ["a": .watch(nil)], "\(name)")

            deliverAll(container)
            container.world.finishLoading("a")
            deliverAll(container)
            let filled = TestPage(word: "w1", dictId: "a", dictName: "A", contentState: .loaded(html: "a1"))
            #expect(container.articles == [filled, other], "\(name)")
            #expect(container.pendingDictSubscriptions.isEmpty, "\(name)")
        }
    }

    // MARK: A missing source is judged once the library has been read

    @Test("With the library read and no source listed, a link to an unknown id ends its wait: the page says not imported")
    func linkToAnUnknownIDInAnEmptyListedWorld() {
        for (name, container) in fixedHarnesses({ World(sources: [], listed: true) }) {
            container.viewDidLoad(target: .compact)
            container.handleEntryLink(word: "w1", fragment: nil, dictId: "a")
            let page = TestPage.pending(word: "w1", dictId: "a", dictName: "a")
            #expect(container.articles == [page], "\(name)")
            #expect(container.pendingDictSubscriptions == ["a": .watch(nil)], "\(name)")
            _ = container.recorder.drain()
            deliverAll(container)
            var gone = page
            gone.contentState = .unavailable
            #expect(container.articles == [gone], "\(name)")
            #expect(container.pendingDictSubscriptions.isEmpty, "\(name)")
            let events = container.recorder.drain()
            #expect(events.contains(.log(.notImported(word: "w1", dictId: "a"))), "\(name)")
            #expect(!events.contains(.emptied), "\(name)")
        }
    }

    @Test("Before the library is read, a page of a missing source waits")
    func pageWaitsUntilTheLibraryIsRead() {
        for (name, container) in fixedHarnesses({ World(sources: [], listed: false) }) {
            container.viewDidLoad(target: .compact)
            container.handleEntryLink(word: "w1", fragment: nil, dictId: "a")
            let page = TestPage.pending(word: "w1", dictId: "a", dictName: "a")
            deliverAll(container)
            #expect(container.articles == [page], "\(name)")
            #expect(container.pendingDictSubscriptions == ["a": .watch(nil)], "\(name)")
        }
    }

    @Test("A page of a missing but expected source waits, then fills when the source appears and loads")
    func expectedSourceFillsItsPage() {
        for (name, container) in fixedHarnesses({ Fixtures.world([.absent, .loaded], expected: ["a"]) }) {
            container.viewDidLoad(target: .regular)
            let page = TestPage.pending(word: "w1", dictId: "a", dictName: "A")
            container.pushArticle(page, animated: false)
            deliverAll(container)
            #expect(container.articles == [page], "\(name)")
            #expect(container.pendingDictSubscriptions == ["a": .watch(nil)], "\(name)")

            container.world.appear("a")
            deliverAll(container)
            #expect(container.articles == [page], "\(name)")
            #expect(container.pendingDictSubscriptions == ["a": .watch(container.world.dict(id: "a"))], "\(name)")

            container.world.finishLoading("a")
            deliverAll(container)
            let filled = TestPage(word: "w1", dictId: "a", dictName: "A", contentState: .loaded(html: "a1"))
            #expect(container.articles == [filled], "\(name)")
            #expect(container.pendingDictSubscriptions.isEmpty, "\(name)")
        }
    }

    @Test("A page of an expected source ends its wait when the records stop expecting it")
    func expectationDroppedEndsTheWait() {
        for (name, container) in fixedHarnesses({ Fixtures.world([.absent, .loaded], expected: ["a"]) }) {
            container.viewDidLoad(target: .regular)
            let kept = TestPage(word: "w3", dictId: "b", dictName: "B", contentState: .loaded(html: "b3"))
            let page = TestPage.pending(word: "w1", dictId: "a", dictName: "A")
            container.pushArticle(kept, animated: false)
            container.pushArticle(page, animated: false)
            deliverAll(container)
            #expect(container.articles == [page, kept], "\(name)")

            // A record that goes too large to sync, or is deleted.
            container.world.expected = []
            _ = container.recorder.drain()
            container.deliver("a")
            var gone = page
            gone.contentState = .unavailable
            #expect(container.articles == [gone, kept], "\(name)")
            #expect(container.pendingDictSubscriptions.isEmpty, "\(name)")
            let events = container.recorder.drain()
            #expect(events.contains(.log(.notImported(word: "w1", dictId: "a"))), "\(name)")
            #expect(!events.contains(.emptied), "\(name)")
        }
    }

    @Test("A link to an open missing page of a missing but expected source retries it; the page waits, then fills")
    func linkRetriesAMissingPageOfAnExpectedSource() {
        for (name, container) in fixedHarnesses({ Fixtures.world([.absent, .loaded], expected: ["a"]) }) {
            container.viewDidLoad(target: .compact)
            let other = TestPage(word: "w3", dictId: "b", dictName: "B", contentState: .loaded(html: "b3"))
            let gone = TestPage(word: "w1", dictId: "a", dictName: "A", contentState: .notFound)
            container.restoreArticles([other, gone], currentIndex: 1)
            _ = container.recorder.drain()

            container.handleEntryLink(word: "w1", fragment: nil, dictId: "a")
            // Named after the open page, since the source is not listed.
            let retried = TestPage.pending(word: "w1", dictId: "a", dictName: "A")
            #expect(container.articles == [retried, other], "\(name)")
            #expect(container.pendingDictSubscriptions == ["a": .watch(nil)], "\(name)")
            deliverAll(container)
            #expect(container.articles == [retried, other], "\(name)")

            container.world.appear("a")
            container.world.finishLoading("a")
            deliverAll(container)
            let filled = TestPage(word: "w1", dictId: "a", dictName: "A", contentState: .loaded(html: "a1"))
            #expect(container.articles == [filled, other], "\(name)")
            #expect(container.pendingDictSubscriptions.isEmpty, "\(name)")
        }
    }

    @Test("A link to an open missing page before the library is read retries it; once the library is read the page says not imported")
    func linkRetriesAMissingPageBeforeTheLibraryIsRead() {
        for (name, container) in fixedHarnesses({ Fixtures.world([.absent, .absent, .absent], listed: false) }) {
            container.viewDidLoad(target: .compact)
            let gone = TestPage(word: "w1", dictId: "a", dictName: "A", contentState: .notFound)
            container.restoreArticles([gone], currentIndex: 0)
            _ = container.recorder.drain()

            container.handleEntryLink(word: "w1", fragment: nil, dictId: "a")
            // Named after the open page, since the source is not listed.
            let retried = TestPage.pending(word: "w1", dictId: "a", dictName: "A")
            #expect(container.articles == [retried], "\(name)")
            deliverAll(container)
            #expect(container.articles == [retried], "\(name)")
            #expect(container.pendingDictSubscriptions == ["a": .watch(nil)], "\(name)")

            // The retried page is opened by the link.
            container.world.listed = true
            _ = container.recorder.drain()
            deliverAll(container)
            var unavailable = retried
            unavailable.contentState = .unavailable
            #expect(container.articles == [unavailable], "\(name)")
            #expect(container.articles.map(\.origin) == [.opened], "\(name)")
            #expect(container.pendingDictSubscriptions.isEmpty, "\(name)")
            #expect(!container.recorder.drain().contains(.emptied), "\(name)")
        }
    }

    // MARK: A page the user opened stays when its source is gone

    @Test("A waiting page opened in this session stays, marked not imported, when its source is gone")
    func goneSourceKeepsAnOpenedPage() {
        let worlds: [(label: String, world: () -> World)] = [
            ("no source listed", { World(sources: [], listed: true) }),
            ("another source listed", { Fixtures.world([.absent, .loaded]) }),
        ]
        for (label, world) in worlds {
            for (name, container) in fixedHarnesses(world) {
                container.viewDidLoad(target: .compact)
                let page = TestPage.pending(word: "w1", dictId: "a", dictName: "A")
                container.pushArticle(page, animated: false)
                _ = container.recorder.drain()

                container.deliver("a")
                var gone = page
                gone.contentState = .unavailable
                #expect(container.articles == [gone], "\(name), \(label)")
                #expect(container.articles.map(\.origin) == [.opened], "\(name), \(label)")
                #expect(container.pendingDictSubscriptions.isEmpty, "\(name), \(label)")
                let events = container.recorder.drain()
                #expect(events.contains(.log(.notImported(word: "w1", dictId: "a"))), "\(name), \(label)")
                #expect(!events.contains(.emptied), "\(name), \(label)")
            }
        }
    }

    @Test("A waiting page restored from the saved scene is removed when its source is gone")
    func goneSourceClosesARestoredPage() {
        for (name, container) in fixedHarnesses({ Fixtures.world([.absent, .loaded]) }) {
            let page = TestPage.pending(word: "w1", dictId: "a", dictName: "A", origin: .restored)
            container.preloadArticle(page)
            container.viewDidLoad(target: .compact)
            _ = container.recorder.drain()

            container.deliver("a")
            #expect(container.articles.isEmpty, "\(name)")
            #expect(container.pendingDictSubscriptions.isEmpty, "\(name)")
            let events = container.recorder.drain()
            #expect(events.contains(.log(.orphan(word: "w1", dictId: "a"))), "\(name)")
            #expect(!events.contains(.log(.notImported(word: "w1", dictId: "a"))), "\(name)")
            #expect(events.contains(.emptied), "\(name)")
        }
    }

    @Test("Of two waiting pages of a gone source, the opened one is marked and the restored one removed")
    func goneSourceSortsPagesByOrigin() {
        for (name, container) in fixedHarnesses({ Fixtures.world([.absent, .loaded]) }) {
            container.viewDidLoad(target: .compact)
            let first = TestPage(word: "w1", dictId: "b", dictName: "B", contentState: .loaded(html: "b1"))
            let restored = TestPage.pending(word: "w1", dictId: "a", dictName: "A", origin: .restored)
            let opened = TestPage.pending(word: "w3", dictId: "a", dictName: "A")
            let last = TestPage(word: "w3", dictId: "b", dictName: "B", contentState: .loaded(html: "b3"))
            container.restoreArticles([first, restored, opened, last], currentIndex: 3)
            _ = container.recorder.drain()

            deliverAll(container)
            var gone = opened
            gone.contentState = .unavailable
            #expect(container.articles == [first, gone, last], "\(name)")
            #expect(container.articles.map(\.origin) == [.opened, .opened, .opened], "\(name)")
            // Still on the page that was current.
            #expect(container.currentCompactIndex == 2, "\(name)")
            #expect(container.pendingDictSubscriptions.isEmpty, "\(name)")
            let events = container.recorder.drain()
            #expect(events.contains(.log(.notImported(word: "w3", dictId: "a"))), "\(name)")
            #expect(events.contains(.log(.orphan(word: "w1", dictId: "a"))), "\(name)")
            #expect(!events.contains(.emptied), "\(name)")
        }
    }

    @Test("A restored waiting page the user asks for again counts as opened, so it stays when its source is gone")
    func reopenedRestoredPageStays() {
        // Re-pushed with a waiting newcomer: the open page is kept.
        for (name, container) in fixedHarnesses({ Fixtures.world([.notLoaded, .loaded]) }) {
            let page = TestPage.pending(word: "w1", dictId: "a", dictName: "A", origin: .restored)
            container.preloadArticle(page)
            container.viewDidLoad(target: .compact)
            deliverAll(container)
            container.pushArticle(TestPage.pending(word: "w1", dictId: "a", dictName: "A"), animated: false)
            #expect(container.articles == [page], "\(name) after a re-push")
            #expect(container.articles.map(\.origin) == [.opened], "\(name) after a re-push")

            container.world.remove("a")
            deliverAll(container)
            var gone = page
            gone.contentState = .unavailable
            #expect(container.articles == [gone], "\(name) after a re-push")
        }
        // Moved to the front by a link.
        for (name, container) in fixedHarnesses({ Fixtures.world([.notLoaded, .loaded]) }) {
            container.viewDidLoad(target: .compact)
            let other = TestPage(word: "w3", dictId: "b", dictName: "B", contentState: .loaded(html: "b3"))
            let page = TestPage.pending(word: "w1", dictId: "a", dictName: "A", origin: .restored)
            container.restoreArticles([other, page], currentIndex: 0)
            deliverAll(container)
            container.handleEntryLink(word: "w1", fragment: nil, dictId: "a")
            #expect(container.articles == [page, other], "\(name) after a link")
            #expect(container.articles.map(\.origin) == [.opened, .opened], "\(name) after a link")

            container.world.remove("a")
            deliverAll(container)
            var gone = page
            gone.contentState = .unavailable
            #expect(container.articles == [gone, other], "\(name) after a link")
        }
    }

    @Test("A page keeps its origin across a layout transfer: restored closes and opened stays when its source is gone")
    func originSurvivesATransfer() {
        let makers: [(name: String, make: (World) -> any Container)] = [
            ("Reference", { Reference(fixes: Fix.landed, world: $0, limit: 10) }),
            ("Rewired", { Rewired(world: $0, limit: 10) }),
        ]
        for (name, make) in makers {
            for origin in [TestPage.Origin.restored, .opened] {
                // The two containers of one window share the service.
                let world = Fixtures.world([.notLoaded, .loaded])
                let left = make(world)
                let right = make(world)
                left.viewDidLoad(target: .regular)
                right.viewDidLoad(target: .compact)
                let page = TestPage.pending(word: "w1", dictId: "a", dictName: "A", origin: origin)
                if origin == .restored {
                    left.preloadArticle(page)
                } else {
                    left.pushArticle(page, animated: false)
                }
                deliverAll(left)
                right.restoreArticles(left.articles, currentIndex: 0)
                left.stopWatchingDictionaries()
                #expect(right.articles.map(\.origin) == [origin], "\(name), \(origin)")

                world.remove("a")
                _ = right.recorder.drain()
                deliverAll(left)
                deliverAll(right)
                #expect(left.articles == [page], "\(name), \(origin): the container left behind")
                if origin == .restored {
                    #expect(right.articles.isEmpty, "\(name), \(origin)")
                    #expect(right.recorder.drain().contains(.emptied), "\(name), \(origin)")
                } else {
                    var gone = page
                    gone.contentState = .unavailable
                    #expect(right.articles == [gone], "\(name), \(origin)")
                    #expect(right.articles.map(\.origin) == [.opened], "\(name), \(origin)")
                }
            }
        }
    }

    @Test("Re-pushing a not-imported page looks it up again: filled when the source is back, not imported again otherwise")
    func repushRetriesAnUnavailablePage() {
        let gone = TestPage(word: "w1", dictId: "a", dictName: "A", contentState: .unavailable)
        let other = TestPage(word: "w3", dictId: "b", dictName: "B", contentState: .loaded(html: "b3"))
        // The source is back and loaded.
        for (name, container) in fixedHarnesses({ Fixtures.world([.absent, .loaded]) }) {
            container.viewDidLoad(target: .regular)
            container.restoreArticles([other, gone], currentIndex: 0)
            container.world.appear("a")
            container.world.finishLoading("a")
            container.pushArticle(TestPage.pending(word: "w1", dictId: "a", dictName: "A"), animated: false)
            deliverAll(container)
            let filled = TestPage(word: "w1", dictId: "a", dictName: "A", contentState: .loaded(html: "a1"))
            #expect(container.articles == [filled, other], "\(name) with the source back")
            #expect(container.pendingDictSubscriptions.isEmpty, "\(name) with the source back")
        }
        // The source is still gone.
        for (name, container) in fixedHarnesses({ Fixtures.world([.absent, .loaded]) }) {
            container.viewDidLoad(target: .regular)
            container.restoreArticles([other, gone], currentIndex: 0)
            let page = TestPage.pending(word: "w1", dictId: "a", dictName: "A")
            container.pushArticle(page, animated: false)
            #expect(container.articles == [page, other], "\(name) with the source gone")
            container.deliver("a")
            #expect(container.articles == [gone, other], "\(name) with the source gone")
            #expect(container.pendingDictSubscriptions.isEmpty, "\(name) with the source gone")
        }
    }

    @Test("A link to an open not-imported page always looks it up again")
    func linkRetriesAnUnavailablePage() {
        let other = TestPage(word: "w3", dictId: "b", dictName: "B", contentState: .loaded(html: "b3"))
        // The source is listed and loaded: filled at the front.
        for (name, container) in fixedHarnesses({ Fixtures.world([.loaded, .loaded]) }) {
            container.viewDidLoad(target: .compact)
            let gone = TestPage(word: "w1", dictId: "a", dictName: "A", contentState: .unavailable)
            container.restoreArticles([other, gone], currentIndex: 1)
            container.handleEntryLink(word: "w1", fragment: nil, dictId: "a")
            let filled = TestPage(word: "w1", dictId: "a", dictName: "A", contentState: .loaded(html: "a1"))
            #expect(container.articles == [filled, other], "\(name) with the source listed")
            #expect(container.currentCompactIndex == 0, "\(name) with the source listed")
        }
        // The source is missing but expected: the page waits, then fills.
        for (name, container) in fixedHarnesses({ Fixtures.world([.absent, .loaded], expected: ["a"]) }) {
            container.viewDidLoad(target: .compact)
            let gone = TestPage(word: "w1", dictId: "a", dictName: "A", contentState: .unavailable)
            container.restoreArticles([other, gone], currentIndex: 1)
            container.handleEntryLink(word: "w1", fragment: nil, dictId: "a")
            let retried = TestPage.pending(word: "w1", dictId: "a", dictName: "A")
            #expect(container.articles == [retried, other], "\(name) with the source expected")
            deliverAll(container)
            #expect(container.articles == [retried, other], "\(name) with the source expected")
            container.world.appear("a")
            container.world.finishLoading("a")
            deliverAll(container)
            let filled = TestPage(word: "w1", dictId: "a", dictName: "A", contentState: .loaded(html: "a1"))
            #expect(container.articles == [filled, other], "\(name) with the source expected")
            #expect(container.pendingDictSubscriptions.isEmpty, "\(name) with the source expected")
        }
        // The source is missing and not expected: one check later the page
        // is not imported again, at the front and opened.
        for (name, container) in fixedHarnesses({ Fixtures.world([.absent, .loaded]) }) {
            container.viewDidLoad(target: .compact)
            let gone = TestPage(word: "w1", dictId: "a", dictName: "A", contentState: .unavailable, origin: .restored)
            container.restoreArticles([other, gone], currentIndex: 1)
            _ = container.recorder.drain()
            container.handleEntryLink(word: "w1", fragment: nil, dictId: "a")
            let retried = TestPage.pending(word: "w1", dictId: "a", dictName: "A")
            #expect(container.articles == [retried, other], "\(name) with the source gone")
            #expect(container.pendingDictSubscriptions == ["a": .watch(nil)], "\(name) with the source gone")
            container.deliver("a")
            #expect(container.articles == [gone, other], "\(name) with the source gone")
            #expect(container.articles.map(\.origin) == [.opened, .opened], "\(name) with the source gone")
            #expect(container.pendingDictSubscriptions.isEmpty, "\(name) with the source gone")
            #expect(!container.recorder.drain().contains(.emptied), "\(name) with the source gone")
        }
    }

    @Test("Closing and preloading compare pages without their origin")
    func originTakesNoPartInEquality() {
        for (name, container) in fixedHarnesses({ Fixtures.world([.notLoaded]) }) {
            container.viewDidLoad(target: .compact)
            let page = TestPage.pending(word: "w1", dictId: "a", dictName: "A", origin: .restored)
            container.preloadArticle(page)
            var copy = page
            copy.origin = .opened
            container.preloadArticle(copy)
            #expect(container.articles.map(\.origin) == [.restored], "\(name): the copy is refused")
            container.closeArticle(copy)
            #expect(container.articles.isEmpty, "\(name): the copy closes the page")
        }
    }

    @Test("A link into a source that is not listed names the new page after an open page of that source")
    func linkNamesAPageOfAnUnlistedSource() {
        for (name, container) in fixedHarnesses({ Fixtures.world([.absent, .loaded, .absent]) }) {
            container.viewDidLoad(target: .compact)
            let open = TestPage(word: "w1", dictId: "a", dictName: "Named", contentState: .loaded(html: "a1"))
            container.restoreArticles([open], currentIndex: 0)
            container.handleEntryLink(word: "w3", fragment: nil, dictId: "a")
            #expect(container.articles.first == TestPage.pending(word: "w3", dictId: "a", dictName: "Named"), "\(name)")
            // With no open page of the source, the id is all there is.
            container.handleEntryLink(word: "w3", fragment: nil, dictId: "c")
            #expect(container.articles.first == TestPage.pending(word: "w3", dictId: "c", dictName: "c"), "\(name)")
        }
    }

    // MARK: A source that fails

    @Test("Every waiting page of a failed source is marked failed in place, whatever its origin")
    func failedSourceMarksItsPages() {
        for (name, container) in fixedHarnesses({ Fixtures.world([.notLoaded, .loaded]) }) {
            container.viewDidLoad(target: .compact)
            let other = TestPage(word: "w3", dictId: "b", dictName: "B", contentState: .loaded(html: "b3"))
            container.restoreArticles([other], currentIndex: 0)
            let opened = TestPage.pending(word: "w1", dictId: "a", dictName: "A")
            container.pushArticle(opened, animated: false)
            let restored = TestPage.pending(word: "w3", dictId: "a", dictName: "A", origin: .restored)
            container.preloadArticle(restored)
            deliverAll(container)
            #expect(container.articles == [opened, other, restored], "\(name)")
            container.userDidSwipe(to: 2)
            let index = container.currentCompactIndex

            container.world.fail("a")
            _ = container.recorder.drain()
            container.deliver("a")
            var openedFailed = opened
            openedFailed.contentState = .failed
            var restoredFailed = restored
            restoredFailed.contentState = .failed
            #expect(container.articles == [openedFailed, other, restoredFailed], "\(name)")
            #expect(container.articles.map(\.origin) == [.opened, .opened, .restored], "\(name)")
            #expect(container.currentCompactIndex == index, "\(name)")
            #expect(container.pendingDictSubscriptions.isEmpty, "\(name)")
            let events = container.recorder.drain()
            #expect(events.contains(.log(.loadFailed(word: "w1", dictId: "a"))), "\(name)")
            #expect(events.contains(.log(.loadFailed(word: "w3", dictId: "a"))), "\(name)")
            #expect(!events.contains(.emptied), "\(name)")
        }
    }

    @Test("Re-opening a failed page looks it up again: failed again while the source fails, filled once a new object loads")
    func reopeningAFailedPageRetries() {
        for (name, container) in fixedHarnesses({ Fixtures.world([.notLoaded]) }) {
            container.viewDidLoad(target: .compact)
            let page = TestPage.pending(word: "w1", dictId: "a", dictName: "A")
            container.pushArticle(page, animated: false)
            deliverAll(container)
            container.world.fail("a")
            deliverAll(container)
            var failed = page
            failed.contentState = .failed
            #expect(container.articles == [failed], "\(name)")

            // A re-push with a waiting newcomer takes the newcomer and watches.
            _ = container.recorder.drain()
            container.pushArticle(page, animated: false)
            #expect(container.articles == [page], "\(name) after a re-push")
            #expect(container.recorder.drain().contains(.armed("a")), "\(name) after a re-push")
            deliverAll(container)
            #expect(container.articles == [failed], "\(name) after a re-push")

            // A link to it while its source is listed looks it up again too.
            container.handleEntryLink(word: "w1", fragment: nil, dictId: "a")
            #expect(container.articles == [page], "\(name) after a link")
            deliverAll(container)
            #expect(container.articles == [failed], "\(name) after a link")

            // A new object of the source loads: a re-push fills the page.
            container.world.replace("a")
            container.world.finishLoading("a")
            container.pushArticle(page, animated: false)
            deliverAll(container)
            let entry = container.world.dict(id: "a")!.entries["w1"]!
            #expect(container.articles == [page.filled(with: entry)], "\(name) after a new object loaded")
            #expect(container.pendingDictSubscriptions.isEmpty, "\(name)")
        }
    }

    // MARK: The sequence sweep

    @Test("Reference and Rewired agree after every operation of 800 generated scripts, and every wrong rule is noticed")
    func sequenceSweep() {
        let result = sweep(rounds: 800, seed: 0x5EED_0F_09E2_7A6E, verbose: true, mutations: Mutation.allCases)

        #expect(result.comparisons == result.operations)
        #expect(result.operations >= 800 * 12)
        for name in Coverage.required {
            #expect(result.coverage.counts[name, default: 0] > 0, "no generated input reached \(name)")
        }
        #expect(Set(result.coverage.counts.keys).isSubset(of: Set(Coverage.required)))
        // The one known difference in which children exist is reached, not
        // only allowed.
        #expect(result.closeMissCreatedRegularEarly > 0, "no generated input reached close miss created the regular child early")
        #expect(result.quiescentPoints > 0, "the quiescence invariant was never asserted")

        #expect(Mutation.allCases.count == 18)
        // The early return of removeOrphanedArticles for no match is met when
        // every waiting page of a gone source was opened and is marked
        // instead.
        for mutation in Mutation.allCases {
            #expect(
                result.noticedAgainstReference[mutation, default: 0] > 0,
                "\(mutation.rawValue) never differs from the faithful Reference")
            #expect(
                result.noticedAgainstRewired[mutation, default: 0] > 0,
                "\(mutation.rawValue) never differs from Rewired")
        }
    }

    @Test("Reference and Rewired agree in a build that does not evaluate log messages")
    func sequenceSweepWithoutLogMessages() {
        // The log messages of restoreArticles and updateChildForTraits read
        // the lazy children. Without them fewer children exist early, so
        // the close of a page that is not open is the first to create the
        // regular child more often.
        let result = sweep(rounds: 300, seed: 0x0D1E_7B01_1D00, verbose: false, mutations: [])
        #expect(result.comparisons == result.operations)
        #expect(result.operations >= 300 * 12)
        #expect(result.closeMissCreatedRegularEarly > 0)
        #expect(result.coverage.counts["close: miss before any child exists", default: 0] > 0)
    }
}
