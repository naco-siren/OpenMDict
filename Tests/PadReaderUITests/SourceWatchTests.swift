import Foundation
import Testing
import PadReaderCore
@testable import PadReaderUI

/// Pins the source watch: when it checks, what it asks the provider, which
/// instance it follows, and that a decision ending the wait ends the watch
/// before its owner acts on it.
@MainActor
@Suite
struct SourceWatchTests {

    // MARK: - Helpers

    struct Decision: Equatable {
        let sourceID: String
        let action: PendingPageSource.Action
    }

    /// The owner of a watch: it says which sources still have waiting pages
    /// and records every decision, in order.
    @MainActor
    final class Owner {
        let provider = FakePageContentProvider()
        var waiting: Set<String>
        private(set) var decisions: [Decision] = []
        /// Runs inside `decided`, after the decision is recorded.
        var whenDecided: ((Decision) -> Void)?

        private(set) lazy var watch = SourceWatch(
            provider: provider,
            isWaiting: { [weak self] sourceID in self?.waiting.contains(sourceID) ?? false },
            decided: { [weak self] sourceID, action in
                guard let self else { return }
                let decision = Decision(sourceID: sourceID, action: action)
                decisions.append(decision)
                whenDecided?(decision)
            })

        init(waiting: Set<String>) {
            self.waiting = waiting
        }

        /// The decisions taken on `sourceID`, in order.
        func actions(on sourceID: String) -> [PendingPageSource.Action] {
            decisions.filter { $0.sourceID == sourceID }.map(\.action)
        }

        /// The questions asked since `mark` questions had been asked.
        func requests(since mark: Int) -> [FakePageContentProvider.Request] {
            Array(provider.requests[mark...])
        }

        /// How many times the instance changes of `sourceID` were asked for.
        func changeSubscriptions(of sourceID: String) -> Int {
            provider.requests.filter { $0 == .changes(sourceID) }.count
        }
    }

    private static let letters = FakeReferenceDomain.letters
    private static let id = FakeReferenceDomain.letters.id
    private static let other = FakeReferenceDomain.ledgers.id

    private static func turns(_ count: Int) async {
        for _ in 0..<count { await mainQueueTurn() }
    }

    // MARK: - Checks

    @Test("A new watch checks once a main-queue turn later, with no change")
    func checksOnceAfterArming() async {
        let owner = Owner(waiting: [Self.id])
        #expect(owner.provider.requests.isEmpty)

        owner.watch.watch(Self.id)
        #expect(owner.decisions.isEmpty)
        #expect(owner.provider.requests.isEmpty)

        await mainQueueTurn()
        #expect(owner.decisions == [Decision(sourceID: Self.id, action: .resolve)])
        #expect(owner.provider.requests == [.listed(Self.id), .changes(Self.id)])
        #expect(!owner.watch.isWatching(Self.id))
    }

    @Test("A watch armed without the early check asks nothing on its own and wakes on a change")
    func armedWithoutEarlyCheck() async {
        let owner = Owner(waiting: [Self.id])

        // The listed instance's change wakes it.
        owner.watch.watch(Self.id, checksAtOnce: false)
        #expect(owner.provider.requests == [.listed(Self.id), .changes(Self.id)])
        #expect(owner.watch.isWatching(Self.id))
        await Self.turns(3)
        #expect(owner.decisions.isEmpty)
        #expect(owner.provider.requests == [.listed(Self.id), .changes(Self.id)])
        owner.provider.sourceChanged(Self.id)
        #expect(owner.decisions.isEmpty)
        await mainQueueTurn()
        #expect(owner.actions(on: Self.id) == [.resolve])
        #expect(!owner.watch.isWatching(Self.id))

        // A library change wakes it too, and the instance followed already
        // is not asked for again.
        var mark = owner.provider.requests.count
        owner.watch.watch(Self.id, checksAtOnce: false)
        #expect(owner.requests(since: mark) == [.listed(Self.id), .changes(Self.id)])
        owner.provider.libraryChanged()
        await mainQueueTurn()
        #expect(owner.actions(on: Self.id) == [.resolve, .resolve])
        #expect(owner.requests(since: mark) == [.listed(Self.id), .changes(Self.id), .listed(Self.id)])
        #expect(!owner.watch.isWatching(Self.id))

        // With nothing listed there is no instance to follow.
        owner.provider.listed[Self.id] = nil
        owner.provider.expected = [Self.id]
        mark = owner.provider.requests.count
        owner.watch.watch(Self.id, checksAtOnce: false)
        #expect(owner.requests(since: mark) == [.listed(Self.id)])
        await Self.turns(3)
        #expect(owner.decisions.count == 2)
        owner.provider.libraryChanged()
        await mainQueueTurn()
        #expect(owner.requests(since: mark) == [.listed(Self.id), .listed(Self.id), .expected(Self.id)])
        #expect(owner.actions(on: Self.id) == [.resolve, .resolve, .keepWaiting])
        #expect(owner.watch.isWatching(Self.id))
    }

    @Test("A check with no page waiting ends the watch and asks nothing")
    func nothingWaiting() async {
        let owner = Owner(waiting: [])
        owner.watch.watch(Self.id)
        #expect(owner.watch.isWatching(Self.id))

        await mainQueueTurn()
        #expect(owner.decisions.isEmpty)
        #expect(owner.provider.requests.isEmpty)
        #expect(!owner.watch.isWatching(Self.id))
    }

    @Test("An opening source keeps the watch, and its change decides again")
    func openingSource() async {
        let owner = Owner(waiting: [Self.id])
        owner.provider.closed = [Self.id]
        owner.watch.watch(Self.id)

        await mainQueueTurn()
        #expect(owner.actions(on: Self.id) == [.keepWaiting])
        #expect(owner.watch.isWatching(Self.id))

        owner.provider.closed.remove(Self.id)
        owner.provider.sourceChanged(Self.id)
        await mainQueueTurn()
        #expect(owner.actions(on: Self.id) == [.keepWaiting, .resolve])
        #expect(!owner.watch.isWatching(Self.id))
    }

    @Test("A source that failed to open gives up, and the watch ends")
    func failedSource() async {
        let owner = Owner(waiting: [Self.id])
        owner.provider.failed = [Self.id]
        owner.watch.watch(Self.id)

        await mainQueueTurn()
        #expect(owner.actions(on: Self.id) == [.giveUp])
        #expect(!owner.watch.isWatching(Self.id))
    }

    @Test("A source that is not listed is asked whether it is expected, and only then")
    func unlistedSource() async {
        let owner = Owner(waiting: [Self.id])
        owner.provider.listed[Self.id] = nil
        owner.provider.expected = [Self.id]
        owner.watch.watch(Self.id)

        await mainQueueTurn()
        #expect(owner.provider.requests == [.listed(Self.id), .expected(Self.id)])
        #expect(owner.actions(on: Self.id) == [.keepWaiting])
        #expect(owner.watch.isWatching(Self.id))

        owner.provider.expected = []
        owner.provider.libraryChanged()
        await mainQueueTurn()
        #expect(owner.actions(on: Self.id) == [.keepWaiting, .sourceGone])
        #expect(!owner.watch.isWatching(Self.id))

        // A listed source is never asked.
        let listed = Owner(waiting: [Self.id])
        listed.provider.closed = [Self.id]
        listed.watch.watch(Self.id)
        await mainQueueTurn()
        #expect(!listed.provider.requests.contains(.expected(Self.id)))
    }

    @Test("The watch ends before the owner acts, and a watch started while acting survives")
    func endsBeforeTheOwnerActs() async {
        let owner = Owner(waiting: [Self.id])
        var watchingInside: [Bool] = []
        var watchingAfterRestart: [Bool] = []
        owner.whenDecided = { [unowned owner] decision in
            guard owner.decisions.count == 1 else { return }
            watchingInside.append(owner.watch.isWatching(decision.sourceID))
            owner.watch.watch(decision.sourceID)
            watchingAfterRestart.append(owner.watch.isWatching(decision.sourceID))
        }
        owner.watch.watch(Self.id)

        owner.watch.check(Self.id)
        #expect(watchingInside == [false])
        #expect(watchingAfterRestart == [true])
        #expect(owner.watch.isWatching(Self.id))

        await Self.turns(4)
        #expect(owner.actions(on: Self.id) == [.resolve, .resolve])
        #expect(!owner.watch.isWatching(Self.id))
    }

    // MARK: - Instances

    @Test("A replaced source is followed to its new instance")
    func replacedSource() async {
        let owner = Owner(waiting: [Self.id])
        owner.provider.closed = [Self.id]
        owner.watch.watch(Self.id)
        await mainQueueTurn()
        #expect(owner.changeSubscriptions(of: Self.id) == 1)

        owner.provider.replace(Self.id)
        owner.provider.libraryChanged()
        await mainQueueTurn()
        #expect(owner.changeSubscriptions(of: Self.id) == 2)
        #expect(owner.actions(on: Self.id) == [.keepWaiting, .keepWaiting])

        owner.provider.sourceChanged(Self.id, instance: 1)
        await Self.turns(3)
        #expect(owner.decisions.count == 2)

        owner.provider.sourceChanged(Self.id)
        await mainQueueTurn()
        #expect(owner.actions(on: Self.id) == [.keepWaiting, .keepWaiting, .keepWaiting])
    }

    @Test("The same instance is not followed again across library changes")
    func sameInstanceFollowedOnce() async {
        let owner = Owner(waiting: [Self.id])
        owner.provider.closed = [Self.id]
        owner.watch.watch(Self.id)
        await mainQueueTurn()

        for _ in 0..<3 {
            owner.provider.libraryChanged()
            await mainQueueTurn()
        }
        #expect(owner.changeSubscriptions(of: Self.id) == 1)
        #expect(owner.actions(on: Self.id) == Array(repeating: .keepWaiting, count: 4))
    }

    @Test("A source that leaves and comes back is followed again")
    func leavesAndComesBack() async {
        let owner = Owner(waiting: [Self.id])
        owner.provider.closed = [Self.id]
        owner.provider.expected = [Self.id]
        owner.watch.watch(Self.id)
        await mainQueueTurn()
        #expect(owner.changeSubscriptions(of: Self.id) == 1)

        owner.provider.listed[Self.id] = nil
        owner.provider.libraryChanged()
        await mainQueueTurn()
        #expect(owner.changeSubscriptions(of: Self.id) == 1)

        owner.provider.listed[Self.id] = Self.letters
        owner.provider.libraryChanged()
        await mainQueueTurn()
        #expect(owner.changeSubscriptions(of: Self.id) == 2)
        #expect(owner.provider.instances[Self.id] == nil)
        #expect(owner.actions(on: Self.id) == [.keepWaiting, .keepWaiting, .keepWaiting])

        owner.provider.closed = []
        owner.provider.sourceChanged(Self.id)
        await mainQueueTurn()
        #expect(owner.actions(on: Self.id) == [.keepWaiting, .keepWaiting, .keepWaiting, .resolve])
    }

    // MARK: - Lifetime and order

    @Test("Watching a watched source adds nothing unless the watch owes the early check")
    func watchingTwice() async {
        let owner = Owner(waiting: [Self.id])
        owner.provider.closed = [Self.id]
        owner.watch.watch(Self.id)
        owner.watch.watch(Self.id)
        owner.watch.watch(Self.id, checksAtOnce: false)
        #expect(owner.provider.requests.isEmpty)

        await Self.turns(2)
        #expect(owner.actions(on: Self.id) == [.keepWaiting])

        owner.provider.sourceChanged(Self.id)
        await Self.turns(2)
        #expect(owner.actions(on: Self.id) == [.keepWaiting, .keepWaiting])

        owner.provider.libraryChanged()
        await Self.turns(2)
        #expect(owner.actions(on: Self.id) == [.keepWaiting, .keepWaiting, .keepWaiting])

        // Armed with the early check, then asked without it.
        let later = Owner(waiting: [Self.id])
        later.provider.closed = [Self.id]
        later.watch.watch(Self.id)
        later.watch.watch(Self.id, checksAtOnce: false)
        #expect(later.provider.requests.isEmpty)
        await Self.turns(3)
        #expect(later.actions(on: Self.id) == [.keepWaiting])

        // Armed without the early check, then asked without it again.
        let quiet = Owner(waiting: [Self.id])
        quiet.provider.closed = [Self.id]
        quiet.watch.watch(Self.id, checksAtOnce: false)
        quiet.watch.watch(Self.id, checksAtOnce: false)
        #expect(quiet.provider.requests == [.listed(Self.id), .changes(Self.id)])
        await Self.turns(3)
        #expect(quiet.decisions.isEmpty)
    }

    @Test("A watch armed without the early check runs it once when a page asks for it")
    func earlyCheckOwed() async {
        let owner = Owner(waiting: [Self.id])
        owner.provider.closed = [Self.id]
        owner.watch.watch(Self.id, checksAtOnce: false)
        #expect(owner.provider.requests == [.listed(Self.id), .changes(Self.id)])

        owner.watch.watch(Self.id)
        #expect(owner.decisions.isEmpty)
        #expect(owner.provider.requests == [.listed(Self.id), .changes(Self.id)])

        await mainQueueTurn()
        #expect(owner.actions(on: Self.id) == [.keepWaiting])
        #expect(owner.provider.requests == [.listed(Self.id), .changes(Self.id), .listed(Self.id)])
        #expect(owner.watch.isWatching(Self.id))

        await Self.turns(3)
        #expect(owner.decisions.count == 1)

        // The watch goes on following the instance listed when it is armed.
        owner.provider.closed = []
        owner.provider.sourceChanged(Self.id)
        await mainQueueTurn()
        #expect(owner.actions(on: Self.id) == [.keepWaiting, .resolve])
        #expect(!owner.watch.isWatching(Self.id))
    }

    @Test("A watch that owed the early check runs it once however often it is asked for")
    func earlyCheckOwedOnce() async {
        let owner = Owner(waiting: [Self.id])
        owner.provider.closed = [Self.id]
        owner.watch.watch(Self.id, checksAtOnce: false)
        owner.watch.watch(Self.id)
        owner.watch.watch(Self.id)

        await Self.turns(3)
        #expect(owner.actions(on: Self.id) == [.keepWaiting])
        #expect(owner.provider.requests == [.listed(Self.id), .changes(Self.id), .listed(Self.id)])
    }

    @Test("The early check queued for a watch that owed it ends with the watch")
    func queuedEarlyCheckEndsWithTheWatch() async {
        let owner = Owner(waiting: [Self.id])
        owner.provider.closed = [Self.id]
        owner.watch.watch(Self.id, checksAtOnce: false)
        owner.watch.watch(Self.id)

        // The watch ends before the queued turn, and a new one on the same
        // source starts without the early check.
        owner.watch.stopAll()
        owner.watch.watch(Self.id, checksAtOnce: false)
        let mark = owner.provider.requests.count
        await Self.turns(3)
        #expect(owner.decisions.isEmpty)
        #expect(owner.requests(since: mark).isEmpty)

        // The new watch still owes its early check.
        owner.watch.watch(Self.id)
        #expect(owner.decisions.isEmpty)
        await Self.turns(3)
        #expect(owner.actions(on: Self.id) == [.keepWaiting])
        #expect(owner.requests(since: mark) == [.listed(Self.id)])
    }

    @Test("A watch armed without the early check owes nothing once it has checked")
    func earlyCheckNotOwedAfterACheck() async {
        let owner = Owner(waiting: [Self.id])
        owner.provider.closed = [Self.id]
        owner.watch.watch(Self.id, checksAtOnce: false)
        owner.provider.libraryChanged()
        await mainQueueTurn()
        #expect(owner.actions(on: Self.id) == [.keepWaiting])

        owner.watch.watch(Self.id)
        await Self.turns(3)
        #expect(owner.actions(on: Self.id) == [.keepWaiting])
    }

    @Test("Stopping every watch silences every later change")
    func stopAllSilences() async {
        let owner = Owner(waiting: [Self.id, Self.other])
        owner.provider.closed = [Self.id, Self.other]
        owner.watch.watch(Self.id)
        owner.watch.watch(Self.other)
        await mainQueueTurn()
        #expect(owner.decisions.count == 2)

        owner.watch.stopAll()
        #expect(!owner.watch.isWatching(Self.id))
        #expect(!owner.watch.isWatching(Self.other))
        owner.provider.libraryChanged()
        owner.provider.sourceChanged(Self.id)
        owner.provider.sourceChanged(Self.other)
        await Self.turns(3)
        #expect(owner.decisions.count == 2)
    }

    @Test("Changes are acted on after they are sent, never at once, in the order sent")
    func changesInOrder() async {
        let owner = Owner(waiting: [Self.id, Self.other])
        owner.provider.closed = [Self.id, Self.other]
        owner.watch.watch(Self.id)
        owner.watch.watch(Self.other)
        await mainQueueTurn()
        #expect(owner.decisions.map(\.sourceID) == [Self.id, Self.other])

        owner.provider.sourceChanged(Self.other)
        owner.provider.sourceChanged(Self.id)
        owner.provider.sourceChanged(Self.other)
        #expect(owner.decisions.count == 2)

        await mainQueueTurn()
        #expect(owner.decisions.map(\.sourceID) == [Self.id, Self.other, Self.other, Self.id, Self.other])
    }

    // MARK: - Watching again for content still to come

    @Test("A resolve that leaves pages waiting re-arms, and the arrival resolves again")
    func reArmAfterResolve() async {
        let owner = Owner(waiting: [Self.id])
        owner.whenDecided = { [unowned owner] decision in
            // The page still waits: its content is on its way.
            guard owner.decisions.count == 1 else { return }
            owner.watch.watch(decision.sourceID, checksAtOnce: false)
        }
        owner.watch.watch(Self.id)
        await Self.turns(3)
        #expect(owner.actions(on: Self.id) == [.resolve])
        #expect(owner.watch.isWatching(Self.id))

        owner.provider.sourceChanged(Self.id)
        await mainQueueTurn()
        #expect(owner.provider.requests == [.listed(Self.id), .changes(Self.id), .listed(Self.id),
                                            .changes(Self.id), .listed(Self.id)])
        #expect(owner.actions(on: Self.id) == [.resolve, .resolve])
        #expect(!owner.watch.isWatching(Self.id))
    }

    @Test("A watch armed again follows the instance listed when it is armed")
    func reArmFollowsListedInstance() async {
        let owner = Owner(waiting: [Self.id])
        owner.whenDecided = { [unowned owner] decision in
            guard owner.decisions.count == 1 else { return }
            owner.provider.replace(decision.sourceID)
            owner.watch.watch(decision.sourceID, checksAtOnce: false)
        }
        owner.watch.watch(Self.id)
        await Self.turns(3)
        #expect(owner.actions(on: Self.id) == [.resolve])

        owner.provider.sourceChanged(Self.id, instance: 1)
        await Self.turns(3)
        #expect(owner.decisions.count == 1)

        owner.provider.sourceChanged(Self.id)
        await mainQueueTurn()
        #expect(owner.actions(on: Self.id) == [.resolve, .resolve])
    }
}
