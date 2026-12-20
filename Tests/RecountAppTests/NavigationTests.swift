import Foundation
import Testing
import CSQLite
import RecountCore
@testable import RecountApp

@Suite("Navigation and statistics cache", .serialized)
@MainActor
struct NavigationTests {
    private let source = URL(fileURLWithPath: "/tmp/recount-navigation.db")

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

    private func makeStore(using calculator: any StatisticsCalculating) -> AppStore {
        AppStore(defaults: TestDefaults(), contactAccess: { .denied }, statisticsCalculator: calculator)
    }

    @Test("Each section keeps its own stack, open pushes onto the current one, and switching recalculates nothing")
    func pathsArePerSection() async throws {
        let calculator = RecordingStatisticsCalculator()
        let store = makeStore(using: calculator)
        store.install(fixture, from: source)
        try await waitForStatistics(store)

        store.open(.person("a"))
        #expect(store.navigation.path == [.person("a")])
        store.navigation.section = .groups
        #expect(store.navigation.path.isEmpty)
        store.open(.group("group"))
        store.open(.person("b"))
        store.open(.person("b"))
        store.open(.all)
        #expect(store.navigation.path == [.group("group"), .person("b")])

        store.navigation.section = .overview
        #expect(store.navigation.path == [.person("a")])
        store.navigation.path.removeLast()
        #expect(store.navigation.path.isEmpty)
        store.navigation.section = .groups
        #expect(store.navigation.path == [.group("group"), .person("b")])
        #expect(!store.isCalculating)
        #expect(await calculator.summaryCalls == 1)
        #expect(await calculator.detailCalls.isEmpty)
    }

    @Test("Choosing All Time from a quiet person's page keeps the page open and finds their messages")
    func showAllTimeFromQuietPage() async throws {
        let store = makeStore(using: LocalStatisticsCalculator())
        var data = fixture
        let twoYearsAgo = Calendar.current.date(byAdding: .year, value: -2, to: .now)!
        data.messages = data.messages.filter { $0.conversationID != "bob" }
            + [MessageRecord(id: "old", date: twoYearsAgo, conversationID: "bob", senderID: "b", isFromMe: false)]
        store.install(data, from: source)
        try await waitForStatistics(store)
        store.open(.person("b"))
        await store.loadReport(for: .person("b"))
        #expect(store.report(for: .person("b"))?.total == 0)
        #expect(store.report(for: .person("b"))?.lastMessage == twoYearsAgo)

        store.choose(.allTime)
        await store.loadReport(for: .person("b"))
        #expect(store.report(for: .person("b"))?.total == 1)
        #expect(store.navigation.path == [.person("b")])
        let revision = store.revision
        store.choose(.allTime)
        #expect(store.revision == revision)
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
        let store = makeStore(using: LocalStatisticsCalculator())
        store.install(sevenPeople, from: source)
        try await waitForStatistics(store)
        #expect(store.topPeople.map(\.id) == ["p1", "p2", "p3", "p4", "p5"])

        store.choose(.lastYear)
        try await waitForStatistics(store)
        #expect(store.topPeople.map(\.id) == ["p7", "p6", "p5", "p4", "p3"])

        store.setHidden(true, .person("p6"))
        try await waitForStatistics(store)
        #expect(store.topPeople.map(\.id) == ["p7", "p5", "p4", "p3", "p2"])
    }

    @Test("A top person opens on People with their row selected, and Back returns to the list")
    func sidebarOpensTopPeopleOnPeople() async throws {
        let store = makeStore(using: LocalStatisticsCalculator())
        store.install(sevenPeople, from: source)
        try await waitForStatistics(store)
        #expect(store.navigation.section == .overview)

        store.show(.person("p2"))
        #expect(store.navigation.section == .people)
        #expect(store.navigation.path == [.person("p2")])
        #expect(store.navigation.peopleSelection == "p2")
        #expect(store.navigation.paths[.overview, default: []].isEmpty)

        store.navigation.path.removeLast()
        #expect(store.navigation.section == .people)
        #expect(store.navigation.peopleSelection == "p2")

        store.show(.person("p3"))
        store.navigation.section = .groups
        #expect(store.navigation.path.isEmpty)
        store.navigation.section = .people
        #expect(store.navigation.path == [.person("p3")])
    }

    @Test("Searching from the Overview finds people and groups, and Return opens a person on People")
    func searchFromOverviewOpensPerson() async throws {
        let store = makeStore(using: LocalStatisticsCalculator())
        store.install(fixture, from: source)
        try await waitForStatistics(store)
        #expect(store.searchResults == nil)

        store.navigation.search = "alice"
        #expect(store.searchResults?.people.map(\.id) == ["a"])
        #expect(store.searchResults?.groups.map(\.id) == ["group"])
        store.openFirstSearchResult()
        #expect(store.navigation.section == .people)
        #expect(store.navigation.path == [.person("a")])
        #expect(store.navigation.peopleSelection == "a")
        #expect(store.navigation.paths[.overview, default: []].isEmpty)
        #expect(store.navigation.search.isEmpty)
        #expect(store.searchResults == nil)
    }

    @Test("Searching from a person's page opens a group on Groups and keeps the person on People")
    func searchFromPersonOpensGroup() async throws {
        let store = makeStore(using: LocalStatisticsCalculator())
        store.install(fixture, from: source)
        try await waitForStatistics(store)
        store.show(.person("b"))

        store.navigation.search = " FRIENDS "
        #expect(store.searchResults?.people.isEmpty == true)
        store.show(.group("group"))
        #expect(store.navigation.section == .groups)
        #expect(store.navigation.path == [.group("group")])
        #expect(store.navigation.groupSelection == "group")
        #expect(store.navigation.paths[.people] == [.person("b")])
        #expect(store.navigation.search.isEmpty)
    }

    @Test("Search leaves out hidden people, and Return with no results goes nowhere")
    func searchSkipsHiddenPeople() async throws {
        let store = makeStore(using: LocalStatisticsCalculator())
        store.install(fixture, from: source)
        try await waitForStatistics(store)
        store.setHidden(true, .person("b"))
        try await waitForStatistics(store)

        store.navigation.search = "bob"
        #expect(store.searchResults?.people.isEmpty == true)
        store.navigation.search = "nobody"
        #expect(store.searchResults?.first == nil)
        store.openFirstSearchResult()
        #expect(store.navigation.section == .overview)
        #expect(store.navigation.paths.values.joined().isEmpty)
        #expect(store.navigation.search == "nobody")
    }

    @Test("Search finds people and groups without messages in the period, after the ones with some")
    func searchReachesOutsideThePeriod() async throws {
        let store = makeStore(using: LocalStatisticsCalculator())
        let longAgo = Calendar.current.date(byAdding: .year, value: -3, to: .now)!
        var data = fixture
        data.messages += [
            MessageRecord(id: "c1", date: longAgo, conversationID: "cleo", senderID: "c", isFromMe: false),
            MessageRecord(id: "o1", date: longAgo, conversationID: "old", senderID: "c", isFromMe: false)
        ]
        data.people += [Person(id: "c", addresses: ["cleo@example.com"]), Person(id: "d", addresses: ["dan@example.com"])]
        data.conversations += [
            Conversation(id: "cleo", participantIDs: ["c"], isGroup: false),
            Conversation(id: "old", title: "Old club", participantIDs: ["c", "d"], isGroup: true)
        ]
        store.install(data, from: source)
        try await waitForStatistics(store)

        store.navigation.search = "example.com"
        #expect(store.searchResults?.people.map(\.id) == ["a", "b", "c"])
        #expect(store.searchResults?.people.map(\.isOutsidePeriod) == [false, false, true])
        #expect(store.searchResults?.groups.map(\.id) == ["group", "old"])
        #expect(store.searchResults?.groups.map(\.isOutsidePeriod) == [false, true])

        store.navigation.search = "cleo"
        #expect(store.searchResults?.groups.first?.matchingMembers.map(\.id) == ["c"])
        store.openFirstSearchResult()
        #expect(store.navigation.path == [.person("c")])
        await store.loadReport(for: .person("c"))
        #expect(store.report(for: .person("c"))?.total == 0)

        store.setHidden(true, .person("c"))
        try await waitForStatistics(store)
        store.navigation.search = "cleo"
        #expect(store.searchResults?.people.isEmpty == true)
        #expect(store.searchResults?.groups.map(\.id) == ["old"])
    }

    @Test("Details are calculated lazily once per scope without rebuilding the summary")
    func detailsAreCachedByScope() async throws {
        let calculator = RecordingStatisticsCalculator()
        let store = makeStore(using: calculator)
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
        let store = makeStore(using: calculator)
        store.install(fixture, from: source)
        try await waitForStatistics(store)
        store.navigation.section = .groups
        store.open(.group("group"))
        store.navigation.section = .people
        store.navigation.peopleSelection = "b"
        store.open(.person("b"))

        // An action from a row rendered before the refresh can still arrive after the table clears.
        let oldPerson = try #require(store.people.first { $0.id == "a" })
        let oldGroup = try #require(store.groups.first { $0.id == "group" })
        var replacement = fixture
        replacement.people.removeAll { $0.id == "a" }
        replacement.conversations.removeAll { $0.isGroup }
        store.install(replacement, from: source)
        #expect(store.people.isEmpty)
        #expect(store.groups.isEmpty)
        store.open(.person(oldPerson.id))
        store.open(.group(oldGroup.id))
        store.open(.group("alice")) // A direct conversation is not a group.

        #expect(store.navigation.section == .people)
        #expect(store.navigation.path == [.person("b")])
        #expect(store.navigation.peopleSelection == "b")
        #expect(store.navigation.paths[.groups, default: []].isEmpty)
        #expect(await calculator.detailCalls.isEmpty)
    }

    @Test("A slower detail result lands on its own scope, not the one requested after it")
    func outOfOrderDetailsStayWithTheirScope() async throws {
        let calculator = RecordingStatisticsCalculator()
        let gate = StatisticsGate()
        await calculator.pauseNextDetail(.person("a"), at: gate)
        let store = makeStore(using: calculator)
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
        let store = makeStore(using: calculator)
        store.install(fixture, from: source)
        try await waitForStatistics(store)
        await store.loadReport(for: .person("a"))
        #expect(store.report(for: .person("a"))?.total == 2)
        let gate = StatisticsGate()
        await calculator.pauseNextSummary(at: gate)

        let prior = try #require(store.range)
        store.choose(.lastYear)
        #expect(store.isCalculating)
        #expect(store.range == prior)
        #expect(store.displayedPreset == .thisYear)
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
        #expect(store.displayedPreset == .lastYear)
        #expect(store.range?.end == prior.start)
        #expect(store.people.isEmpty)
        #expect(store.groups.isEmpty)
        #expect(await calculator.summaryCalls == 2)
        #expect(await calculator.detailCalls == [.person("a"), .person("a")])
    }

    @Test("Hidden rows disappear immediately, including search results outside the visible period")
    func hidingDuringCalculation() async throws {
        let calculator = RecordingStatisticsCalculator()
        let store = makeStore(using: calculator)
        store.install(fixture, from: source)
        try await waitForStatistics(store)
        store.navigation.search = "alice"
        #expect(store.searchResults?.first == .person("a"))
        let gate = StatisticsGate()
        await calculator.pauseNextSummary(at: gate)
        store.setHidden(true, .person("a"))
        try await waitUntil { await gate.isWaiting }
        #expect(store.overviewReport == nil)
        #expect(store.topPeople.isEmpty)
        #expect(store.searchResults?.people.isEmpty == true)
        await gate.release()
        try await waitForStatistics(store)
        #expect(store.searchResults?.people.isEmpty == true)
        #expect(store.searchResults?.groups.map(\.id) == ["group"])

        store.setHidden(true, .group("group"))
        #expect(store.searchResults?.first == nil)
        try await waitForStatistics(store)
        #expect(store.searchResults?.first == nil)
    }

    @Test("Renaming updates names, ties and search immediately and preserves cached reports")
    func renameWithoutRecalculating() async throws {
        let calculator = RecordingStatisticsCalculator()
        let store = makeStore(using: calculator)
        var data = fixture
        data.messages.removeAll { $0.id == "a2" }
        data.conversations[2].title = nil
        store.install(data, from: source)
        try await waitForStatistics(store)
        await store.loadReport(for: .person("a"))
        let revision = store.revision
        #expect(store.people.first?.id == "a")
        store.setLabel("Zed", for: .person("a"))
        #expect(store.people.map(\.id) == ["b", "a"])
        #expect(store.people.last?.person.name == "Zed")
        #expect(store.overviewReport?.topContactsByMonth.last?.leaders.map(\.person.name) == ["bob@example.com", "Zed"])
        #expect(store.groups.first?.conversation.name == "Zed, bob@example.com")
        store.setLabel("Renamed", for: .group("group"))
        #expect(store.groups.first?.conversation.name == "Renamed")
        store.navigation.search = "Zed"
        #expect(store.searchResults?.first == .person("a"))
        #expect(store.searchResults?.groups.first?.matchingMembers.first?.name == "Zed")
        #expect(store.report(for: .person("a"))?.total == 1)
        #expect(store.revision == revision)
        #expect(!store.isCalculating)
        #expect(await calculator.summaryCalls == 1)
        #expect(await calculator.detailCalls == [.person("a")])
    }

    @Test("An in-flight summary picks up new labels, including names outside the period")
    func renameDuringCalculation() async throws {
        let calculator = RecordingStatisticsCalculator()
        let store = makeStore(using: calculator)
        let gate = StatisticsGate()
        await calculator.pauseNextSummary(at: gate)
        store.install(fixture, from: source)
        try await waitUntil { await gate.isWaiting }
        store.setLabel("Ally", for: .person("a"))
        store.setLabel("Crew", for: .group("group"))
        await gate.release()
        try await waitForStatistics(store)
        #expect(store.topPeople.first?.person.name == "Ally")
        #expect(store.groups.first?.conversation.name == "Crew")
        #expect(await calculator.summaryCalls == 1)
        store.choose(.lastYear)
        try await waitForStatistics(store)
        store.navigation.search = "Ally"
        #expect(store.searchResults?.people.first?.person.name == "Ally")
        #expect(store.searchResults?.people.first?.isOutsidePeriod == true)
        store.navigation.search = "Crew"
        #expect(store.searchResults?.groups.first?.conversation.name == "Crew")
    }

    @Test("An older summary cannot overwrite a newer date and hiding calculation")
    func obsoleteSummariesAreDiscarded() async throws {
        let calculator = RecordingStatisticsCalculator()
        let store = makeStore(using: calculator)
        store.install(fixture, from: source)
        try await waitForStatistics(store)
        let gate = StatisticsGate()
        await calculator.pauseNextSummary(at: gate)
        store.choose(.allTime)
        try await waitUntil { await gate.isWaiting }
        store.setHidden(true, .person("a"))
        try await waitForStatistics(store)
        #expect(store.overviewReport?.total == 3)
        #expect(store.displayedPreset == .allTime)

        await gate.release()
        try await waitUntil { await calculator.completedSummaries == 3 }
        await Task.yield()
        #expect(store.overviewReport?.total == 3)
        #expect(store.people.map(\.id) == ["b"])
        #expect(store.overviewReport?.directCount == 1)
        #expect(!store.isCalculating)
    }

    @Test("Losing Contacts removes names immediately and a pending summary cannot restore them")
    func contactLossDuringCalculation() async throws {
        let calculator = RecordingStatisticsCalculator()
        let access = ContactAccessSwitch(.authorized)
        let store = AppStore(defaults: TestDefaults(), contactAccess: { access.value }, contactLookup: { _, _ in
            ContactResolution(names: ["alice@example.com": "Private name"], thumbnails: ["alice@example.com": Data([1])])
        }, statisticsCalculator: calculator)
        var data = fixture
        data.conversations[2].title = nil
        store.install(data, from: source)
        await store.resolveContacts(requestAccess: false)
        try await waitForStatistics(store)
        store.navigation.search = "Private"
        #expect(store.searchResults?.first == .person("a"))
        #expect(store.groups.first?.conversation.name == "Private name, bob@example.com")
        #expect(store.topPeople.first?.person.name == "Private name")
        let gate = StatisticsGate()
        await calculator.pauseNextSummary(at: gate)
        store.choose(.allTime)
        try await waitUntil { await gate.isWaiting }
        access.value = .denied
        store.refreshContactAccess()
        func checkNames() {
            #expect(store.searchResults?.first == nil)
            #expect(store.topPeople.first?.person.name == "alice@example.com")
            #expect(store.contactPhoto(for: "a") == nil)
            #expect(store.groups.first?.conversation.name == "alice@example.com, bob@example.com")
            #expect(store.overviewReport?.topContactsByMonth.last?.leaders.first?.person.name == "alice@example.com")
        }
        checkNames()
        await gate.release()
        try await waitForStatistics(store)
        checkNames()
        #expect(await calculator.summaryCalls == 2)
    }

    @Test("A hidden person's old detail cannot repopulate an invalidated cache")
    func obsoleteDetailsAreDiscarded() async throws {
        let calculator = RecordingStatisticsCalculator()
        let gate = StatisticsGate()
        await calculator.pauseNextDetail(.person("a"), at: gate)
        let store = makeStore(using: calculator)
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
        let store = makeStore(using: calculator)
        let first = try fixtureDatabase()
        let second = try fixtureDatabase()
        defer { try? FileManager.default.removeItem(at: first); try? FileManager.default.removeItem(at: second) }
        await store.load(first)
        try await waitForStatistics(store)
        let person = try #require(store.dataset?.people.first)
        store.navigation.section = .people
        store.navigation.search = "ali"
        store.navigation.peopleSelection = person.id
        store.open(.person(person.id))

        await store.load(first)
        try await waitForStatistics(store)
        #expect(store.navigation.section == .people)
        #expect(store.navigation.path == [.person(person.id)])
        #expect(store.navigation.peopleSelection == person.id)
        #expect(store.navigation.search == "ali")
        await store.loadReport(for: .person(person.id))
        #expect(store.report(for: .person(person.id))?.total == 1)

        await store.load(second)
        try await waitForStatistics(store)
        #expect(store.navigation.section == .overview)
        #expect(store.navigation.paths.isEmpty)
        #expect(store.navigation.peopleSelection == nil)
        #expect(store.navigation.search.isEmpty)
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
