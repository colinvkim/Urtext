import Foundation
import Testing
@testable import RecountCore

@Suite("History with a person")
struct PersonHistoryTests {
    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return value
    }
    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 10, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }
    private func message(_ date: Date, me: Bool = false, chat: String = "a", kind: MessageKind = .message) -> MessageRecord {
        MessageRecord(id: "\(chat)-\(date.timeIntervalSinceReferenceDate)-\(me)", date: date, conversationID: chat,
                      senderID: me ? nil : "alice", isFromMe: me, kind: kind)
    }
    /// Alice writes, I answer five minutes later, and she answers ten minutes after that.
    private func exchange(_ year: Int, _ month: Int, _ day: Int, theyAnswer: Bool = true) -> [MessageRecord] {
        [message(date(year, month, day, 10, 0)), message(date(year, month, day, 10, 5), me: true)]
            + (theyAnswer ? [message(date(year, month, day, 10, 15))] : [])
    }
    private func engine(_ records: [MessageRecord], hiding hidden: Set<String> = []) -> StatisticsEngine {
        let people = ["alice", "bob"].map { Person(id: $0, addresses: ["\($0)@example.com"]) }
        let conversations = [Conversation(id: "a", participantIDs: ["alice"], isGroup: false),
                             Conversation(id: "b", participantIDs: ["bob"], isGroup: false),
                             Conversation(id: "g", participantIDs: ["alice", "bob"], isGroup: true)]
        return StatisticsEngine(dataset: MessageDataset(messages: records, people: people, conversations: conversations,
                                                        importedAt: date(2025, 6, 15)),
                                excludedPersonIDs: hidden, calendar: calendar)
    }

    /// 2023 has exactly ten replies each way. 2024 has ten of mine and nine of hers.
    /// A message on New Year's Eve and my answer after midnight fall in different years.
    private var records: [MessageRecord] {
        var records: [MessageRecord] = (1...10).flatMap { exchange(2023, 3, $0) }
        records += [message(date(2023, 4, 1, 9), me: true), message(date(2023, 4, 2, 9), me: true)]
        records += (1...10).flatMap { exchange(2024, 2, $0, theyAnswer: $0 < 10) }
        records += [message(date(2024, 12, 31, 23, 0)), message(date(2025, 1, 1, 0, 30), me: true)]
        records += (1...10).flatMap { exchange(2025, 5, $0) }
        records += [message(date(2025, 5, 20), chat: "g"), message(date(2025, 5, 21), kind: .reaction)]
        return records
    }

    @Test("History covers every month from the first direct message through the import, whatever the range")
    func monthsCoverAllTime() throws {
        let march = DateRange(start: date(2025, 3, 1, 0), end: date(2025, 4, 1, 0))
        let history = try #require(engine(records).report(for: .person("alice"), in: march).history)
        #expect(history.firstMessage == date(2023, 3, 1))
        #expect(history.months.count == 28)
        #expect(history.months.first?.date == date(2023, 3, 1, 0))
        #expect(history.months.last?.date == date(2025, 6, 1, 0))
        #expect(history.months[0] == DateBucket(date: date(2023, 3, 1, 0), sent: 10, received: 20))
        #expect(history.months[1] == DateBucket(date: date(2023, 4, 1, 0), sent: 2, received: 0))
        #expect(history.months[2].count == 0)
        // Group messages and reactions stay out.
        #expect(history.months.reduce(0) { $0 + $1.count } == 30 + 2 + 29 + 2 + 30)
    }

    @Test("A year appears only when each side replied at least ten times, with the report's numbers for that year")
    func yearsNeedEnoughReplies() throws {
        let engine = engine(records)
        let history = try #require(engine.history(for: "alice"))
        #expect(YearTrend.minimumReplies == 10)
        #expect(history.years.map { calendar.component(.year, from: $0.year) } == [2023, 2025])
        let first = history.years[0]
        #expect(first.startedByMe == 2 && first.startedByThem == 10)
        #expect(first.myReplies == ReplyTime(median: 5 * 60, samples: 10))
        #expect(first.theirReplies == ReplyTime(median: 10 * 60, samples: 10))
        // My answer after midnight starts 2025's first conversation, as in a report for 2025.
        let latest = history.years[1]
        #expect(latest.startedByMe == 1 && latest.startedByThem == 10)
        let year2025 = DateRange(start: date(2025, 1, 1, 0), end: date(2026, 1, 1, 0))
        let dynamics = engine.report(for: .person("alice"), in: year2025).dynamics
        #expect(dynamics.startedByMe == latest.startedByMe && dynamics.startedByOthers == latest.startedByThem)
        #expect(dynamics.myReplies == latest.myReplies && dynamics.theirReplies == latest.theirReplies)
    }

    @Test("A hidden person, or one with no direct messages, has no history")
    func noHistory() {
        #expect(engine(records, hiding: ["alice"]).history(for: "alice") == nil)
        #expect(engine(records).history(for: "bob") == nil)
        let report = engine(records).report(in: DateRange(start: date(2025, 1, 1, 0), end: date(2025, 6, 1, 0)))
        #expect(report.history == nil)
    }

    @Test("A report names the scope's latest message, whatever the range, and leaves out hidden people")
    func lastMessageIgnoresTheRange() {
        let march = DateRange(start: date(2025, 3, 1, 0), end: date(2025, 4, 1, 0))
        let report = engine(records).report(for: .person("alice"), in: march)
        #expect(report.total == 0)
        #expect(report.lastMessage == date(2025, 5, 10, 10, 15))
        #expect(engine(records).report(for: .group("g"), in: march).lastMessage == date(2025, 5, 20))
        #expect(engine(records).report(for: .person("bob"), in: march).lastMessage == nil)
        #expect(engine(records, hiding: ["alice"]).report(for: .person("alice"), in: march).lastMessage == nil)
    }
}
