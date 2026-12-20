import Foundation
import Testing
@testable import RecountCore

@Suite("Statistics")
struct StatisticsTests {
    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        value.firstWeekday = 2
        return value
    }
    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }
    private var people: [Person] {
        [Person(id: "alice", addresses: ["alice@example.com"], displayName: "Alice"),
         Person(id: "bob", addresses: ["bob@example.com"], displayName: "Bob")]
    }
    private var conversations: [Conversation] {
        [Conversation(id: "a", title: "Alice", participantIDs: ["alice"], isGroup: false),
         Conversation(id: "a2", title: "Alice SMS", participantIDs: ["alice"], isGroup: false),
         Conversation(id: "b", title: "Bob", participantIDs: ["bob"], isGroup: false),
         Conversation(id: "g", title: "Friends", participantIDs: ["alice", "bob"], isGroup: true)]
    }
    private func message(_ id: String, _ date: Date, chat: String = "a", me: Bool = false,
                         sender: String? = "alice", kind: MessageKind = .message) -> MessageRecord {
        MessageRecord(id: id, date: date, conversationID: chat, senderID: me ? nil : sender, isFromMe: me, kind: kind)
    }
    private func dataset(_ records: [MessageRecord]) -> MessageDataset {
        MessageDataset(messages: records, people: people, conversations: conversations)
    }
    private func range(_ start: Date, _ end: Date) -> DateRange { DateRange(start: start, end: end) }

    @Test("A cancelled scan stops without returning partial counts or changing the next report")
    func cancelReport() {
        let start = date(2025, 1, 1)
        let records = (0..<10_000).map { message(String($0), start.addingTimeInterval(Double($0))) }
        let engine = StatisticsEngine(dataset: dataset(records), calendar: calendar)
        let selected = range(start, date(2025, 1, 2))
        var checks = 0
        #expect(throws: CancellationError.self) {
            try engine.report(in: selected) {
                checks += 1
                if checks == 3 { throw CancellationError() }
            }
        }
        #expect(engine.report(in: selected).total == records.count)
    }

    @Test("An imported dataset is revalidated after mutation or decoding")
    func revalidatesImportedRecords() throws {
        let fixture = try DatabaseFixture()
        try fixture.createSchema()
        try fixture.execute("""
            INSERT INTO chat (ROWID, style, chat_identifier) VALUES (1, 45, 'a@example.com'), (2, 43, 'group');
            INSERT INTO message (ROWID, guid, date) VALUES (1, 'later', 700000001), (2, 'first', 700000000);
            INSERT INTO chat_message_join VALUES (1, 1), (2, 2);
            """)
        let imported = try MessagesImporter().load(from: fixture.url)
        let selected = range(Date(timeIntervalSinceReferenceDate: 700000000), Date(timeIntervalSinceReferenceDate: 700000002))
        func ids(_ data: MessageDataset) -> [String] {
            StatisticsEngine(dataset: data).searchableMessages(for: .all, in: selected).map(\.id)
        }
        #expect(ids(imported) == ["first", "later"])
        var edited = imported
        edited.messages.reverse()
        edited.messages.append(imported.messages[0])
        #expect(ids(edited) == ["first", "later"])
        var missing = imported
        missing.conversations.removeAll(where: \.isGroup)
        #expect(ids(missing) == ["later"])
        let decoded = try JSONDecoder().decode(MessageDataset.self, from: JSONEncoder().encode(imported))
        #expect(!decoded.hasCanonicalMessages)
        #expect(ids(decoded) == ids(imported))
    }

    @Test("Overview rankings and scoped dates agree at tied boundaries across services and exclusions")
    func rankingsAndScopedDates() {
        let start = date(2025, 3, 9, 0)
        let end = date(2025, 3, 10, 0)
        let first = message("first", start)
        let last = message("last", end.addingTimeInterval(-1), chat: "a2", me: true)
        let data = dataset([last, message("before", start.addingTimeInterval(-1)),
                            message("group", start, chat: "g"), message("bob", start, chat: "b", sender: "bob"),
                            message("after", end), first, first, message("event", start, kind: .system)])
        let selected = range(start, end)
        for hidden: Set<String> in [[], ["bob"], ["alice"]] {
            let engine = StatisticsEngine(dataset: data, excludedPersonIDs: hidden, calendar: calendar)
            let report = engine.report(in: selected)
            let people = engine.people(in: selected)
            #expect(report.people.map(\.id) == people.map(\.id))
            #expect(report.people.map(\.sent) == people.map(\.sent))
            #expect(report.people.map(\.received) == people.map(\.received))
            #expect(report.people.map(\.latestMessage) == people.map(\.latestMessage))
            #expect(report.groups.map(\.id) == engine.groups(in: selected).map(\.id))
            #expect(report.groups.first?.received == 1)
            #expect(report.groups.first?.latestMessage == start)
            let direct = engine.report(for: .person("alice"), in: selected)
            let expected = hidden.contains("alice") ? [] : [first, last]
            #expect(engine.searchableMessages(for: .person("alice"), in: selected) == expected)
            #expect(direct.total == expected.count)
            #expect(direct.directShare == Double(expected.count) / Double(report.directCount))
            #expect(direct.people.isEmpty && direct.groups.isEmpty)
        }
    }

    @Test("Canonical messages count once and events remain separate")
    func testCountsCanonicalMessagesOnceAndSeparatesEvents() {
        let sent = message("sent", date(2025, 3, 8), me: true)
        let received = message("attachment-only", date(2025, 3, 8, 13))
        let records = [sent, received, sent,
                       message("reaction", date(2025, 3, 8), kind: .reaction),
                       message("system", date(2025, 3, 8), kind: .system)]
        let report = StatisticsEngine(dataset: dataset(records), calendar: calendar)
            .report(in: range(date(2025, 3, 8, 0), date(2025, 3, 9, 0)))
        #expect(report.total == 2)
        #expect(report.sent == 1)
        #expect(report.received == 1)
        #expect(report.bothSentDays == 1)
        #expect(report.activity.reduce(0) { $0 + $1.count } == report.total)
    }

    @Test("Comparisons do not treat unimported future days as a decrease")
    func testComparisonDoesNotTreatUnimportedFutureDaysAsADecrease() {
        var data = dataset([message("earlier", date(2025, 1, 1)), message("latest", date(2025, 2, 1))])
        data.importedAt = date(2025, 2, 1)
        let selected = DatePreset.custom.resolve(customStart: date(2025, 2, 1), customEnd: date(2025, 2, 10), calendar: calendar)
        let report = StatisticsEngine(dataset: data, calendar: calendar).report(in: selected)
        #expect(report.comparison == .extendsPastImport)
        #expect(report.total == 1)
    }

    @Test("Half-open date ranges count calendar days across daylight saving time")
    func testHalfOpenBoundariesAndCalendarDaysAcrossDST() {
        let start = date(2025, 3, 8, 0)
        let end = date(2025, 3, 11, 0)
        #expect(end.timeIntervalSince(start) == 71 * 3600)
        let records = [message("start", start),
                       message("late", date(2025, 3, 8, 23, 59), me: true),
                       message("next", date(2025, 3, 9, 0)),
                       message("third", date(2025, 3, 10, 23, 59), me: true),
                       message("end-excluded", end)]
        let report = StatisticsEngine(dataset: dataset(records), calendar: calendar).report(in: range(start, end))
        #expect(report.total == 4)
        #expect(report.activeDays == 3)
        #expect(report.periodDays == 3)
        #expect(report.bothSentDays == 1)
        #expect(report.dailyActivity.count == 3)
        #expect(report.dailyActivity.map(\.count) == [2, 1, 1])
        #expect(report.highlights.contains(.busiestDay(start, messages: 2, isTie: false)))
        #expect(report.punchcard.filter { $0.hour == 23 }.map(\.count).reduce(0, +) == 2)
    }

    @Test("The punchcard starts at the calendar's first weekday and counts each hour of each weekday")
    func testPunchcardFollowsFirstWeekday() {
        let records = [message("saturday-midnight", date(2025, 3, 8, 0)),
                       message("sunday-morning", date(2025, 3, 9, 8, 15)),
                       message("monday-late", date(2025, 3, 10, 23, 1), me: true),
                       message("monday-later", date(2025, 3, 10, 23, 59)),
                       message("next-monday", date(2025, 3, 17, 23, 30)),
                       message("reaction", date(2025, 3, 10, 23, 2), kind: .reaction)]
        let punchcard = StatisticsEngine(dataset: dataset(records), calendar: calendar)
            .report(in: range(date(2025, 3, 1, 0), date(2025, 4, 1, 0))).punchcard
        #expect(punchcard.count == 7 * 24)
        #expect(stride(from: 0, to: punchcard.count, by: 24).map { punchcard[$0].weekday } == [2, 3, 4, 5, 6, 7, 1])
        #expect(punchcard.prefix(24).map(\.hour) == Array(0..<24))
        #expect(punchcard.first { $0.weekday == 2 && $0.hour == 23 }?.count == 3)
        #expect(punchcard.first { $0.weekday == 1 && $0.hour == 8 }?.count == 1)
        #expect(punchcard.first { $0.weekday == 7 && $0.hour == 0 }?.count == 1)
        #expect(punchcard.map(\.count).reduce(0, +) == 5)
        #expect(Set(punchcard.map(\.id)).count == punchcard.count)
    }

    @Test("People rankings combine services and exclude group conversations")
    func testPeopleUseDirectConversationsOnlyAndCombineServices() throws {
        let records = [message("a1", date(2025, 1, 1)), message("a2", date(2025, 1, 2), chat: "a2", me: true),
                       message("b1", date(2025, 1, 1), chat: "b", sender: "bob"),
                       message("g1", date(2025, 1, 1), chat: "g"),
                       message("g2", date(2025, 1, 1), chat: "g", me: true)]
        let engine = StatisticsEngine(dataset: dataset(records), calendar: calendar)
        let selected = range(date(2025, 1, 1, 0), date(2025, 2, 1, 0))
        let ranks = engine.people(in: selected)
        #expect(ranks.map(\.id) == ["alice", "bob"])
        #expect(ranks.first?.total == 2)
        #expect(ranks.first?.sent == 1)
        #expect(engine.report(for: .person("alice"), in: selected).total == 2)
        let directShare = try #require(engine.report(for: .person("alice"), in: selected).directShare)
        #expect(abs(directShare - (2.0 / 3.0)) <= 0.001)
        #expect(engine.groups(in: selected).first?.total == 2)
        let group = engine.report(for: .group("g"), in: selected)
        #expect(group.participants.first { $0.isMe }?.count == 1)
        #expect(group.participants.first { $0.id == "alice" }?.count == 1)
        #expect(group.participants.reduce(0) { $0 + $1.count } == group.total)
    }

    @Test("Exclusions update totals and direct shares while retaining group participation")
    func testExclusionsApplyToTotalsAndDirectShareWithoutRemovingGroupParticipation() {
        let records = [message("a1", date(2025, 1, 1)), message("a2", date(2025, 1, 1), chat: "a2"),
                       message("b1", date(2025, 1, 1), chat: "b", sender: "bob"),
                       message("g1", date(2025, 1, 1), chat: "g")]
        let selected = range(date(2025, 1, 1, 0), date(2025, 2, 1, 0))
        let engine = StatisticsEngine(dataset: dataset(records), excludedPersonIDs: ["alice"], calendar: calendar)
        let report = engine.report(in: selected)
        #expect(report.total == 2)
        #expect(report.directCount == 1)
        #expect(engine.people(in: selected).map(\.id) == ["bob"])
        #expect(engine.report(for: .person("bob"), in: selected).directShare == 1)
        #expect(engine.report(for: .group("g"), in: selected).total == 1)
        let withoutGroup = StatisticsEngine(dataset: dataset(records), excludedPersonIDs: ["alice"], excludedConversationIDs: ["g"], calendar: calendar)
        #expect(withoutGroup.report(in: selected).total == 1)
        #expect(withoutGroup.groups(in: selected).isEmpty)
    }

    @Test("Comparisons require earlier history and handle a zero baseline")
    func testComparisonRequiresEarlierHistoryAndHandlesZeroBaseline() throws {
        let selection = DateRange(start: date(2025, 1, 1, 0), end: date(2025, 2, 1, 0),
                                  previousInterval: DateInterval(start: date(2024, 12, 1, 0), end: date(2025, 1, 1, 0)))
        let current = [message("now1", date(2025, 1, 1)), message("now2", date(2025, 1, 2))]
        let incomplete = StatisticsEngine(dataset: dataset(current), calendar: calendar).report(in: selection)
        #expect(incomplete.comparison == .notEnoughHistory)
        let full = current + [message("history", date(2023, 1, 1), chat: "b", sender: "bob"), message("previous", date(2024, 12, 2))]
        let engine = StatisticsEngine(dataset: dataset(full), calendar: calendar)
        let report = engine.report(for: .person("alice"), in: selection)
        let previous = try #require(selection.previousRange)
        #expect(report.comparison == .available(previousTotal: 1, previousRange: previous))
        let zero = engine.report(for: .person("bob"), in: selection)
        #expect(zero.comparison == .available(previousTotal: 0, previousRange: previous))
        let allTime = engine.report(in: DateRange(start: selection.start, end: selection.end))
        #expect(allTime.comparison == .noPreviousPeriod)
    }

    @Test("Calendar-year and rolling ranges differ and custom end dates are inclusive")
    func testLastYearAndRollingYearAreDistinctAndCustomEndIsInclusive() {
        let now = date(2025, 6, 15)
        let lastYear = DatePreset.lastYear.resolve(now: now, calendar: calendar)
        #expect(lastYear.start == date(2024, 1, 1, 0))
        #expect(lastYear.end == date(2025, 1, 1, 0))
        let rolling = DatePreset.past12Months.resolve(now: now, calendar: calendar)
        #expect(rolling.start == date(2024, 6, 16, 0))
        #expect(rolling.end == date(2025, 6, 16, 0))
        #expect(lastYear.start != rolling.start)
        let current = DatePreset.thisYear.resolve(now: now, calendar: calendar)
        #expect(current.previousRange?.start == date(2024, 1, 1, 0))
        #expect(current.previousRange?.end == date(2024, 6, 16, 0))
        let custom = DatePreset.custom.resolve(now: now, customStart: date(2025, 3, 8), customEnd: date(2025, 3, 10), calendar: calendar)
        #expect(custom.start == date(2025, 3, 8, 0))
        #expect(custom.end == date(2025, 3, 11, 0))
        #expect(custom.previousRange?.start == date(2025, 3, 5, 0))
        let leapYear = StatisticsEngine(dataset: .empty, calendar: calendar).report(in: lastYear)
        #expect(leapYear.periodDays == 366)
        #expect(DatePreset.allTime.resolve(now: now, calendar: calendar).previousRange == nil)
    }

    @Test("Adaptive activity buckets preserve totals and empty calendar days")
    func testAdaptiveBucketsPreserveTotalAndEmptyCalendarDays() {
        let records = [message("one", date(2023, 1, 1)), message("two", date(2025, 1, 1))]
        let engine = StatisticsEngine(dataset: dataset(records), calendar: calendar)
        let long = engine.report(in: range(date(2023, 1, 1, 0), date(2026, 1, 1, 0)))
        #expect(long.activityGranularity == .month)
        #expect(long.activity.count == 36)
        #expect(long.activity.reduce(0) { $0 + $1.count } == 2)
        let medium = engine.report(in: range(date(2025, 1, 1, 0), date(2026, 1, 1, 0)))
        #expect(medium.activityGranularity == .week)
        #expect(medium.activity.reduce(0) { $0 + $1.count } == 1)
        #expect(medium.dailyActivity.count == 365)
        #expect(medium.activeDays == 1)
        #expect(engine.report(in: range(date(2025, 1, 1), date(2025, 1, 1))).periodDays == 0)
    }

    /// Clocks in these zones skip from midnight to 1 AM in spring, on September 7 in Santiago and April 25 in Cairo.
    @Test("Messages just after midnight count on their own day after clocks skip a midnight",
          arguments: [("America/Santiago", 9, 7), ("Africa/Cairo", 4, 25)])
    func clocksThatSkipMidnight(zone: String, month: Int, day: Int) {
        var calendar = calendar
        calendar.timeZone = TimeZone(identifier: zone)!
        func date(_ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
            calendar.date(from: DateComponents(year: 2025, month: month, day: day, hour: hour, minute: minute))!
        }
        let records = [message("1", date(10, 1, 0, 30)), message("2", date(10, 2, 0, 30)), message("3", date(10, 3, 0, 30))]
        let report = StatisticsEngine(dataset: dataset(records), calendar: calendar)
            .report(in: range(date(1, 1), date(12, 1)))
        #expect(report.dailyActivity.filter { $0.count > 0 }.map(\.date) == [date(10, 1), date(10, 2), date(10, 3)])
        #expect(report.dynamics.longestStreak == DayStreak(start: date(10, 1), days: 3))
        #expect(report.topContactsByMonth.filter { !$0.leaders.isEmpty }.map(\.date) == [date(10, 1)])
        #expect(report.periodDays == 334)

        // A range of only the short day leaves out the next one, and compares with the one day before it.
        let short = DatePreset.custom.resolve(customStart: date(month, day, 12), customEnd: date(month, day, 12), calendar: calendar)
        #expect(short.end == date(month, day + 1))
        #expect(short.previousRange?.start == date(month, day - 1))
    }

    @Test("This Year compares the same dates around a leap day")
    func leapDayComparison() {
        func previousEnd(_ year: Int, _ month: Int, _ day: Int) -> Date? {
            DatePreset.thisYear.resolve(now: date(year, month, day), calendar: calendar).previousRange?.end
        }
        #expect(previousEnd(2028, 2, 28) == date(2027, 3, 1, 0))
        #expect(previousEnd(2028, 2, 29) == date(2027, 3, 1, 0))
        #expect(previousEnd(2028, 3, 1) == date(2027, 3, 2, 0))
        #expect(previousEnd(2029, 2, 28) == date(2028, 2, 29, 0))
    }

    @Test("A custom range into the future stops today, so it still has a comparison")
    func customRangeStopsToday() {
        let now = date(2025, 6, 15)
        var data = dataset([message("old", date(2025, 1, 1)), message("previous", date(2025, 5, 20)), message("now", now)])
        data.importedAt = now
        let selected = DatePreset.custom.resolve(now: now, customStart: date(2025, 6, 1), customEnd: date(2025, 6, 30), calendar: calendar)
        #expect(selected.start == date(2025, 6, 1, 0))
        #expect(selected.end == date(2025, 6, 16, 0))
        let previous = range(date(2025, 5, 17, 0), date(2025, 6, 1, 0))
        #expect(StatisticsEngine(dataset: data, calendar: calendar).report(in: selected).comparison
                == .available(previousTotal: 1, previousRange: previous))
    }
}
