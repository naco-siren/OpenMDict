import Foundation
import Testing
@testable import PadReaderCore

/// One source's sync state, and the sign that stands for several.
@Suite("Sync health")
struct SyncHealthTests {

    private static let states: [SourceSyncState?] = [.synced, .pending, .tooLarge, .failed, nil]

    @Test("One source shows its record, pending while its files are on their way or still to come")
    func shownState() {
        for isInLibrary in [true, false] {
            for recorded in Self.states {
                let shown = SourceSyncState.shown(recorded: recorded, isTransferring: true, isInLibrary: isInLibrary)
                #expect(shown == .pending, "\(String(describing: recorded))")
            }
            func shown(_ recorded: SourceSyncState?) -> SourceSyncState {
                .shown(recorded: recorded, isTransferring: false, isInLibrary: isInLibrary)
            }
            #expect(shown(.synced) == (isInLibrary ? .synced : .pending))
            #expect(shown(.pending) == .pending)
            #expect(shown(.tooLarge) == .tooLarge)
            #expect(shown(.failed) == .failed)
            #expect(shown(nil) == .pending)
        }
    }

    @Test("The library is asked only about a source recorded as synced")
    func libraryAskedOnce() {
        var asked = 0
        func isInLibrary() -> Bool { asked += 1; return true }
        for recorded in Self.states where recorded != .synced {
            _ = SourceSyncState.shown(recorded: recorded, isTransferring: false, isInLibrary: isInLibrary())
        }
        _ = SourceSyncState.shown(recorded: .synced, isTransferring: true, isInLibrary: isInLibrary())
        #expect(asked == 0)
        _ = SourceSyncState.shown(recorded: .synced, isTransferring: false, isInLibrary: isInLibrary())
        #expect(asked == 1)
    }

    @Test("In the sign for several, too large is a failure and a failure counts during a transfer")
    func partOfSeveral() {
        func part(_ recorded: SourceSyncState?, transferring: Bool = false) -> SyncHealth {
            SyncHealth(recorded: recorded, isTransferring: transferring)
        }
        #expect(part(.synced) == .healthy)
        #expect(part(.pending) == .syncing)
        #expect(part(.tooLarge) == .failed)
        #expect(part(.failed) == .failed)
        // Pending next to its own source, nothing in the sign.
        #expect(part(nil) == .healthy)

        #expect(part(.synced, transferring: true) == .syncing)
        #expect(part(nil, transferring: true) == .syncing)
        #expect(part(.tooLarge, transferring: true) == .failed)
        #expect(part(.failed, transferring: true) == .failed)
    }

    @Test("The worst part decides, and an interrupted service hides what is syncing but not a failure")
    func worst() {
        #expect(SyncHealth.worst(of: []) == .healthy)
        #expect(SyncHealth.worst(of: [.healthy, .syncing, .healthy]) == .syncing)
        #expect(SyncHealth.worst(of: [.syncing, .failed, .healthy]) == .failed)
        #expect(SyncHealth.worst(of: [], startingAt: .interrupted) == .interrupted)
        #expect(SyncHealth.worst(of: [.syncing, .healthy], startingAt: .interrupted) == .interrupted)
        #expect(SyncHealth.worst(of: [.syncing, .failed], startingAt: .interrupted) == .failed)
        #expect(SyncHealth.worst(of: [.healthy], startingAt: .failed) == .failed)
    }

    @Test("No part is read after a failure")
    func stopsAtFailure() {
        var read = 0
        func parts(_ healths: [SyncHealth]) -> some Sequence<SyncHealth> {
            healths.lazy.map { read += 1; return $0 }
        }
        #expect(SyncHealth.worst(of: parts([.syncing, .failed, .healthy])) == .failed)
        #expect(read == 2)
        read = 0
        #expect(SyncHealth.worst(of: parts([.healthy]), startingAt: .failed) == .failed)
        #expect(read == 0)
    }

    @Test("A collection's sign is the worst of its sources, whatever the account says")
    func collection() {
        #expect(SyncHealth.ofCollection([]) == .healthy)
        #expect(SyncHealth.ofCollection([.healthy, .syncing]) == .syncing)
        #expect(SyncHealth.ofCollection([.failed, .healthy]) == .failed)
        #expect(SyncHealth.ofCollection([.syncing, SyncHealth(recorded: .tooLarge, isTransferring: false)]) == .failed)
    }

    @Test("The sign for every source starts from the account and is nil without it")
    func allSources() {
        var read = 0
        func sources(_ healths: [SyncHealth]) -> [SyncHealth] { read += 1; return healths }

        #expect(SyncHealth.ofAllSources(sources([.failed]), account: nil) == nil)
        #expect(SyncHealth.ofAllSources(sources([.syncing]), account: .failed) == .failed)
        #expect(read == 0)

        #expect(SyncHealth.ofAllSources(sources([]), account: .healthy) == .healthy)
        #expect(SyncHealth.ofAllSources(sources([.healthy, .syncing]), account: .healthy) == .syncing)
        #expect(SyncHealth.ofAllSources(sources([.syncing]), account: .interrupted) == .interrupted)
        #expect(SyncHealth.ofAllSources(sources([.syncing, .failed]), account: .interrupted) == .failed)
        #expect(read == 4)
    }

    @Test("The sign for the user's collections starts from the account, or from healthy without it")
    func userCollections() {
        #expect(SyncHealth.ofUserCollections([], account: nil) == .healthy)
        #expect(SyncHealth.ofUserCollections([.healthy, .syncing], account: nil) == .syncing)
        #expect(SyncHealth.ofUserCollections([.failed], account: nil) == .failed)
        #expect(SyncHealth.ofUserCollections([], account: .interrupted) == .interrupted)
        #expect(SyncHealth.ofUserCollections([.syncing], account: .interrupted) == .interrupted)
        #expect(SyncHealth.ofUserCollections([.healthy], account: .failed) == .failed)
    }
}
