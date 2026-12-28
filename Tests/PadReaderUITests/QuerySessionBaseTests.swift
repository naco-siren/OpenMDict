import Combine
import Foundation
import PadReaderCore
import PadReaderUI
import Testing

/// Pins when a query session searches, with what, and what its settled flag
/// publishes; then runs a whole search in the fake domain.
@MainActor
@Suite
struct QuerySessionBaseTests {

    // MARK: - Helpers

    /// A place to search: equal by id, whatever the copy, as a live object
    /// with an id is.
    struct Place: Equatable {
        let id: String
        var copy = 1
        static func == (lhs: Place, rhs: Place) -> Bool { lhs.id == rhs.id }
    }

    /// Notes what the base asks of it and what it publishes, in order.
    @MainActor
    final class RecordingSession: QuerySessionBase<Place> {
        var events: [String] = []
        /// What the next searches return.
        var makeTask: (() -> Task<Void, Never>)?
        private var subscription: AnyCancellable?

        init(debounce: Int) {
            super.init(context: Place(id: "nowhere"), queryDebounceMilliseconds: debounce)
            subscription = $isSettled.sink { [weak self] in self?.events.append("settled \($0)") }
        }

        override func search(query: String, context: Place) -> Task<Void, Never>? {
            events.append("search \"\(query)\" in \(context.id) \(context.copy)")
            return makeTask?()
        }

        override func queryDidChange() {
            events.append("changed to \"\(currentQuery)\"")
        }

        /// The events since the last call.
        func takeEvents() -> [String] {
            defer { events = [] }
            return events
        }
    }

    /// A session whose first search has run, its events taken.
    private func searchedSession(debounce: Int = 20) async throws -> RecordingSession {
        let session = RecordingSession(debounce: debounce)
        try await ListTestPersistence.waitUntil("the first search ran") { session.events.count == 2 }
        #expect(session.takeEvents() == ["settled true", "search \"\" in nowhere 1"])
        return session
    }

    /// Far longer than any test runs.
    private static let never = 600_000

    // MARK: - When it searches

    @Test("The first search comes after the wait, with the input set by then")
    func firstSearch() async throws {
        let session = RecordingSession(debounce: 20)
        session.updateQuery("harbour")
        session.setContext(Place(id: "letters"))
        #expect(session.takeEvents() == ["settled true", "settled false", "changed to \"harbour\""])
        try await ListTestPersistence.waitUntil("the search ran") { !session.events.isEmpty }
        #expect(session.takeEvents() == ["search \"harbour\" in letters 1"])
    }

    @Test("Before the first search neither a context nor searchAgain() searches")
    func nothingBeforeTheFirstSearch() {
        let session = RecordingSession(debounce: Self.never)
        session.setContext(Place(id: "letters"))
        session.searchAgain()
        #expect(session.takeEvents() == ["settled true"])
        #expect(session.currentContext.id == "letters")
    }

    @Test("No search starts while the wait it was given has not passed")
    func waitsAsLongAsTold() async throws {
        let patient = RecordingSession(debounce: Self.never)
        patient.updateQuery("ha")
        // A session with a short wait, made later, has searched meanwhile.
        _ = try await searchedSession()
        #expect(patient.takeEvents() == ["settled true", "settled false", "changed to \"ha\""])
    }

    @Test("Typing searches once, for the last text")
    func typing() async throws {
        let session = try await searchedSession(debounce: 100)
        for text in ["h", "ha", "har"] { session.updateQuery(text) }
        #expect(session.currentQuery == "har")
        try await ListTestPersistence.waitUntil("the search ran") { session.events.last?.hasPrefix("search") == true }
        #expect(session.takeEvents() == [
            "settled false", "changed to \"h\"", "settled false", "changed to \"ha\"",
            "settled false", "changed to \"har\"", "search \"har\" in nowhere 1",
        ])
    }

    @Test("A text that differs from the last only by a space or by case is searched")
    func almostTheSameText() async throws {
        let session = try await searchedSession()
        for text in ["ha", "ha ", "Ha "] {
            session.updateQuery(text)
            try await ListTestPersistence.waitUntil("the search ran") { session.events.count == 3 }
            #expect(session.takeEvents() == [
                "settled false", "changed to \"\(text)\"", "search \"\(text)\" in nowhere 1",
            ])
        }
    }

    @Test("A text that returns within the wait to the one last searched starts no search and stays unsettled")
    func typedAndTakenBack() async throws {
        let session = try await searchedSession(debounce: 60)
        session.updateQuery("h")
        session.updateQuery("")
        #expect(session.takeEvents() == ["settled false", "changed to \"h\"", "changed to \"\""])
        // A session made later with the same wait has searched by now, so
        // this one's wait is over too.
        _ = try await searchedSession(debounce: 60)
        #expect(session.takeEvents().isEmpty)
        #expect(!session.isSettled)
        session.searchAgain()
        #expect(session.takeEvents() == ["search \"\" in nowhere 1"])
    }

    @Test("A different context searches at once, for the query last searched")
    func contextChange() async throws {
        let session = try await searchedSession()
        session.updateQuery("ha")
        try await ListTestPersistence.waitUntil("the search ran") { session.events.count == 3 }
        _ = session.takeEvents()
        session.updateQuery("har")
        session.setContext(Place(id: "letters"))
        #expect(session.takeEvents() == ["settled false", "changed to \"har\"", "search \"ha\" in letters 1"])
    }

    @Test("An equal context does not search, and later searches keep the first of the two")
    func equalContext() async throws {
        let session = try await searchedSession()
        session.setContext(Place(id: "letters"))
        _ = session.takeEvents()
        session.setContext(Place(id: "letters", copy: 2))
        #expect(session.takeEvents().isEmpty)
        #expect(session.currentContext.copy == 2)
        session.searchAgain()
        #expect(session.takeEvents() == ["search \"\" in letters 1"])
    }

    @Test("searchAgain() repeats the last search at once")
    func searchAgain() async throws {
        let session = try await searchedSession()
        session.searchAgain()
        session.searchAgain()
        #expect(session.takeEvents() == ["search \"\" in nowhere 1", "search \"\" in nowhere 1"])
    }

    // MARK: - The query and the flag

    @Test("The text a session holds is ignored; any other, also a trailing space, is a new query")
    func sameText() {
        let session = RecordingSession(debounce: Self.never)
        session.updateQuery("")
        session.updateQuery("ha")
        session.updateQuery("ha")
        session.updateQuery("ha ")
        session.updateQuery("")
        #expect(session.takeEvents() == [
            "settled true",
            "settled false", "changed to \"ha\"",
            "settled false", "changed to \"ha \"",
            "changed to \"\"",
        ])
    }

    @Test("Clearing empties the query, then settles, also when there is nothing to clear")
    func clear() {
        let session = RecordingSession(debounce: Self.never)
        session.updateQuery("ha")
        _ = session.takeEvents()
        session.clearSearch()
        #expect(session.currentQuery == "")
        #expect(session.takeEvents() == ["changed to \"\"", "settled true"])
        session.clearSearch()
        #expect(session.takeEvents() == ["settled true"])
    }

    @Test("Until the wait after clearing is over, a different context searches the text last searched")
    func contextAfterClearing() async throws {
        let session = try await searchedSession()
        session.updateQuery("ha")
        try await ListTestPersistence.waitUntil("the search ran") { session.events.count == 3 }
        _ = session.takeEvents()
        session.clearSearch()
        session.setContext(Place(id: "letters"))
        #expect(session.takeEvents() == ["changed to \"\"", "settled true", "search \"ha\" in letters 1"])
    }

    @Test("The text last searched, set again before the wait after clearing is over, starts no search")
    func sameTextAfterClearing() async throws {
        let session = try await searchedSession()
        session.updateQuery("ha")
        try await ListTestPersistence.waitUntil("the search ran") { session.events.count == 3 }
        _ = session.takeEvents()
        session.clearSearch()
        session.updateQuery("ha")
        #expect(session.takeEvents() == [
            "changed to \"\"", "settled true", "settled false", "changed to \"ha\"",
        ])
        _ = try await searchedSession()
        #expect(session.takeEvents().isEmpty)
        #expect(!session.isSettled)
    }

    // MARK: - Tasks and lifetime

    @Test("The next search and clearing each cancel the task of the last search; typing does not")
    func cancelsTheLastTask() async throws {
        let session = try await searchedSession()
        var tasks: [Task<Void, Never>] = []
        session.makeTask = {
            let task = Task<Void, Never> { try? await Task.sleep(nanoseconds: 60_000_000_000) }
            tasks.append(task)
            return task
        }
        session.searchAgain()
        session.searchAgain()
        #expect(tasks.map(\.isCancelled) == [true, false])
        session.updateQuery("h")
        session.updateQuery("")
        #expect(tasks.map(\.isCancelled) == [true, false])
        session.clearSearch()
        #expect(tasks.map(\.isCancelled) == [true, true])
    }

    @Test("Nothing but its owner keeps a session, and its release cancels nothing")
    func lifetime() async throws {
        weak var session: RecordingSession?
        let task = Task<Void, Never> { try? await Task.sleep(nanoseconds: 60_000_000_000) }
        defer { task.cancel() }
        do {
            let owned = try await searchedSession()
            owned.makeTask = { task }
            owned.searchAgain()
            owned.updateQuery("ha")
            session = owned
        }
        #expect(session == nil)
        #expect(!task.isCancelled)
        // Its wait for further typing ends with nobody to search.
        _ = try await searchedSession()
    }

    // MARK: - A whole search

    @Test("A single-stage session in the fake domain searches, settles and drops what it found")
    func fakeSession() async throws {
        let session = FakeQuerySession(queryDebounceMilliseconds: 20)
        session.setContext(.collection(FakeReferenceDomain.everything.id))
        session.updateQuery("harbour ")
        #expect(!session.isSettled)
        try await ListTestPersistence.waitUntil("the search settled") { session.isSettled }
        #expect(session.found.map(\.title) == ["From the Harbour Office", "From the Harbour Office, postscript"])

        session.setContext(.source(FakeReferenceDomain.ledgers.id))
        #expect(session.found.isEmpty && !session.isSettled)
        try await ListTestPersistence.waitUntil("the search settled") { session.isSettled }
        #expect(session.found.isEmpty)

        session.updateQuery("stock")
        try await ListTestPersistence.waitUntil("the search settled") { session.isSettled }
        #expect(session.found.map(\.title) == ["Stock Taken at Midsummer"])

        session.clearSearch()
        #expect(session.isSettled && session.found.isEmpty)

        session.setContext(nil)
        #expect(session.isSettled && session.found.isEmpty)
    }

    // MARK: - As a list reads it

    @Test("A session gives its sections on subscription, then each time they are set; its status line is nil until it sets one")
    func sections() async throws {
        let fake = FakeQuerySession(queryDebounceMilliseconds: 1)
        fake.setContext(.collection(FakeReferenceDomain.everything.id))
        let session: any QuerySession = fake
        var updates: [[String]] = [], flags: [Bool] = [], messages: [String?] = []
        var subscriptions = Set<AnyCancellable>()
        session.sectionUpdates.sink { updates.append([$0.title] + $0.rows.map(\.title)) }.store(in: &subscriptions)
        session.isSettledPublisher.sink { flags.append($0) }.store(in: &subscriptions)
        session.statusMessagePublisher.sink { messages.append($0) }.store(in: &subscriptions)
        #expect(updates == [["Papers"]])
        #expect(flags == [true])

        session.updateQuery("winter")
        try await ListTestPersistence.waitUntil("the search settled") { flags.count > 1 && flags.last == true }
        #expect(updates.last == ["Papers", "A Reply in Winter"])
        let row = try #require(session.sections.first?.rows.first)
        #expect(row == FakeReferenceDomain.queryRow(FakeReferenceDomain.letters.papers[2], in: FakeReferenceDomain.letters))
        #expect(session.sections.map(\.id) == ["papers"])
        #expect(session.statusMessage == nil)
        #expect(messages == [nil])
        fake.statusMessage = "Asking the night clerk"
        #expect(session.statusMessage == "Asking the night clerk")
        #expect(messages == [nil, "Asking the night clerk"])
    }

    @Test("An action says what it opens or searches for, and nothing for the other")
    func rowActions() {
        let entry = EntryReference(sourceID: "box", key: "a/1")
        let open = QueryRowAction.open(entry, fragment: "p2")
        #expect(open.opened?.entry == entry)
        #expect(open.opened?.fragment == "p2")
        #expect(open.searched == nil)
        let here = QueryRowAction.search("harbour")
        #expect(here.opened == nil)
        #expect(here.searched?.text == "harbour")
        #expect(here.searched?.scopeID == nil)
        #expect(QueryRowAction.search("harbour", scopeID: "titles").searched?.scopeID == "titles")
    }
}
