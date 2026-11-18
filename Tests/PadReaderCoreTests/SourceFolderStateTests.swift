import Testing
import Foundation
@testable import PadReaderCore

// MARK: - Fixtures

/// One file-system question, as the code under test asks it.
private enum FolderStateEvent: Equatable {
    case askedComplete
    case askedAttributes
    case askedNow
    case askedManifest(String)
}

/// What the file system says about one source folder.
private struct FolderStateScenario: CustomStringConvertible {
    /// How the folder's attributes come back.
    enum Attributes {
        /// Reading the attributes throws (the folder is missing).
        case unreadable
        /// The attributes are read but carry no modification date.
        case noDate
        /// The attributes carry something that is not a date under the key.
        case wrongType
        /// The attributes carry this modification date.
        case date(Date)
    }

    var complete: Bool
    var attributes: Attributes
    var now: Date
    var threshold: TimeInterval = 600

    var description: String {
        let attrs: String
        switch attributes {
        case .unreadable: attrs = "unreadable"
        case .noDate: attrs = "noDate"
        case .wrongType: attrs = "wrongType"
        case .date(let d): attrs = "age=\(now.timeIntervalSince(d))"
        }
        return "complete=\(complete) attributes=\(attrs) threshold=\(threshold)"
    }
}

/// Answers the file-system questions from a scenario and records each one
/// in order.
private final class FolderStateProbe {
    let scenario: FolderStateScenario
    private(set) var events: [FolderStateEvent] = []

    init(_ scenario: FolderStateScenario) { self.scenario = scenario }

    private struct Unreadable: Error {}

    /// Stands for the app's own completeness check, which stays in the app.
    func hasComplete() -> Bool {
        events.append(.askedComplete)
        return scenario.complete
    }

    /// Stands for `FileManager.attributesOfItem(atPath:)`.
    func attributesOfItem() throws -> [FileAttributeKey: Any] {
        events.append(.askedAttributes)
        switch scenario.attributes {
        case .unreadable: throw Unreadable()
        case .noDate: return [.size: 64]
        case .wrongType: return [.modificationDate: "yesterday"]
        case .date(let d): return [.modificationDate: d, .size: 64]
        }
    }

    /// Stands for `Date()`.
    func currentDate() -> Date {
        events.append(.askedNow)
        return scenario.now
    }

    func count(_ event: FolderStateEvent) -> Int { events.filter { $0 == event }.count }

    /// The questions asked, without the reads of the clock.
    var fileSystemEvents: [FolderStateEvent] { events.filter { $0 != .askedNow } }
}

/// Faithful transcription of the app's abandoned-folder check
/// (DictionaryStorageService.swift, lines 409-415), with the file system
/// and the clock replaced by the probe. The original's constant 600 is the
/// scenario's default threshold.
private func referenceIsAbandonedFolder(_ p: FolderStateProbe, threshold: TimeInterval = 600) -> Bool {
    guard !p.hasComplete(),                                                              // 411
          let modified = (try? p.attributesOfItem())?[.modificationDate] as? Date        // 412
    else { return false }                                                                // 413
    return p.currentDate().timeIntervalSince(modified) > threshold                       // 414
}

/// The same check written the way the app is meant to call the framework.
private func framedIsAbandonedFolder(_ p: FolderStateProbe, threshold: TimeInterval = 600) -> Bool {
    SourceFolderState.isAbandoned(
        isComplete: p.hasComplete(),
        lastModified: (try? p.attributesOfItem())?[.modificationDate] as? Date,
        now: p.currentDate(),
        threshold: threshold
    )
}

/// A library root folder: its listing (or `nil` when listing it throws) and
/// the names whose folder contains a manifest.
private struct FolderStateRoot: CustomStringConvertible {
    var listing: [String]?
    var withManifest: Set<String>

    var description: String {
        "listing=\(listing.map { "\($0)" } ?? "throws") withManifest=\(withManifest.sorted())"
    }
}

/// Records which names were asked about, in order.
private final class FolderStateRootProbe {
    let root: FolderStateRoot
    private(set) var listed = 0
    private(set) var asked: [String] = []

    init(_ root: FolderStateRoot) { self.root = root }

    private struct Unlistable: Error {}

    /// Stands for `FileManager.contentsOfDirectory(atPath:)`.
    func contentsOfDirectory() throws -> [String] {
        listed += 1
        guard let listing = root.listing else { throw Unlistable() }
        return listing
    }

    /// Stands for `FileManager.fileExists(atPath:)` on the folder's manifest.
    func manifestExists(_ name: String) -> Bool {
        asked.append(name)
        return root.withManifest.contains(name)
    }
}

/// Faithful transcription of the app's any-source-on-disk check
/// (DictionaryStorageService.swift, lines 623-630).
private func referenceHasAnyOnDisk(_ p: FolderStateRootProbe) -> Bool {
    guard let names = try? p.contentsOfDirectory() else {                // 624
        return false                                                     // 625
    }
    return names.contains { name in                                      // 627
        !name.hasPrefix(".") && p.manifestExists(name)                   // 628
    }
}

/// The same check written the way the app is meant to call the framework.
private func framedHasAnyOnDisk(_ p: FolderStateRootProbe) -> Bool {
    SourceFolderState.hasAnySource(
        folderNames: (try? p.contentsOfDirectory()) ?? [],
        hasManifest: { name in p.manifestExists(name) }
    )
}

/// Small deterministic generator (64-bit linear congruential, constant seed).
private struct FolderStateLCG {
    var state: UInt64

    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state >> 33
    }

    mutating func bool() -> Bool { next() % 2 == 0 }

    mutating func pick<T>(_ values: [T]) -> T {
        values[Int(next() % UInt64(values.count))]
    }
}

// MARK: - Tests

@Suite
struct SourceFolderStateTests {

    static let t0 = Date(timeIntervalSince1970: 1_759_900_000)

    private static func scenario(
        complete: Bool = false,
        age: TimeInterval,
        threshold: TimeInterval = 600
    ) -> FolderStateScenario {
        FolderStateScenario(
            complete: complete,
            attributes: .date(t0.addingTimeInterval(-age)),
            now: t0,
            threshold: threshold
        )
    }

    /// Runs both versions on fresh probes and checks they agree on the
    /// result and on the file-system questions asked.
    private static func agree(_ s: FolderStateScenario) -> Bool {
        let refProbe = FolderStateProbe(s)
        let newProbe = FolderStateProbe(s)
        let expected = referenceIsAbandonedFolder(refProbe, threshold: s.threshold)
        let actual = framedIsAbandonedFolder(newProbe, threshold: s.threshold)
        #expect(actual == expected, "\(s)")
        #expect(newProbe.fileSystemEvents == refProbe.fileSystemEvents, "\(s)")
        return actual
    }

    // MARK: isAbandoned — the threshold

    @Test("isAbandoned: an incomplete folder untouched for longer than the threshold is abandoned")
    func abandonedPastThreshold() {
        let result = Self.agree(Self.scenario(age: 601))
        #expect(result)
    }

    @Test("isAbandoned: exactly at the threshold is not abandoned")
    func exactlyThreshold() {
        // 600 s before t0 is exactly representable, so the age is exactly 600.
        let s = Self.scenario(age: 600)
        guard case .date(let modified) = s.attributes else { return }
        #expect(s.now.timeIntervalSince(modified) == 600)
        let result = Self.agree(s)
        #expect(!result)
    }

    @Test("isAbandoned: one ulp over the threshold is abandoned, one ulp under is not")
    func oneUlpAroundThreshold() {
        // Dates near the reference date keep the full precision of the age.
        let modified = Date(timeIntervalSinceReferenceDate: 0)
        let table: [(TimeInterval, Bool)] = [
            ((600.0).nextDown, false),
            (600.0, false),
            ((600.0).nextUp, true),
        ]
        for (age, expected) in table {
            let now = Date(timeIntervalSinceReferenceDate: age)
            #expect(now.timeIntervalSince(modified) == age)
            let s = FolderStateScenario(complete: false, attributes: .date(modified), now: now)
            let result = Self.agree(s)
            #expect(result == expected, "age \(age)")
        }
    }

    @Test("isAbandoned: the next representable instant after the threshold, at today's magnitude, is abandoned")
    func nextInstantAfterThreshold() {
        let modified = Self.t0
        let atThreshold = modified.addingTimeInterval(600)
        let justAfter = Date(
            timeIntervalSinceReferenceDate: atThreshold.timeIntervalSinceReferenceDate.nextUp
        )
        let at = Self.agree(FolderStateScenario(complete: false, attributes: .date(modified), now: atThreshold))
        let after = Self.agree(FolderStateScenario(complete: false, attributes: .date(modified), now: justAfter))
        #expect(!at)
        #expect(after)
    }

    @Test("isAbandoned: a threshold one ulp below the age is exceeded")
    func thresholdOneUlpBelowAge() {
        let modified = Date(timeIntervalSinceReferenceDate: 0)
        let now = Date(timeIntervalSinceReferenceDate: 600)
        let exceeded = SourceFolderState.isAbandoned(
            isComplete: false, lastModified: modified, now: now, threshold: (600.0).nextDown
        )
        let notExceeded = SourceFolderState.isAbandoned(
            isComplete: false, lastModified: modified, now: now, threshold: 600
        )
        #expect(exceeded)
        #expect(!notExceeded)
    }

    @Test("isAbandoned: a zero threshold needs a strictly positive age")
    func zeroThreshold() {
        let same = SourceFolderState.isAbandoned(
            isComplete: false, lastModified: Self.t0, now: Self.t0, threshold: 0
        )
        let later = SourceFolderState.isAbandoned(
            isComplete: false, lastModified: Self.t0, now: Self.t0.addingTimeInterval(1), threshold: 0
        )
        #expect(!same)
        #expect(later)
    }

    @Test("isAbandoned: a threshold that is not a number, or is infinite, is never exceeded")
    func degenerateThresholds() {
        for threshold in [TimeInterval.nan, .infinity] {
            let result = SourceFolderState.isAbandoned(
                isComplete: false, lastModified: .distantPast, now: Self.t0, threshold: threshold
            )
            #expect(!result, "threshold \(threshold)")
        }
    }

    // MARK: isAbandoned — dates

    @Test("isAbandoned: a folder whose date cannot be read is not abandoned")
    func nilDate() {
        let direct = SourceFolderState.isAbandoned(
            isComplete: false, lastModified: nil, now: Self.t0, threshold: 600
        )
        #expect(!direct)

        // The three ways the app ends up without a date.
        let ways: [FolderStateScenario.Attributes] = [.unreadable, .noDate, .wrongType]
        for attributes in ways {
            let s = FolderStateScenario(complete: false, attributes: attributes, now: Self.t0)
            let result = Self.agree(s)
            #expect(!result, "\(s)")
        }
    }

    @Test("isAbandoned: a nil date is not abandoned even with a negative threshold")
    func nilDateNegativeThreshold() {
        let result = SourceFolderState.isAbandoned(
            isComplete: false, lastModified: nil, now: Self.t0, threshold: -1_000_000
        )
        #expect(!result)
    }

    @Test("isAbandoned: a folder dated in the future is not abandoned")
    func futureDate() {
        for age in [-0.001, -1, -600, -601, -86_400 * 365] as [TimeInterval] {
            let result = Self.agree(Self.scenario(age: age))
            #expect(!result, "age \(age)")
        }
        let distant = SourceFolderState.isAbandoned(
            isComplete: false, lastModified: .distantFuture, now: Self.t0, threshold: 600
        )
        #expect(!distant)
    }

    @Test("isAbandoned: a future date exceeds a threshold that is more negative than its age")
    func futureDateNegativeThreshold() {
        // Age -5 s: greater than -10, not greater than -5.
        let modified = Self.t0.addingTimeInterval(5)
        let over = SourceFolderState.isAbandoned(
            isComplete: false, lastModified: modified, now: Self.t0, threshold: -10
        )
        let at = SourceFolderState.isAbandoned(
            isComplete: false, lastModified: modified, now: Self.t0, threshold: -5
        )
        #expect(over)
        #expect(!at)
    }

    @Test("isAbandoned: a very old folder is abandoned")
    func veryOld() {
        let result = SourceFolderState.isAbandoned(
            isComplete: false, lastModified: .distantPast, now: Self.t0, threshold: 600
        )
        #expect(result)
    }

    // MARK: isAbandoned — what is asked

    @Test("isAbandoned: a complete folder is never abandoned and its date is not read")
    func completeSkipsDate() {
        for age in [0, 600, 601, 1_000_000] as [TimeInterval] {
            let p = FolderStateProbe(Self.scenario(complete: true, age: age))
            let result = framedIsAbandonedFolder(p)
            #expect(!result, "age \(age)")
            #expect(p.count(.askedComplete) == 1)
            #expect(p.count(.askedAttributes) == 0)
        }
    }

    @Test("isAbandoned: an incomplete folder has completeness asked once, then its date read once")
    func incompleteAsksBothInOrder() {
        for age in [0, 600, 601] as [TimeInterval] {
            let p = FolderStateProbe(Self.scenario(age: age))
            _ = framedIsAbandonedFolder(p)
            #expect(p.fileSystemEvents == [.askedComplete, .askedAttributes], "age \(age)")
        }
    }

    @Test("isAbandoned: direct call counters — neither closure runs more than once")
    func directCounters() {
        var completeCalls = 0
        var dateCalls = 0
        func complete(_ value: Bool) -> Bool { completeCalls += 1; return value }
        func date(_ value: Date?) -> Date? { dateCalls += 1; return value }

        // (complete, date, expected, complete calls, date calls)
        let table: [(Bool, Date?, Bool, Int, Int)] = [
            (true, nil, false, 1, 0),
            (true, Self.t0.addingTimeInterval(-10_000), false, 1, 0),
            (false, nil, false, 1, 1),
            (false, Self.t0.addingTimeInterval(-600), false, 1, 1),
            (false, Self.t0.addingTimeInterval(-10_000), true, 1, 1),
        ]
        for (isComplete, modified, expected, completeAsked, dateAsked) in table {
            completeCalls = 0
            dateCalls = 0
            let result = SourceFolderState.isAbandoned(
                isComplete: complete(isComplete),
                lastModified: date(modified),
                now: Self.t0,
                threshold: 600
            )
            #expect(result == expected, "complete=\(isComplete) date=\(String(describing: modified))")
            #expect(completeCalls == completeAsked)
            #expect(dateCalls == dateAsked)
        }
    }

    @Test("isAbandoned: the clock is read last and only when a date was found, as the original did")
    func clockReadMatchesOriginal() {
        // `now` is an autoclosure: the caller's `Date()` runs after the
        // probes, and not at all when the answer is already known.
        let found = Self.scenario(age: 601)
        let refFound = FolderStateProbe(found)
        let newFound = FolderStateProbe(found)
        _ = referenceIsAbandonedFolder(refFound)
        _ = framedIsAbandonedFolder(newFound)
        #expect(refFound.events == [.askedComplete, .askedAttributes, .askedNow])
        #expect(newFound.events == [.askedComplete, .askedAttributes, .askedNow])

        let complete = Self.scenario(complete: true, age: 601)
        let refComplete = FolderStateProbe(complete)
        let newComplete = FolderStateProbe(complete)
        _ = referenceIsAbandonedFolder(refComplete)
        _ = framedIsAbandonedFolder(newComplete)
        #expect(refComplete.events == [.askedComplete])
        #expect(newComplete.events == [.askedComplete])
    }

    // MARK: isAbandoned — differential

    @Test("isAbandoned: matches the original on every combination of a fixed grid")
    func abandonedGrid() {
        let ages: [TimeInterval] = [
            -86_400, -601, -600, -1, 0, 1, 599, 599.999, 600, 600.001, 601, 3_600, 86_400 * 400,
        ]
        var attributes: [FolderStateScenario.Attributes] = [.unreadable, .noDate, .wrongType]
        attributes += ages.map { .date(Self.t0.addingTimeInterval(-$0)) }
        attributes += [.date(.distantPast), .date(.distantFuture)]
        let thresholds: [TimeInterval] = [600, 0, -600, 599.999, 600.001, .infinity, -.infinity, .nan]

        var abandoned = 0
        for complete in [false, true] {
            for attrs in attributes {
                for threshold in thresholds {
                    let s = FolderStateScenario(
                        complete: complete, attributes: attrs, now: Self.t0, threshold: threshold
                    )
                    if Self.agree(s) { abandoned += 1 }
                }
            }
        }
        // The grid exercises both answers.
        #expect(abandoned > 0)
        #expect(abandoned < 2 * attributes.count * thresholds.count)
    }

    @Test("isAbandoned: matches the original on seeded random scenarios")
    func abandonedRandom() {
        var rng = FolderStateLCG(state: 0x5F01_DE25_7A7E_0001)
        var abandoned = 0
        for _ in 0..<5_000 {
            let now = Self.t0.addingTimeInterval(Double(rng.next() % 2_000_000) / 1_000)
            let attributes: FolderStateScenario.Attributes
            switch rng.next() % 8 {
            case 0: attributes = .unreadable
            case 1: attributes = .noDate
            case 2: attributes = .wrongType
            case 3:
                // Right at the boundary, a few ulps either side.
                var interval = now.timeIntervalSinceReferenceDate - 600
                let steps = Int(rng.next() % 5)
                for _ in 0..<steps { interval = rng.bool() ? interval.nextUp : interval.nextDown }
                attributes = .date(Date(timeIntervalSinceReferenceDate: interval))
            default:
                // Milliseconds, from 20 minutes in the future to 20 in the past.
                let age = (Double(rng.next() % 2_400_000) - 1_200_000) / 1_000
                attributes = .date(now.addingTimeInterval(-age))
            }
            let threshold = rng.pick([600, 600, 600, 0, 1, 599.5, 3_600, -30] as [TimeInterval])
            let s = FolderStateScenario(
                complete: rng.next() % 4 == 0, attributes: attributes, now: now, threshold: threshold
            )
            if Self.agree(s) { abandoned += 1 }
        }
        #expect(abandoned > 500)
        #expect(abandoned < 4_500)
    }

    // MARK: hasAnySource

    /// Runs both versions on fresh probes and checks they agree on the
    /// result and on the names asked about.
    private static func agree(_ root: FolderStateRoot) -> (result: Bool, asked: [String]) {
        let refProbe = FolderStateRootProbe(root)
        let newProbe = FolderStateRootProbe(root)
        let expected = referenceHasAnyOnDisk(refProbe)
        let actual = framedHasAnyOnDisk(newProbe)
        #expect(actual == expected, "\(root)")
        #expect(newProbe.asked == refProbe.asked, "\(root)")
        #expect(newProbe.listed == 1)
        #expect(refProbe.listed == 1)
        return (actual, newProbe.asked)
    }

    @Test("hasAnySource: an empty folder has no source and nothing is asked")
    func emptyListing() {
        let outcome = Self.agree(FolderStateRoot(listing: [], withManifest: ["a"]))
        #expect(!outcome.result)
        #expect(outcome.asked.isEmpty)
    }

    @Test("hasAnySource: a folder that cannot be listed is passed as an empty list and has no source")
    func unlistable() {
        let outcome = Self.agree(FolderStateRoot(listing: nil, withManifest: ["a"]))
        #expect(!outcome.result)
        #expect(outcome.asked.isEmpty)
    }

    @Test("hasAnySource: one folder with a manifest is enough")
    func oneSource() {
        let outcome = Self.agree(FolderStateRoot(listing: ["a"], withManifest: ["a"]))
        #expect(outcome.result)
        #expect(outcome.asked == ["a"])
    }

    @Test("hasAnySource: folders without a manifest are all asked about and do not count")
    func noManifests() {
        let outcome = Self.agree(FolderStateRoot(listing: ["a", "b", "c"], withManifest: []))
        #expect(!outcome.result)
        #expect(outcome.asked == ["a", "b", "c"])
    }

    @Test("hasAnySource: names beginning with a full stop are skipped without being asked about")
    func hiddenSkipped() {
        let hidden = [".downloading", ".DS_Store", ".", "..", ".a", ". "]
        let outcome = Self.agree(FolderStateRoot(listing: hidden, withManifest: Set(hidden)))
        #expect(!outcome.result)
        #expect(outcome.asked.isEmpty)
    }

    @Test("hasAnySource: a hidden name is skipped and the search goes on to the next name")
    func hiddenThenVisible() {
        let outcome = Self.agree(
            FolderStateRoot(listing: [".downloading", "a", "b"], withManifest: [".downloading", "b"])
        )
        #expect(outcome.result)
        #expect(outcome.asked == ["a", "b"])
    }

    @Test("hasAnySource: the search stops at the first folder with a manifest")
    func stopsAtFirstMatch() {
        var asked: [String] = []
        let result = SourceFolderState.hasAnySource(
            folderNames: ["a", ".b", "c", "d", "e"],
            hasManifest: { name in
                asked.append(name)
                return name == "c" || name == "e"
            }
        )
        #expect(result)
        #expect(asked == ["a", "c"])
    }

    @Test("hasAnySource: names are asked about in the order given, repeats included")
    func orderAndRepeats() {
        let outcome = Self.agree(FolderStateRoot(listing: ["z", "a", "z", "m"], withManifest: []))
        #expect(!outcome.result)
        #expect(outcome.asked == ["z", "a", "z", "m"])
    }

    @Test("hasAnySource: only a leading full stop character hides a name")
    func unusualNames() {
        // None of these begins with the character ".": a full stop inside
        // or at the end, a leading space, an empty name, a full-width full
        // stop, and a full stop joined with a combining mark (one character
        // that is not ".").
        let visible = ["a.b", "a.", " .a", "", "\u{FF0E}a", ".\u{0301}a"]
        for name in visible {
            let found = Self.agree(FolderStateRoot(listing: [name], withManifest: [name]))
            #expect(found.result, "\(name.debugDescription)")
            #expect(found.asked == [name], "\(name.debugDescription)")
        }
        let all = Self.agree(FolderStateRoot(listing: visible, withManifest: []))
        #expect(!all.result)
        #expect(all.asked == visible)
    }

    @Test("hasAnySource: matches the original on seeded random folders")
    func hasAnySourceRandom() {
        var rng = FolderStateLCG(state: 0x5F01_DE25_7A7E_0002)
        let pool = [
            "a", "b", "c", "d", "0F3A", "source-1", "a.b", "", " ", " .x", "\u{FF0E}x", ".\u{0301}x",
            ".", "..", ".downloading", ".DS_Store", ".a", ".hidden.json",
        ]
        var found = 0
        var unlistable = 0
        for _ in 0..<5_000 {
            let listing: [String]?
            if rng.next() % 10 == 0 {
                listing = nil
                unlistable += 1
            } else {
                let count = Int(rng.next() % 9)
                listing = (0..<count).map { _ in rng.pick(pool) }
            }
            var withManifest = Set<String>()
            for name in pool where rng.next() % 5 == 0 { withManifest.insert(name) }
            if Self.agree(FolderStateRoot(listing: listing, withManifest: withManifest)).result {
                found += 1
            }
        }
        #expect(unlistable > 100)
        #expect(found > 500)
        #expect(found < 4_500)
    }

    // MARK: Chained into RemoteAddGate.local

    /// The app's remote-add step as it stands today: the gate asks the
    /// app's abandoned-folder check, transcribed above.
    private static func referenceLocal(
        folderExists: Bool, _ p: FolderStateProbe
    ) -> RemoteAddGate.LocalDecision {
        RemoteAddGate.local(
            folderExists: folderExists,
            isComplete: p.hasComplete(),
            isAbandoned: referenceIsAbandonedFolder(p)
        )
    }

    /// The same step with the abandoned-folder check coming from the
    /// framework.
    private static func framedLocal(
        folderExists: Bool, _ p: FolderStateProbe
    ) -> RemoteAddGate.LocalDecision {
        RemoteAddGate.local(
            folderExists: folderExists,
            isComplete: p.hasComplete(),
            isAbandoned: framedIsAbandonedFolder(p)
        )
    }

    @Test("chained: the folder's state decides what the remote-add gate does, asking only what it needs")
    func chainedTable() {
        // (folder exists, complete, age or nil for an unreadable date,
        //  decision, completeness asked, attributes read)
        let table: [(Bool, Bool, TimeInterval?, RemoteAddGate.LocalDecision, Int, Int)] = [
            // No folder: nothing on disk is looked at.
            (false, false, 10_000, .considerFetch, 0, 0),
            (false, true, 10_000, .considerFetch, 0, 0),
            // Complete: loaded, however old; the date is never read.
            (true, true, 0, .loadLocal, 1, 0),
            (true, true, 10_000, .loadLocal, 1, 0),
            (true, true, nil, .loadLocal, 1, 0),
            // Incomplete and fresh: an import may be running — left alone.
            (true, false, 0, .skip, 2, 1),
            (true, false, 599, .skip, 2, 1),
            (true, false, 600, .skip, 2, 1),
            // Incomplete, date unreadable or in the future: left alone.
            (true, false, nil, .skip, 2, 1),
            (true, false, -3_600, .skip, 2, 1),
            // Incomplete and stale: leftovers — cleared, then fetched.
            (true, false, 600.001, .clearLeftoversThenConsiderFetch, 2, 1),
            (true, false, 86_400, .clearLeftoversThenConsiderFetch, 2, 1),
        ]
        for (folderExists, complete, age, expected, completeAsked, attributesRead) in table {
            let s = FolderStateScenario(
                complete: complete,
                attributes: age.map { .date(Self.t0.addingTimeInterval(-$0)) } ?? .unreadable,
                now: Self.t0
            )
            let p = FolderStateProbe(s)
            let decision = Self.framedLocal(folderExists: folderExists, p)
            #expect(decision == expected, "folder=\(folderExists) \(s)")
            // Completeness is asked once by the gate and once more inside
            // the abandoned-folder check, as in the app.
            #expect(p.count(.askedComplete) == completeAsked, "folder=\(folderExists) \(s)")
            #expect(p.count(.askedAttributes) == attributesRead, "folder=\(folderExists) \(s)")

            let refProbe = FolderStateProbe(s)
            let refDecision = Self.referenceLocal(folderExists: folderExists, refProbe)
            #expect(decision == refDecision, "folder=\(folderExists) \(s)")
            #expect(p.fileSystemEvents == refProbe.fileSystemEvents, "folder=\(folderExists) \(s)")
        }
    }

    @Test("chained: an incomplete folder is asked about in the order gate, check, date")
    func chainedOrder() {
        let p = FolderStateProbe(Self.scenario(age: 601))
        let decision = Self.framedLocal(folderExists: true, p)
        #expect(decision == .clearLeftoversThenConsiderFetch)
        #expect(decision.considersFetch)
        #expect(p.fileSystemEvents == [.askedComplete, .askedComplete, .askedAttributes])
    }

    @Test("chained: a folder that turns complete between the gate's question and the check is left alone")
    func chainedCompletedInBetween() {
        // The gate saw an incomplete folder; by the time the abandoned
        // check asks again the import has finished. The second answer wins
        // and the folder is not cleared, however old its date.
        var answers = [false, true]
        var dateCalls = 0
        func nextAnswer() -> Bool { answers.removeFirst() }
        func date() -> Date? { dateCalls += 1; return Self.t0.addingTimeInterval(-86_400) }

        let decision = RemoteAddGate.local(
            folderExists: true,
            isComplete: nextAnswer(),
            isAbandoned: SourceFolderState.isAbandoned(
                isComplete: nextAnswer(), lastModified: date(), now: Self.t0, threshold: 600
            )
        )
        #expect(decision == .skip)
        #expect(answers.isEmpty)
        #expect(dateCalls == 0)
    }

    @Test("chained: matches the original remote-add step on seeded random scenarios")
    func chainedRandom() {
        var rng = FolderStateLCG(state: 0x5F01_DE25_7A7E_0003)
        var seen: [RemoteAddGate.LocalDecision: Int] = [:]
        for _ in 0..<5_000 {
            let attributes: FolderStateScenario.Attributes
            switch rng.next() % 6 {
            case 0: attributes = .unreadable
            case 1: attributes = .noDate
            default:
                let age = (Double(rng.next() % 2_400_000) - 1_200_000) / 1_000
                attributes = .date(Self.t0.addingTimeInterval(-age))
            }
            let s = FolderStateScenario(complete: rng.bool(), attributes: attributes, now: Self.t0)
            let folderExists = rng.next() % 4 != 0

            let refProbe = FolderStateProbe(s)
            let newProbe = FolderStateProbe(s)
            let expected = Self.referenceLocal(folderExists: folderExists, refProbe)
            let actual = Self.framedLocal(folderExists: folderExists, newProbe)
            #expect(actual == expected, "folder=\(folderExists) \(s)")
            #expect(newProbe.fileSystemEvents == refProbe.fileSystemEvents, "folder=\(folderExists) \(s)")
            seen[actual, default: 0] += 1
        }
        // Every decision was reached.
        for decision in [
            RemoteAddGate.LocalDecision.loadLocal, .clearLeftoversThenConsiderFetch, .considerFetch, .skip,
        ] {
            #expect((seen[decision] ?? 0) > 100, "\(decision)")
        }
    }
}
