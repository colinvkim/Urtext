import Foundation
import Testing
import CSQLite
import RecountCore
@testable import RecountApp

@Suite("Navigation and statistics cache", .serialized)
@MainActor
struct NavigationTests {
    private var fixture: MessageDataset {
        MessageDataset(messages: [
            MessageRecord(id: "a1", date: .now, conversationID: "alice", senderID: "a", isFromMe: false),
            MessageRecord(id: "a2", date: .now, conversationID: "alice", senderID: nil, isFromMe: true),
            MessageRecord(id: "b1", date: .now, conversationID: "bob", senderID: nil, isFromMe: true),
            MessageRecord(id: "g1", date: .now, conversationID: "group", senderID: "a", isFromMe: false),
            MessageRecord(id: "g2", date: .now, conversationID: "group", senderID: nil, isFromMe: true)
        ], people: [Person(id: "a", address: "alice@example.com"), Person(id: "b", address: "bob@example.com")], conversations: [
            Conversation(id: "alice", title: "Alice", participantIDs: ["a"], isGroup: false),
            Conversation(id: "bob", title: "Bob", participantIDs: ["b"], isGroup: false),
            Conversation(id: "group", title: "Friends", participantIDs: ["a", "b"], isGroup: true)
        ])
    }

    private func makeStore(using calculator: any StatisticsCalculating) -> (AppStore, UserDefaults, String) {
        let suite = "dev.recount.navigation-tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        return (AppStore(defaults: defaults, contactsAuthorized: { false }, statisticsCalculator: calculator), defaults, suite)
    }

    @Test("Switching sections preserves list state and does not calculate statistics")
    func sectionsReuseSummary() async throws {
        let calculator = RecordingStatisticsCalculator()
        let (store, defaults, suite) = makeStore(using: calculator)
        defer { defaults.removePersistentDomain(forName: suite) }
        store.dataset = fixture
        store.refreshStatistics()
        try await waitForStatistics(store)

        store.navigate(to: .people)
        store.search = "alice"
        store.peopleSelectionID = "a"
        store.navigate(to: .groups)
        store.search = "friends"
        store.groupSelectionID = "group"
        store.navigate(to: .overview)
        store.navigate(to: .people)

        #expect(store.search == "alice")
        #expect(store.groupsSearch == "friends")
        #expect(store.peopleSelectionID == "a")
        #expect(store.groupSelectionID == "group")
        #expect(store.selectedPersonID == nil)
        #expect(store.selectedGroupID == nil)
        #expect(!store.isCalculating)
        #expect(store.report?.total == 5)
        #expect(await calculator.summaryCalls == 1)
        #expect(await calculator.detailCalls.isEmpty)
    }

    @Test("Details are calculated lazily once per scope without rebuilding the summary")
    func detailsAreCachedByScope() async throws {
        let calculator = RecordingStatisticsCalculator()
        let (store, defaults, suite) = makeStore(using: calculator)
        defer { defaults.removePersistentDomain(forName: suite) }
        store.dataset = fixture
        store.refreshStatistics()
        try await waitForStatistics(store)

        store.openPerson("a")
        #expect(store.report == nil)
        #expect(store.people.count == 2)
        #expect(store.overviewReport?.total == 5)
        try await waitForStatistics(store)
        #expect(store.report?.total == 2)
        store.openPerson("b")
        #expect(store.report == nil)
        #expect(store.report(for: .person("a"))?.total == 2)
        try await waitForStatistics(store)
        #expect(store.report?.total == 1)
        store.openGroup("group")
        try await waitForStatistics(store)
        #expect(store.report?.total == 2)

        store.navigate(to: .people)
        #expect(store.selectedPersonID == "b")
        #expect(store.report?.total == 1)
        #expect(!store.isCalculating)
        store.openPerson("a")
        #expect(store.report?.total == 2)
        #expect(!store.isCalculating)
        store.goBack()
        store.openPerson("a")
        #expect(store.report?.total == 2)
        #expect(!store.isCalculating)
        #expect(await calculator.summaryCalls == 1)
        #expect(await calculator.detailCalls == [.person("a"), .person("b"), .group("group")])
    }

    @Test("Back and Find close only the active detail while preserving searches and highlights")
    func backAndSearchPreserveBrowsing() async throws {
        let calculator = RecordingStatisticsCalculator()
        let (store, defaults, suite) = makeStore(using: calculator)
        defer { defaults.removePersistentDomain(forName: suite) }
        store.dataset = fixture
        store.refreshStatistics()
        try await waitForStatistics(store)
        store.peopleSearch = "alice"
        store.groupsSearch = "friends"
        store.openPerson("a")
        store.openGroup("group")
        #expect(store.canGoBack)
        store.goBack()
        #expect(!store.canGoBack)
        #expect(store.selectedGroupID == nil)
        #expect(store.groupSelectionID == "group")
        #expect(store.selectedPersonID == "a")

        store.navigate(to: .people)
        #expect(store.canGoBack)
        store.focusSearch()
        #expect(!store.canGoBack)
        #expect(store.selectedPersonID == nil)
        #expect(store.peopleSelectionID == "a")
        #expect(store.search == "alice")
        #expect(store.groupsSearch == "friends")
        #expect(store.searchFocusRequest == 1)
        #expect(store.searchFocusSection == .people)
        store.navigate(to: .people)
        #expect(store.searchFocusSection == .people)
        store.navigate(to: .overview)
        #expect(store.searchFocusSection == nil)
        store.focusSearch()
        #expect(store.searchFocusRequest == 1)
        #expect(await calculator.summaryCalls == 1)
    }

    @Test("Stale table rows cannot open people or groups missing from the new dataset")
    func staleRowsDoNotChangeNavigation() async throws {
        let calculator = RecordingStatisticsCalculator()
        let (store, defaults, suite) = makeStore(using: calculator)
        defer { defaults.removePersistentDomain(forName: suite) }
        store.dataset = fixture
        store.refreshStatistics()
        try await waitForStatistics(store)
        store.navigate(to: .people)
        store.peopleSelectionID = "b"

        // A refresh can install new metadata while the old table is still visible.
        var replacement = fixture
        replacement.people.removeAll { $0.id == "a" }
        replacement.conversations.removeAll { $0.isGroup }
        store.dataset = replacement
        #expect(store.people.contains { $0.id == "a" })
        #expect(store.groups.contains { $0.id == "group" })
        store.openPerson("a")
        store.openGroup("group")
        store.openGroup("alice") // A direct conversation is not a group.

        #expect(store.section == .people)
        #expect(store.selectedPersonID == nil)
        #expect(store.selectedGroupID == nil)
        #expect(store.peopleSelectionID == "b")
        #expect(store.groupSelectionID == nil)
        #expect(!store.canGoBack)
        #expect(await calculator.detailCalls.isEmpty)
    }

    @Test("A slower detail result never replaces the person currently being viewed")
    func outOfOrderDetailsStayWithTheirScope() async throws {
        let calculator = RecordingStatisticsCalculator()
        let gate = StatisticsGate()
        await calculator.pauseNextDetail(.person("a"), at: gate)
        let (store, defaults, suite) = makeStore(using: calculator)
        defer { defaults.removePersistentDomain(forName: suite) }
        store.dataset = fixture
        store.refreshStatistics()
        try await waitForStatistics(store)
        store.openPerson("a")
        try await waitUntil { await gate.isWaiting }
        store.openPerson("b")
        try await waitForStatistics(store)
        #expect(store.report?.total == 1)
        #expect(store.report(for: .person("a")) == nil)

        await gate.release()
        try await waitUntil { store.report(for: .person("a")) != nil }
        #expect(store.selectedPersonID == "b")
        #expect(store.report?.total == 1)
        #expect(store.report(for: .person("a"))?.total == 2)
        #expect(await calculator.summaryCalls == 1)
    }

    @Test("Date refreshes retain visible lists while invalidating cached detail reports")
    func dateChangesRefreshSummaryAndDetails() async throws {
        let calculator = RecordingStatisticsCalculator()
        let (store, defaults, suite) = makeStore(using: calculator)
        defer { defaults.removePersistentDomain(forName: suite) }
        store.dataset = fixture
        store.refreshStatistics()
        try await waitForStatistics(store)
        store.openPerson("a")
        try await waitForStatistics(store)
        let gate = StatisticsGate()
        await calculator.pauseNextSummary(at: gate)

        store.preset = .lastYear
        store.refreshStatistics()
        #expect(store.isCalculating)
        #expect(store.overviewReport?.total == 5)
        #expect(store.people.count == 2)
        #expect(store.groups.count == 1)
        #expect(store.report == nil)
        #expect(store.report(for: .person("a")) == nil)
        try await waitUntil { await gate.isWaiting }
        await gate.release()
        try await waitForStatistics(store)

        #expect(store.report?.total == 0)
        #expect(store.overviewReport?.total == 0)
        #expect(store.people.isEmpty)
        #expect(store.groups.isEmpty)
        #expect(await calculator.summaryCalls == 2)
        #expect(await calculator.detailCalls == [.person("a"), .person("a")])
    }

    @Test("An older summary cannot overwrite a newer date and exclusion calculation")
    func obsoleteSummariesAreDiscarded() async throws {
        let calculator = RecordingStatisticsCalculator()
        let (store, defaults, suite) = makeStore(using: calculator)
        defer { defaults.removePersistentDomain(forName: suite) }
        store.dataset = fixture
        store.refreshStatistics()
        try await waitForStatistics(store)
        let gate = StatisticsGate()
        await calculator.pauseNextSummary(at: gate)
        store.preset = .lastYear
        store.refreshStatistics()
        try await waitUntil { await gate.isWaiting }
        store.preset = .thisYear
        store.toggleExclusion(personID: "a")
        try await waitForStatistics(store)
        #expect(store.report?.total == 3)

        await gate.release()
        try await waitUntil { await calculator.completedSummaries == 3 }
        await Task.yield()
        #expect(store.report?.total == 3)
        #expect(store.people.map(\.id) == ["b"])
        #expect(store.report?.groupCount == 2)
        #expect(!store.isCalculating)
    }

    @Test("An excluded person's old detail cannot repopulate an invalidated cache")
    func obsoleteDetailsAreDiscarded() async throws {
        let calculator = RecordingStatisticsCalculator()
        let gate = StatisticsGate()
        await calculator.pauseNextDetail(.person("a"), at: gate)
        let (store, defaults, suite) = makeStore(using: calculator)
        defer { defaults.removePersistentDomain(forName: suite) }
        store.dataset = fixture
        store.refreshStatistics()
        try await waitForStatistics(store)
        store.openPerson("a")
        try await waitUntil { await gate.isWaiting }
        store.toggleExclusion(personID: "a")
        try await waitForStatistics(store)
        #expect(store.report?.total == 0)
        #expect(store.overviewReport?.total == 3)

        await gate.release()
        try await waitUntil { await calculator.completedDetails == 2 }
        await Task.yield()
        #expect(store.report(for: .person("a"))?.total == 0)
        #expect(store.report?.total == 0)
        #expect(await calculator.summaryCalls == 2)
    }

    @Test("Refreshing the same database retains browsing state; opening another source resets it")
    func sameSourceImportPreservesBrowsing() async throws {
        let calculator = RecordingStatisticsCalculator()
        let (store, defaults, suite) = makeStore(using: calculator)
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = try fixtureDatabase()
        let second = try fixtureDatabase()
        defer { try? FileManager.default.removeItem(at: first); try? FileManager.default.removeItem(at: second) }
        await store.importMessages(from: first)
        try await waitForStatistics(store)
        let person = try #require(store.dataset?.people.first)
        store.peopleSearch = "alice"
        store.groupsSearch = "friends"
        store.openPerson(person.id)
        try await waitForStatistics(store)

        await store.importMessages(from: first)
        try await waitForStatistics(store)
        #expect(store.section == .people)
        #expect(store.selectedPersonID == person.id)
        #expect(store.peopleSelectionID == person.id)
        #expect(store.peopleSearch == "alice")
        #expect(store.groupsSearch == "friends")
        #expect(store.report?.total == 1)

        await store.importMessages(from: second)
        try await waitForStatistics(store)
        #expect(store.section == .overview)
        #expect(store.selectedPersonID == nil)
        #expect(store.peopleSelectionID == nil)
        #expect(store.peopleSearch.isEmpty)
        #expect(store.groupsSearch.isEmpty)
    }

    private func fixtureDatabase() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("recount-navigation-\(UUID().uuidString).db")
        var database: OpaquePointer?
        guard sqlite3_open(url.path, &database) == SQLITE_OK else { throw CocoaError(.fileWriteUnknown) }
        defer { sqlite3_close(database) }
        let timestamp = Int64(Date.now.timeIntervalSinceReferenceDate * 1_000_000_000)
        let sql = """
            CREATE TABLE message(guid TEXT, date INTEGER, is_from_me INTEGER, handle_id INTEGER);
            CREATE TABLE handle(id TEXT);
            CREATE TABLE chat(style INTEGER, chat_identifier TEXT);
            CREATE TABLE chat_handle_join(chat_id INTEGER, handle_id INTEGER);
            CREATE TABLE chat_message_join(chat_id INTEGER, message_id INTEGER);
            INSERT INTO handle VALUES ('alice@example.com');
            INSERT INTO chat VALUES (45, 'alice@example.com');
            INSERT INTO chat_handle_join VALUES (1, 1);
            INSERT INTO message VALUES ('test-message', \(timestamp), 0, 1);
            INSERT INTO chat_message_join VALUES (1, 1);
            """
        guard sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK else { throw CocoaError(.fileWriteUnknown) }
        return url
    }
}

/// These gates release already computed results, including after cancellation, to exercise publication guards.
private actor StatisticsGate {
    private var continuation: CheckedContinuation<Void, Never>?
    var isWaiting: Bool { continuation != nil }
    func wait() async { await withCheckedContinuation { continuation = $0 } }
    func release() { continuation?.resume(); continuation = nil }
}

private actor RecordingStatisticsCalculator: StatisticsCalculating {
    private var nextSummaryGate: StatisticsGate?
    private var nextDetailGates: [StatisticsScope: StatisticsGate] = [:]
    var summaryCalls = 0
    var detailCalls: [StatisticsScope] = []
    var completedSummaries = 0
    var completedDetails = 0

    func pauseNextSummary(at gate: StatisticsGate) { nextSummaryGate = gate }
    func pauseNextDetail(_ scope: StatisticsScope, at gate: StatisticsGate) { nextDetailGates[scope] = gate }

    func summary(for input: StatisticsCalculationInput) async -> StatisticsSummary? {
        summaryCalls += 1
        let gate = nextSummaryGate
        nextSummaryGate = nil
        let result = await LocalStatisticsCalculator().summary(for: input)
        if let gate { await gate.wait() }
        completedSummaries += 1
        return result
    }

    func report(for scope: StatisticsScope, in range: DateRange, using engine: StatisticsEngine) async -> StatisticsReport? {
        detailCalls.append(scope)
        let gate = nextDetailGates.removeValue(forKey: scope)
        let result = await LocalStatisticsCalculator().report(for: scope, in: range, using: engine)
        if let gate { await gate.wait() }
        completedDetails += 1
        return result
    }
}
