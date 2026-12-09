import Foundation
import Testing
@testable import RecountCore

@Suite("Drifted people")
struct DriftedPeopleTests {
    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return value
    }
    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }
    /// Imported June 30, 2025. The last 90 days start April 2, and the 12 months before them,
    /// April 2, 2024 to April 2, 2025, have 365 days.
    private var importedAt: Date { date(2025, 6, 30, 12) }
    private var recentStart: Date { date(2025, 4, 2) }
    private var earlierStart: Date { date(2024, 4, 2) }

    /// `count` direct messages with `person`, an hour apart from `start`.
    private func messages(_ count: Int, with person: String, from start: Date, chat: String? = nil) -> [MessageRecord] {
        (0..<count).map { index in
            MessageRecord(id: "\(person)-\(start.timeIntervalSinceReferenceDate)-\(index)",
                          date: start.addingTimeInterval(Double(index) * 3_600),
                          conversationID: chat ?? "direct:\(person)", senderID: person, isFromMe: false)
        }
    }
    private func engine(_ records: [MessageRecord], hiding hidden: Set<String> = []) -> StatisticsEngine {
        let ids = ["exact", "short", "tenth", "below", "old", "hidden", "grouped"]
        let people = ids.map { Person(id: $0, addresses: ["\($0)@example.com"]) }
        let conversations = ids.map { Conversation(id: "direct:\($0)", participantIDs: [$0], isGroup: false) }
            + [Conversation(id: "group", participantIDs: ids, isGroup: true)]
        return StatisticsEngine(dataset: MessageDataset(messages: records, people: people, conversations: conversations,
                                                        importedAt: importedAt),
                                excludedPersonIDs: hidden, calendar: calendar)
    }

    private var records: [MessageRecord] {
        var records = messages(200, with: "exact", from: earlierStart)
        records += messages(199, with: "short", from: earlierStart)
        // 365 earlier messages make a 90-day pace of 90, so a tenth of it is 9.
        records += messages(365, with: "tenth", from: earlierStart) + messages(9, with: "tenth", from: recentStart)
        records += messages(365, with: "below", from: earlierStart) + messages(8, with: "below", from: recentStart)
        records += messages(500, with: "old", from: date(2023, 6, 1))
        records += messages(300, with: "hidden", from: earlierStart)
        records += messages(300, with: "grouped", from: earlierStart, chat: "group")
        return records
    }

    @Test("A person needs 200 earlier messages and fewer than a tenth of that pace since")
    func ruleBoundaries() {
        let drifted = engine(records).driftedPeople()
        #expect(drifted.map(\.personID) == ["below", "hidden", "exact"])
        let below = drifted[0]
        #expect(below.earlierCount == 365 && below.recentCount == 8)
        #expect(below.lastMessage == recentStart.addingTimeInterval(7 * 3_600))
        #expect(below.earlierMonthlyAverage == 365.0 / 12)
        #expect(drifted[2].recentCount == 0)
        #expect(drifted[2].lastMessage == earlierStart.addingTimeInterval(199 * 3_600))
    }

    @Test("Drift is measured at the import whatever the range, and hidden people stay out")
    func independentOfRangeAndHiding() {
        let oldRange = DateRange(start: date(2023, 1, 1), end: date(2023, 2, 1))
        let engine = engine(records, hiding: ["hidden"])
        #expect(engine.report(in: oldRange).drifted.map(\.personID) == ["below", "exact"])
        #expect(engine.report(for: .person("below"), in: oldRange).drifted.isEmpty)
    }

    @Test("At most five people are listed, the most earlier messages first")
    func limitAndOrder() {
        let ids = (1...7).map { "person-\($0)" }
        let records = ids.enumerated().flatMap { index, id in messages(200 + index, with: id, from: earlierStart) }
        let people = ids.map { Person(id: $0, addresses: ["\($0)@example.com"]) }
        let conversations = ids.map { Conversation(id: "direct:\($0)", participantIDs: [$0], isGroup: false) }
        let engine = StatisticsEngine(dataset: MessageDataset(messages: records, people: people, conversations: conversations,
                                                              importedAt: importedAt), calendar: calendar)
        #expect(engine.driftedPeople().map(\.personID) == ["person-7", "person-6", "person-5", "person-4", "person-3"])
    }
}
