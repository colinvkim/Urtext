import Foundation
import Testing
import CSQLite
import RecountCore
@testable import RecountApp

@Suite("Navigation and statistics cache", .serialized)
@MainActor
struct NavigationTests {
    private let source = DataSource.database(URL(fileURLWithPath: "/tmp/recount-navigation.db"))

    private var fixture: MessageDataset {
        MessageDataset(messages: [
            MessageRecord(id: "a1", date: .now, conversationID: "alice", senderID: "a", isFromMe: false),
            MessageRecord(id: "a2", date: .now, conversationID: "alice", senderID: nil, isFromMe: true),
            MessageRecord(id: "b1", date: .now, conversationID: "bob", senderID: nil, isFromMe: true),
            MessageRecord(id: "g1", date: .now, conversationID: "group", senderID: "a", isFromMe: false),
            MessageRecord(id: "g2", date: .now, conversationID: "group", senderID: nil, isFromMe: true)
        ], people: [Person(id: "a", addresses: ["alice@example.com"]), Person(id: "b", addresses: ["bob@example.com"])], conversations: [
            Conversation(id: "alice", title: "Alice", participantIDs: ["a"], isGroup: false),
            Conversation(id: "bob", title: "Bob", participantIDs: ["b"], isGroup: false),
            Conversation(id: "group", title: "Friends", participantIDs: ["a", "b"], isGroup: true)
        ])
    }

    private func makeStore(using calculator: any StatisticsCalculating) -> (AppStore, UserDefaults, String) {
        let suite = "dev.recount.navigation-tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        return (AppStore(defaults: defaults, contactAccess: { .denied }, statisticsCalculator: calculator), defaults, suite)
    }

    @Test("Each section keeps its own stack, open pushes onto the current one, and switching recalculates nothing")
    func pathsArePerSection() async throws {
        let calculator = RecordingStatisticsCalculator()
        let (store, defaults, suite) = makeStore(using: calculator)
        defer { defaults.removePersistentDomain(forName: suite) }
        store.install(fixture, from: source)
        try await waitForStatistics(store)

        store.open(.person("a"))
        #expect(store.path == [.person("a")])
        store.section = .groups
        #expect(store.path.isEmpty)
        store.open(.group("group"))
        store.open(.person("b"))
        store.open(.all)
        #expect(store.path == [.group("group"), .person("b")])

        store.section = .overview
        #expect(store.path == [.person("a")])
        store.path.removeLast()
        #expect(store.path.isEmpty)
        store.section = .groups
        #expect(store.path == [.group("group"), .person("b")])
        #expect(!store.isCalculating)
        #expect(await calculator.summaryCalls == 1)
        #expect(await calculator.detailCalls.isEmpty)
    }

    /// Seven people. This year p1 is busiest and p7 quietest; last year the order is reversed.
    private var sevenPeople: MessageDataset {
        let lastYear = Calendar.current.date(byAdding: .year, value: -1, to: .now)!
        var messages: [MessageRecord] = []
        for index in 1...7 {
            for count in 0..<(10 - index) {
                messages.append(MessageRecord(id: "now-\(index)-\(count)", date: .now, conversationID: "c\(index)",
                                              senderID: "p\(index)", isFromMe: false))
            }
            for count in 0..<(index + 2) {
                messages.append(MessageRecord(id: "then-\(index)-\(count)", date: lastYear, conversationID: "c\(index)",
                                              senderID: nil, isFromMe: true))
            }
        }
        return MessageDataset(messages: messages,
                              people: (1...7).map { Person(id: "p\($0)", addresses: ["p\($0)@example.com"]) },
                              conversations: (1...7).map { Conversation(id: "c\($0)", participantIDs: ["p\($0)"], isGroup: false) })
    }

    @Test("Top people are the five busiest in the selected period, without hidden people")
    func topPeopleFollowPeriodAndHiding() async throws {
        let (store, defaults, suite) = makeStore(using: LocalStatisticsCalculator())
        defer { defaults.removePersistentDomain(forName: suite) }
        store.install(sevenPeople, from: source)
        try await waitForStatistics(store)
        #expect(store.topPeople.map(\.id) == ["p1", "p2", "p3", "p4", "p5"])

        store.preset = .lastYear
        store.refreshStatistics()
        try await waitForStatistics(store)
        #expect(store.topPeople.map(\.id) == ["p7", "p6", "p5", "p4", "p3"])

        store.setHidden(true, .person("p6"))
        try await waitForStatistics(store)
        #expect(store.topPeople.map(\.id) == ["p7", "p5", "p4", "p3", "p2"])
    }

    @Test("A top person opens on People with their row selected, and Back or People returns to the list")
    func sidebarOpensTopPeopleOnPeople() async throws {
        let (store, defaults, suite) = makeStore(using: LocalStatisticsCalculator())
        defer { defaults.removePersistentDomain(forName: suite) }
        store.install(sevenPeople, from: source)
        try await waitForStatistics(store)
        #expect(store.sidebarSelection == .section(.overview))

        store.sidebarSelection = .page(.person("p2"))
        #expect(store.section == .people)
        #expect(store.path == [.person("p2")])
        #expect(store.peopleSelection == "p2")
        #expect(store.sidebarSelection == .page(.person("p2")))
        #expect(store.paths[.overview, default: []].isEmpty)

        store.path.removeLast()
        #expect(store.sidebarSelection == .section(.people))
        #expect(store.peopleSelection == "p2")

        store.sidebarSelection = .page(.person("p3"))
        store.sidebarSelection = .section(.groups)
        #expect(store.path.isEmpty)
        store.sidebarSelection = .section(.people)
        #expect(store.path == [.person("p3")])
        #expect(store.sidebarSelection == .page(.person("p3")))
        store.sidebarSelection = .section(.people)
        #expect(store.path.isEmpty)
        #expect(store.sidebarSelection == .section(.people))
    }

    @Test("A person outside the top five leaves People selected in the sidebar")
    func sidebarSelectsPeopleForOtherPeople() async throws {
        let (store, defaults, suite) = makeStore(using: LocalStatisticsCalculator())
        defer { defaults.removePersistentDomain(forName: suite) }
        store.install(sevenPeople, from: source)
        try await waitForStatistics(store)
        store.section = .people
        store.open(.person("p7"))
        #expect(store.sidebarSelection == .section(.people))

        store.section = .overview
        store.open(.person("p1"))
        #expect(store.sidebarSelection == .section(.overview))
    }

    @Test("Searching from the Overview finds people and groups, and Return opens a person on People")
    func searchFromOverviewOpensPerson() async throws {
        let (store, defaults, suite) = makeStore(using: LocalStatisticsCalculator())
        defer { defaults.removePersistentDomain(forName: suite) }
        store.install(fixture, from: source)
        try await waitForStatistics(store)
        #expect(store.searchResults == nil)

        store.search = "alice"
        #expect(store.searchResults?.people.map(\.id) == ["a"])
        #expect(store.searchResults?.groups.map(\.id) == ["group"])
        store.openFirstSearchResult()
        #expect(store.section == .people)
        #expect(store.path == [.person("a")])
        #expect(store.peopleSelection == "a")
        #expect(store.sidebarSelection == .page(.person("a")))
        #expect(store.paths[.overview, default: []].isEmpty)
        #expect(store.search.isEmpty)
        #expect(store.searchResults == nil)
    }

    @Test("Searching from a person's page opens a group on Groups and keeps the person on People")
    func searchFromPersonOpensGroup() async throws {
        let (store, defaults, suite) = makeStore(using: LocalStatisticsCalculator())
        defer { defaults.removePersistentDomain(forName: suite) }
        store.install(fixture, from: source)
        try await waitForStatistics(store)
        store.sidebarSelection = .page(.person("b"))

        store.search = " FRIENDS "
        #expect(store.searchResults?.people.isEmpty == true)
        store.sidebarSelection = .page(.group("group"))
        #expect(store.section == .groups)
        #expect(store.path == [.group("group")])
        #expect(store.groupSelection == "group")
        #expect(store.paths[.people] == [.person("b")])
        #expect(store.search.isEmpty)
    }

    @Test("Search leaves out hidden people, and Return with no results goes nowhere")
    func searchSkipsHiddenPeople() async throws {
        let (store, defaults, suite) = makeStore(using: LocalStatisticsCalculator())
        defer { defaults.removePersistentDomain(forName: suite) }
        store.install(fixture, from: source)
        try await waitForStatistics(store)
        store.setHidden(true, .person("b"))
        try await waitForStatistics(store)

        store.search = "bob"
        #expect(store.searchResults?.people.isEmpty == true)
        store.search = "nobody"
        #expect(store.searchResults?.first == nil)
        store.openFirstSearchResult()
        #expect(store.section == .overview)
        #expect(store.paths.values.joined().isEmpty)
        #expect(store.search == "nobody")
    }

    @Test("Details are calculated lazily once per scope without rebuilding the summary")
    func detailsAreCachedByScope() async throws {
        let calculator = RecordingStatisticsCalculator()
        let (store, defaults, suite) = makeStore(using: calculator)
        defer { defaults.removePersistentDomain(forName: suite) }
        store.install(fixture, from: source)
        try await waitForStatistics(store)
        #expect(store.report(for: .person("a")) == nil)

        async let first: Void = store.loadReport(for: .person("a"))
        async let second: Void = store.loadReport(for: .person("a"))
        _ = await (first, second)
        #expect(store.report(for: .person("a"))?.total == 2)
        await store.loadReport(for: .person("b"))
        #expect(store.report(for: .person("b"))?.total == 1)
        await store.loadReport(for: .group("group"))
        #expect(store.report(for: .group("group"))?.total == 2)

        await store.loadReport(for: .person("a"))
        await store.loadReport(for: .person("b"))
        #expect(store.overviewReport?.total == 5)
        #expect(store.people.count == 2)
        #expect(await calculator.summaryCalls == 1)
        #expect(await calculator.detailCalls == [.person("a"), .person("b"), .group("group")])
    }

    @Test("Stale table rows cannot open people or groups missing from refreshed data")
    func staleRowsDoNotChangeNavigation() async throws {
        let calculator = RecordingStatisticsCalculator()
        let (store, defaults, suite) = makeStore(using: calculator)
        defer { defaults.removePersistentDomain(forName: suite) }
        store.install(fixture, from: source)
        try await waitForStatistics(store)
        store.section = .groups
        store.open(.group("group"))
        store.section = .people
        store.peopleSelection = "b"
        store.open(.person("b"))

        // A refresh can install new metadata while the old table is still visible.
        var replacement = fixture
        replacement.people.removeAll { $0.id == "a" }
        replacement.conversations.removeAll { $0.isGroup }
        store.install(replacement, from: source)
        #expect(store.people.contains { $0.id == "a" })
        #expect(store.groups.contains { $0.id == "group" })
        store.open(.person("a"))
        store.open(.group("group"))
        store.open(.group("alice")) // A direct conversation is not a group.

        #expect(store.section == .people)
        #expect(store.path == [.person("b")])
        #expect(store.peopleSelection == "b")
        #expect(store.paths[.groups, default: []].isEmpty)
        #expect(await calculator.detailCalls.isEmpty)
    }

    @Test("A slower detail result lands on its own scope, not the one requested after it")
    func outOfOrderDetailsStayWithTheirScope() async throws {
        let calculator = RecordingStatisticsCalculator()
        let gate = StatisticsGate()
        await calculator.pauseNextDetail(.person("a"), at: gate)
        let (store, defaults, suite) = makeStore(using: calculator)
        defer { defaults.removePersistentDomain(forName: suite) }
        store.install(fixture, from: source)
        try await waitForStatistics(store)
        let slow = Task { await store.loadReport(for: .person("a")) }
        try await waitUntil { await gate.isWaiting }
        await store.loadReport(for: .person("b"))
        #expect(store.report(for: .person("b"))?.total == 1)
        #expect(store.report(for: .person("a")) == nil)

        await gate.release()
        await slow.value
        #expect(store.report(for: .person("b"))?.total == 1)
        #expect(store.report(for: .person("a"))?.total == 2)
        #expect(await calculator.summaryCalls == 1)
    }

    @Test("Date refreshes keep visible lists, drop cached details, and hold detail requests for the new summary")
    func dateChangesRefreshSummaryAndDetails() async throws {
        let calculator = RecordingStatisticsCalculator()
        let (store, defaults, suite) = makeStore(using: calculator)
        defer { defaults.removePersistentDomain(forName: suite) }
        store.install(fixture, from: source)
        try await waitForStatistics(store)
        await store.loadReport(for: .person("a"))
        #expect(store.report(for: .person("a"))?.total == 2)
        let gate = StatisticsGate()
        await calculator.pauseNextSummary(at: gate)

        store.preset = .lastYear
        store.refreshStatistics()
        #expect(store.isCalculating)
        #expect(store.overviewReport?.total == 5)
        #expect(store.people.count == 2)
        #expect(store.groups.count == 1)
        #expect(store.report(for: .person("a")) == nil)
        let detail = Task { await store.loadReport(for: .person("a")) }
        try await waitUntil { await gate.isWaiting }
        await gate.release()
        await detail.value

        #expect(store.report(for: .person("a"))?.total == 0)
        #expect(store.overviewReport?.total == 0)
        #expect(store.people.isEmpty)
        #expect(store.groups.isEmpty)
        #expect(await calculator.summaryCalls == 2)
        #expect(await calculator.detailCalls == [.person("a"), .person("a")])
    }

    @Test("An older summary cannot overwrite a newer date and hiding calculation")
    func obsoleteSummariesAreDiscarded() async throws {
        let calculator = RecordingStatisticsCalculator()
        let (store, defaults, suite) = makeStore(using: calculator)
        defer { defaults.removePersistentDomain(forName: suite) }
        store.install(fixture, from: source)
        try await waitForStatistics(store)
        let gate = StatisticsGate()
        await calculator.pauseNextSummary(at: gate)
        store.preset = .lastYear
        store.refreshStatistics()
        try await waitUntil { await gate.isWaiting }
        store.preset = .thisYear
        store.setHidden(true, .person("a"))
        try await waitForStatistics(store)
        #expect(store.overviewReport?.total == 3)

        await gate.release()
        try await waitUntil { await calculator.completedSummaries == 3 }
        await Task.yield()
        #expect(store.overviewReport?.total == 3)
        #expect(store.people.map(\.id) == ["b"])
        #expect(store.overviewReport?.groupCount == 2)
        #expect(!store.isCalculating)
    }

    @Test("A hidden person's old detail cannot repopulate an invalidated cache")
    func obsoleteDetailsAreDiscarded() async throws {
        let calculator = RecordingStatisticsCalculator()
        let gate = StatisticsGate()
        await calculator.pauseNextDetail(.person("a"), at: gate)
        let (store, defaults, suite) = makeStore(using: calculator)
        defer { defaults.removePersistentDomain(forName: suite) }
        store.install(fixture, from: source)
        try await waitForStatistics(store)
        let stale = Task { await store.loadReport(for: .person("a")) }
        try await waitUntil { await gate.isWaiting }
        store.setHidden(true, .person("a"))
        try await waitForStatistics(store)
        await store.loadReport(for: .person("a"))
        #expect(store.report(for: .person("a"))?.total == 0)
        #expect(store.overviewReport?.total == 3)

        await gate.release()
        await stale.value
        #expect(await calculator.completedDetails == 2)
        #expect(store.report(for: .person("a"))?.total == 0)
        #expect(await calculator.summaryCalls == 2)
    }

    @Test("Refreshing the same database keeps browsing state; opening another source resets it")
    func sameSourceImportPreservesBrowsing() async throws {
        let calculator = RecordingStatisticsCalculator()
        let (store, defaults, suite) = makeStore(using: calculator)
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = try fixtureDatabase()
        let second = try fixtureDatabase()
        defer { try? FileManager.default.removeItem(at: first); try? FileManager.default.removeItem(at: second) }
        await store.load(.database(first))
        try await waitForStatistics(store)
        let person = try #require(store.dataset?.people.first)
        store.section = .people
        store.peopleSearch = "alice"
        store.groupsSearch = "friends"
        store.search = "ali"
        store.peopleSelection = person.id
        store.open(.person(person.id))

        await store.load(.database(first))
        try await waitForStatistics(store)
        #expect(store.section == .people)
        #expect(store.path == [.person(person.id)])
        #expect(store.peopleSelection == person.id)
        #expect(store.peopleSearch == "alice")
        #expect(store.groupsSearch == "friends")
        #expect(store.search == "ali")
        await store.loadReport(for: .person(person.id))
        #expect(store.report(for: .person(person.id))?.total == 1)

        await store.load(.database(second))
        try await waitForStatistics(store)
        #expect(store.section == .overview)
        #expect(store.paths.isEmpty)
        #expect(store.peopleSelection == nil)
        #expect(store.peopleSearch.isEmpty)
        #expect(store.groupsSearch.isEmpty)
        #expect(store.search.isEmpty)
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
