import Combine
import Foundation
import Testing
import PadReaderCore
@testable import PadReaderUI

/// An independent restatement of the waiting-page rules, written against
/// the framework's types, that WaitingPages must match.
///
/// The restatement asks for content inside the resolver, in one pass, and
/// builds the filled pages itself; WaitingPages reads every answer first
/// and then applies them. Every case runs both sides from the same list
/// with the same decision on one source, collects the log lines as a page
/// container collects them, and compares the pages with their titles and
/// origins, the current index, the change flag, the lines and whether the
/// list was left empty.
@MainActor
@Suite
struct WaitingPagesEquivalenceTests {

    // MARK: - The world

    /// Source `"s"` is ready and holds `"a"` and `"b"`; `"A"` is a loose
    /// match for `"a"`, and any other key is missing. Source `"t"` holds
    /// nothing and is never decided.
    @MainActor
    final class World: PageContentProvider {

        /// What `"s"` has under a key: the key found, its title, its body,
        /// and whether the match was loose.
        struct Found {
            let key: String
            let title: String
            let html: String
            let loose: Bool
        }

        nonisolated static func find(_ key: String, in sourceID: String) -> Found? {
            guard sourceID == "s" else { return nil }
            switch key {
            case "a": return Found(key: "a", title: "Title a", html: "<a>", loose: false)
            case "b": return Found(key: "b", title: "Title b", html: "<b>", loose: false)
            case "A": return Found(key: "a", title: "Title a", html: "<a>", loose: true)
            default: return nil
            }
        }

        func listedSource(_ sourceID: String) -> ListedSource? {
            sourceID == "s" ? ListedSource(title: "S", instance: 1, readiness: .ready) : nil
        }

        func isSourceExpected(_ sourceID: String) -> Bool {
            false
        }

        var libraryChanges: AnyPublisher<Void, Never> {
            Empty().eraseToAnyPublisher()
        }

        func sourceChanges(of sourceID: String) -> AnyPublisher<Void, Never> {
            Empty().eraseToAnyPublisher()
        }

        func pageContent(for entry: EntryReference) -> PageLookupResult? {
            guard entry.sourceID == "s" else { return nil }
            guard let found = Self.find(entry.key, in: entry.sourceID) else {
                return PageLookupResult(entry: entry, content: .notFound)
            }
            let content = PageContent.loaded(html: found.html, css: nil)
            guard found.loose else {
                return PageLookupResult(entry: entry, title: found.title, content: content)
            }
            return PageLookupResult(entry: EntryReference(sourceID: entry.sourceID, key: found.key),
                                    title: found.title, content: content, resolvedFrom: entry.key)
        }

        func resolveSelection(_ text: String, inSource sourceID: String) -> PageLookupResult? {
            nil
        }
    }

    // MARK: - Cases

    /// What one decision did, on either side.
    struct Record: Equatable {
        let pages: [PageItem]
        let titles: [String?]
        let origins: [PageOrigin]
        let currentIndex: Int
        let changed: Bool
        let lines: [String]
        let emptied: Bool

        init(_ list: OpenPages<PageItem>, changed: Bool, lines: [String], emptied: Bool) {
            pages = list.pages
            titles = list.pages.map(\.title)
            origins = list.pages.map(\.origin)
            currentIndex = list.currentIndex
            self.changed = changed
            self.lines = lines
            self.emptied = emptied
        }
    }

    /// How often the restatement took each of its branches.
    struct BranchCounts {
        var fillSkippedOtherSource = 0
        var fillInPlace = 0
        var fillUnderNewID = 0
        var fillDropped = 0
        var fillMissing = 0
        var fillUnchanged = 0
        var fillIndexMoved = 0
        var failedMarked = 0
        var failedUnchanged = 0
        var goneMarkedOpened = 0
        var goneSkippedRestored = 0
        var goneOrphanRemoved = 0
        var goneEmptied = 0
        var goneIndexLimited = 0
        var goneUnchanged = 0

        var all: [(String, Int)] {
            [("fill: page of another source skipped", fillSkippedOtherSource),
             ("fill: filled in place", fillInPlace),
             ("fill: filled under a new id", fillUnderNewID),
             ("fill: dropped", fillDropped),
             ("fill: marked missing", fillMissing),
             ("fill: nothing changed", fillUnchanged),
             ("fill: index moved", fillIndexMoved),
             ("failed: marked", failedMarked),
             ("failed: nothing changed", failedUnchanged),
             ("gone: opened page marked", goneMarkedOpened),
             ("gone: restored page left for removal", goneSkippedRestored),
             ("gone: orphan removed", goneOrphanRemoved),
             ("gone: list emptied", goneEmptied),
             ("gone: index limited", goneIndexLimited),
             ("gone: nothing changed", goneUnchanged)]
        }
    }

    /// The ten pages lists are made of.
    static let pool: [PageItem] = {
        func page(_ sourceID: String, _ key: String, _ content: PageContent = .pending,
                  _ origin: PageOrigin = .opened) -> PageItem {
            PageItem(entry: EntryReference(sourceID: sourceID, key: key),
                     sourceTitle: sourceID.uppercased(), content: content, origin: origin)
        }
        return [page("s", "a"), page("s", "a", .pending, .restored),
                page("s", "A"), page("s", "A", .pending, .restored),
                page("s", "c"), page("s", "c", .pending, .restored),
                page("s", "a", .loaded(html: "<old a>", css: nil)),
                page("s", "c", .notFound, .restored),
                page("t", "a"), page("t", "b", .pending, .restored)]
    }()

    /// Every ordered list of up to three pages from the pool.
    static let lists: [[PageItem]] = {
        var lists: [[PageItem]] = [[]]
        for first in pool {
            lists.append([first])
            for second in pool {
                lists.append([first, second])
                for third in pool { lists.append([first, second, third]) }
            }
        }
        return lists
    }()

    static let indices = [0, 2]

    static let actions: [PendingPageSource.Action] = [.resolve, .giveUp, .sourceGone]

    static let sourceID = "s"

    // MARK: - Reference

    nonisolated static func referenceWaits(_ page: PageItem) -> Bool {
        if case .pending = page.content { return true }
        return false
    }

    /// The page with what the source found: under the key found and
    /// labelled with the key asked for after a loose match, filled in
    /// place otherwise.
    nonisolated static func referenceFilled(_ page: PageItem, _ found: World.Found) -> PageItem {
        let content = PageContent.loaded(html: found.html, css: nil)
        guard !found.loose else {
            return PageItem(entry: EntryReference(sourceID: page.entry.sourceID, key: found.key),
                            sourceTitle: page.sourceTitle, title: found.title, content: content,
                            resolvedFrom: page.entry.key, origin: page.origin)
        }
        var filled = page
        filled.content = content
        filled.title = found.title
        return filled
    }

    typealias Step = PendingPageResolution.Step<PageItem>

    /// What a fill step did, for the branch counters.
    enum StepKind {
        case dropped, filledInPlace, filledUnderNewID, missing
    }

    /// The line a fill step is logged with, and what the step did.
    nonisolated static func referenceLine(_ step: Step, sourceID: String) -> (String, StepKind) {
        switch step {
        case .dropped(_, let pending, let resolved):
            return ("Waiting page \(pending.entry.key) found \(resolved.entry.key), already shown; dropped",
                    .dropped)
        case .filled(_, let pending, let page):
            return ("Loaded waiting page: \(pending.entry.key) from \(sourceID)",
                    pending.id == page.id ? .filledInPlace : .filledUnderNewID)
        case .markedMissing(_, let pending):
            return ("Key not found: \(pending.entry.key) in \(sourceID)", .missing)
        }
    }

    /// The page a step marked missing, or nil.
    nonisolated static func referenceMarked(_ step: Step) -> PageItem? {
        guard case .markedMissing(_, let pending) = step else { return nil }
        return pending
    }

    static func referenceFill(_ list: OpenPages<PageItem>, counts: inout BranchCounts) -> Record {
        var pages = list
        var lines: [String] = []
        var resolvedSource = ""
        let before = pages.currentIndex
        let changed = pages.resolvePending(
            id: { $0.id },
            isPending: { referenceWaits($0) },
            resolve: { page in
                guard page.entry.sourceID == sourceID else {
                    counts.fillSkippedOtherSource += 1
                    return nil
                }
                resolvedSource = sourceID
                if let found = World.find(page.entry.key, in: sourceID) {
                    return .found(referenceFilled(page, found))
                }
                var missing = page
                missing.content = .notFound
                return .missing(missing)
            },
            onStep: { step in
                let (line, kind) = referenceLine(step, sourceID: resolvedSource)
                lines.append(line)
                if kind == .dropped { counts.fillDropped += 1 }
                if kind == .filledInPlace { counts.fillInPlace += 1 }
                if kind == .filledUnderNewID { counts.fillUnderNewID += 1 }
                if kind == .missing { counts.fillMissing += 1 }
            })
        if !changed { counts.fillUnchanged += 1 }
        if pages.currentIndex != before { counts.fillIndexMoved += 1 }
        return Record(pages, changed: changed, lines: lines, emptied: false)
    }

    static func referenceGiveUp(_ list: OpenPages<PageItem>, counts: inout BranchCounts) -> Record {
        var pages = list
        var lines: [String] = []
        let changed = pages.resolvePending(
            id: { $0.id },
            isPending: { referenceWaits($0) },
            resolve: { page in
                guard page.entry.sourceID == sourceID else { return nil }
                var failed = page
                failed.content = .loadFailed
                return .missing(failed)
            },
            onStep: { step in
                if let pending = referenceMarked(step) {
                    lines.append("Source failed to load: \(pending.entry.key) in \(sourceID)")
                    counts.failedMarked += 1
                }
            })
        if !changed { counts.failedUnchanged += 1 }
        return Record(pages, changed: changed, lines: lines, emptied: false)
    }

    /// `marksRestored` alters the rule for a negative control.
    static func referenceGone(_ list: OpenPages<PageItem>, marksRestored: Bool = false,
                              counts: inout BranchCounts) -> Record {
        var pages = list
        var lines: [String] = []
        let marked = pages.resolvePending(
            id: { $0.id },
            isPending: { referenceWaits($0) },
            resolve: { page in
                guard page.entry.sourceID == sourceID else { return nil }
                guard page.origin == .opened || marksRestored else {
                    counts.goneSkippedRestored += 1
                    return nil
                }
                var gone = page
                gone.content = .unavailable
                return .missing(gone)
            },
            onStep: { step in
                if let pending = referenceMarked(step) {
                    lines.append("Source not present: \(pending.entry.key) in \(sourceID)")
                    counts.goneMarkedOpened += 1
                }
            })
        let before = pages.currentIndex
        let removed = pages.removePages { $0.entry.sourceID == sourceID && referenceWaits($0) }
        for page in removed.reversed() {
            lines.append("Removing orphaned page: \(page.entry.key) (source \(sourceID) not present)")
            counts.goneOrphanRemoved += 1
        }
        let emptied = !removed.isEmpty && pages.pages.isEmpty
        if emptied { counts.goneEmptied += 1 }
        if pages.currentIndex != before { counts.goneIndexLimited += 1 }
        if !marked, removed.isEmpty { counts.goneUnchanged += 1 }
        return Record(pages, changed: marked || !removed.isEmpty, lines: lines, emptied: emptied)
    }

    static func reference(_ action: PendingPageSource.Action, _ list: OpenPages<PageItem>,
                          counts: inout BranchCounts) -> Record {
        if action == .resolve { return referenceFill(list, counts: &counts) }
        if action == .giveUp { return referenceGiveUp(list, counts: &counts) }
        return referenceGone(list, counts: &counts)
    }

    // MARK: - WaitingPages, collected as a page container collects it

    static func rewired(_ action: PendingPageSource.Action, _ list: OpenPages<PageItem>,
                        world: World) -> Record {
        var pages = list
        var lines: [String] = []
        if action == .resolve {
            let answers = WaitingPages.answers(for: pages.pages, where: { $0.entry.sourceID == sourceID },
                                               provider: world)
            let changed = WaitingPages.fill(&pages, with: answers, onStep: { step in
                lines.append(WaitingPages.describe(step))
            })
            return Record(pages, changed: changed, lines: lines, emptied: false)
        }
        if action == .giveUp {
            var marked: [String] = []
            let changed = WaitingPages.markLoadFailed(&pages, sourceID: sourceID, onMarked: { page in
                marked.append(page.entry.key)
            })
            lines = marked.map { "Source failed to load: \($0) in \(sourceID)" }
            return Record(pages, changed: changed, lines: lines, emptied: false)
        }
        var marked: [String] = []
        let changed = WaitingPages.markSourceGone(&pages, sourceID: sourceID, onMarked: { page in
            marked.append(page.entry.key)
        })
        lines = marked.map { "Source not present: \($0) in \(sourceID)" }
        let removed = WaitingPages.removeOrphans(&pages, sourceID: sourceID)
        for page in removed.reversed() {
            lines.append("Removing orphaned page: \(page.entry.key) (source \(sourceID) not present)")
        }
        return Record(pages, changed: changed || !removed.isEmpty, lines: lines,
                      emptied: !removed.isEmpty && pages.pages.isEmpty)
    }

    // MARK: - Negative controls

    /// The restatement's fill without the drop check: every answer
    /// replaces its page, even under an id another page already has.
    static func fillWithoutDropCheck(_ list: OpenPages<PageItem>) -> Record {
        var lines: [String] = []
        var changed = false
        let filled = list.pages.map { page -> PageItem in
            guard referenceWaits(page), page.entry.sourceID == sourceID else { return page }
            changed = true
            if let found = World.find(page.entry.key, in: sourceID) {
                lines.append("Loaded waiting page: \(page.entry.key) from \(sourceID)")
                return referenceFilled(page, found)
            }
            lines.append("Key not found: \(page.entry.key) in \(sourceID)")
            var missing = page
            missing.content = .notFound
            return missing
        }
        var pages = list
        if changed { pages.restore(filled, currentIndex: list.currentIndex) }
        return Record(pages, changed: changed, lines: lines, emptied: false)
    }

    // MARK: - The grid

    /// Runs `body` on every case, in a fixed order, until it returns false.
    /// Returns how many cases ran.
    @discardableResult
    static func forEachCase(_ body: (PendingPageSource.Action, OpenPages<PageItem>) -> Bool) -> Int {
        var count = 0
        for pages in lists {
            for index in indices {
                var list = OpenPages<PageItem>(limit: 10)
                list.restore(pages, currentIndex: index)
                for action in actions {
                    count += 1
                    if !body(action, list) { return count }
                }
            }
        }
        return count
    }

    static func describe(_ action: PendingPageSource.Action, _ list: OpenPages<PageItem>) -> String {
        let pages = list.pages.map { "\($0.id) \($0.content) \($0.origin)" }
        return "\(action) in \(pages) index \(list.currentIndex)"
    }

    @Test("WaitingPages matches the restated rules on every case", .timeLimit(.minutes(3)))
    func matchesRestatement() {
        let clock = ContinuousClock()
        let start = clock.now
        let world = World()
        var counts = BranchCounts()
        var mismatches: [String] = []
        let count = Self.forEachCase { action, list in
            let reference = Self.reference(action, list, counts: &counts)
            let rewired = Self.rewired(action, list, world: world)
            if reference != rewired {
                mismatches.append("\(Self.describe(action, list))\n"
                    + "  reference \(reference)\n  rewired   \(rewired)")
            }
            return mismatches.count < 20
        }
        let elapsed = clock.now - start

        #expect(mismatches.isEmpty, "\(mismatches.joined(separator: "\n"))")
        #expect(Self.lists.count == 1_111)
        #expect(count == 6_666)
        let missed = counts.all.filter { $0.1 < 1 }.map(\.0)
        #expect(missed.isEmpty, "branches never taken: \(missed)")
        #expect(elapsed < .seconds(3), "took \(elapsed)")
    }

    @Test("Each negative control differs somewhere")
    func negativeControlsDiffer() {
        let world = World()
        var counts = BranchCounts()

        var fillDiffers = false
        Self.forEachCase { action, list in
            guard action == .resolve else { return true }
            fillDiffers = Self.fillWithoutDropCheck(list) != Self.rewired(action, list, world: world)
            return !fillDiffers
        }

        var goneDiffers = false
        Self.forEachCase { action, list in
            guard action == .sourceGone else { return true }
            goneDiffers = Self.referenceGone(list, marksRestored: true, counts: &counts)
                != Self.rewired(action, list, world: world)
            return !goneDiffers
        }

        #expect(fillDiffers, "a fill without the drop check matches WaitingPages")
        #expect(goneDiffers, "gone-marking that marks restored pages matches WaitingPages")
    }
}
