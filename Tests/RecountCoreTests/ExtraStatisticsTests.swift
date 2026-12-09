import Foundation
import Testing
@testable import RecountCore

@Suite("Additional statistics")
struct ExtraStatisticsTests {
    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return value
    }

    private func date(_ month: Int, _ day: Int = 1, _ hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2025, month: month, day: day, hour: hour))!
    }

    private var people: [Person] {
        [Person(id: "alice", address: "alice@example.com", displayName: "Alice"),
         Person(id: "bob", address: "bob@example.com", displayName: "Bob")]
    }

    private var conversations: [Conversation] {
        [Conversation(id: "a", name: "Old Alice label", participantIDs: ["alice"], isGroup: false),
         Conversation(id: "a-sms", name: "Alice SMS", participantIDs: ["alice"], isGroup: false),
         Conversation(id: "b", name: "Bob", participantIDs: ["bob"], isGroup: false),
         Conversation(id: "g", name: "Weekend Plans", participantIDs: ["alice", "bob"], isGroup: true),
         Conversation(id: "g2", name: "Other Group", participantIDs: ["alice", "bob"], isGroup: true)]
    }

    private func message(_ id: String, _ date: Date, chat: String = "a", sent: Bool = false,
                         kind: MessageKind = .message, emojis: [String: Int]? = nil) -> MessageRecord {
        MessageRecord(id: id, date: date, conversationID: chat, senderID: sent ? nil : "alice",
                      isFromMe: sent, kind: kind, emojiCounts: emojis)
    }

    private func dataset(_ messages: [MessageRecord], enabled: Bool = true) -> MessageDataset {
        MessageDataset(messages: messages, people: people, conversations: conversations, emojiAnalysisEnabled: enabled)
    }

    @Test("Emoji counts separate directions, events, duplicates, and unavailable text")
    func testEmojiOccurrencesSeparateDirectionsEventsDuplicatesAndMissingText() {
        let sent = message("sent", date(1, 1, 12), sent: true, emojis: ["👍🏽": 3, "❤️": 1])
        let records = [sent, sent,
                       message("received", date(1, 2), emojis: ["👍🏽": 1, "❤️": 3]),
                       message("no-emojis", date(1, 3), emojis: [:]),
                       message("unavailable", date(1, 4)),
                       message("reaction", date(1, 5), kind: .reaction, emojis: ["😂": 10]),
                       message("edit", date(1, 5), kind: .edit, emojis: ["😂": 10]),
                       message("system", date(1, 5), kind: .system, emojis: ["😂": 10]),
                       message("end", date(2), emojis: ["😂": 10])]
        let report = StatisticsEngine(dataset: dataset(records), calendar: calendar)
            .report(in: DateRange(start: date(1), end: date(2)))

        #expect(report.total == 4)
        #expect(report.emojiAnalyzedMessages == 3)
        #expect(report.emojiUnavailableMessages == 1)
        #expect(report.emojiAnalysisEnabled)
        #expect(report.emojis.map(\.emoji) == ["👍🏽", "❤️"].sorted())
        #expect(report.emojis.map(\.total) == [4, 4])
        let thumbs = report.emojis.first { $0.emoji == "👍🏽" }
        #expect(thumbs?.sent == 3)
        #expect(thumbs?.received == 1)
        #expect(report.reactions == 1)
    }

    @Test("Emoji rankings respect scope, exclusions, and disabled analysis")
    func testEmojiRankingsRespectScopeExclusionsAndDisabledAnalysis() {
        let records = [message("a", date(1), emojis: ["😀": 2]),
                       message("b", date(1), chat: "b", sent: true, emojis: ["❤️": 3]),
                       message("g", date(1), chat: "g", emojis: ["🎉": 4])]
        let range = DateRange(start: date(1), end: date(2))
        let engine = StatisticsEngine(dataset: dataset(records), calendar: calendar)
        #expect(engine.report(in: range).emojis.map(\.emoji) == ["🎉", "❤️", "😀"])
        #expect(engine.report(for: .person("alice"), in: range).emojis.map(\.emoji) == ["😀"])
        #expect(engine.report(for: .group("g"), in: range).emojis.map(\.emoji) == ["🎉"])

        let excluded = StatisticsEngine(dataset: dataset(records), excludedPersonIDs: ["alice"],
                                        excludedConversationIDs: ["g"], calendar: calendar).report(in: range)
        #expect(excluded.emojis.map(\.emoji) == ["❤️"])
        #expect(excluded.emojiAnalyzedMessages == 1)
        #expect(excluded.emojiUnavailableMessages == 0)

        let disabled = StatisticsEngine(dataset: dataset(records, enabled: false), calendar: calendar).report(in: range)
        #expect(!disabled.emojiAnalysisEnabled)
        #expect(disabled.emojis.isEmpty)
        #expect(disabled.emojiAnalyzedMessages == 0)
        #expect(disabled.emojiUnavailableMessages == 3)
    }

    @Test("Monthly leaders use local dates, combine services, and retain ties and empty months")
    func testMonthlyDirectLeadersUseSelectedLocalDatesCombineServicesAndKeepTiesAndEmptyMonths() {
        let january = message("january", date(1, 15, 12))
        let records = [message("before-start", date(1, 15, 11), chat: "b"), january, january,
                       message("january-sms", date(1, 16), chat: "a-sms", sent: true),
                       message("january-b", date(1, 17), chat: "b"),
                       message("february-group", date(2), chat: "g"),
                       message("february-reaction", date(2), chat: "b", kind: .reaction),
                       message("march-a", date(3, 1)),
                       message("march-b", date(3, 31, 23), chat: "b"),
                       message("excluded-end", date(4), chat: "b")]
        var data = dataset(records)
        data.messages.reverse()
        data.people[0].displayName = "Renamed Alice"
        let report = StatisticsEngine(dataset: data, calendar: calendar)
            .report(in: DateRange(start: date(1, 15, 12), end: date(4)))

        #expect(report.topContactsByMonth.map(\.date) == [date(1), date(2), date(3)])
        #expect(report.topContactsByMonth[0].leaders.map(\.id) == ["alice"])
        #expect(report.topContactsByMonth[0].leaders.first?.person.name == "Renamed Alice")
        #expect(report.topContactsByMonth[0].leaders.first?.total == 2)
        #expect(report.topContactsByMonth[0].leaders.first?.sent == 1)
        #expect(report.topContactsByMonth[0].leaders.first?.received == 1)
        #expect(report.topContactsByMonth[0].leaders.first?.activeDays == 2)
        #expect(report.topContactsByMonth[0].leaders.first?.latestMessage == date(1, 16))
        #expect(report.topContactsByMonth[1].leaders.isEmpty)
        #expect(Set(report.topContactsByMonth[2].leaders.map(\.id)) == ["alice", "bob"])
        #expect(report.topContactsByMonth[2].leaders.map(\.total) == [1, 1])
    }

    @Test("Monthly leaders exclude invalid conversations and order ties consistently")
    func testMonthlyLeadersIgnoreMalformedUnknownAndExcludedConversationsAndUseStableTieOrdering() {
        var data = dataset([message("a", date(1)), message("b", date(1), chat: "b"),
                            message("malformed", date(1), chat: "bad"),
                            message("unknown", date(1), chat: "unknown"),
                            message("missing-chat", date(1), chat: "missing")])
        data.people = people.map { Person(id: $0.id, address: $0.address, displayName: "Same Name") }
        data.conversations += [Conversation(id: "bad", name: "Bad direct", participantIDs: ["alice", "bob"], isGroup: false),
                               Conversation(id: "unknown", name: "Unknown", participantIDs: ["unknown"], isGroup: false)]
        data.conversations.append(data.conversations[0])
        data.people.append(data.people[0])
        let range = DateRange(start: date(1), end: date(2))
        let engine = StatisticsEngine(dataset: data, calendar: calendar)
        #expect(engine.report(in: range).topContactsByMonth[0].leaders.map(\.id) == ["alice", "bob"])
        #expect(engine.report(in: range).topContactsByMonth[0].leaders.map(\.total) == [1, 1])
        #expect(engine.report(for: .person("alice"), in: range).topContactsByMonth.isEmpty)
        #expect(engine.report(for: .group("g"), in: range).topContactsByMonth.isEmpty)

        let excluded = StatisticsEngine(dataset: data, excludedPersonIDs: ["alice"], calendar: calendar)
        #expect(excluded.report(in: range).topContactsByMonth[0].leaders.map(\.id) == ["bob"])
        let conversationExcluded = StatisticsEngine(dataset: data, excludedConversationIDs: ["b"], calendar: calendar)
        #expect(conversationExcluded.report(in: range).topContactsByMonth[0].leaders.map(\.id) == ["alice"])
        #expect(engine.report(in: DateRange(start: date(1), end: date(1))).topContactsByMonth.isEmpty)
    }

    @Test("Highlights use included messages, current names, and the selected scope")
    func testHighlightsUseIncludedMessagesCurrentNamesAndScope() {
        let records = [message("a1", date(1)), message("a2", date(1, 2), chat: "a-sms"),
                       message("b1", date(1), chat: "b"), message("group1", date(2), chat: "g"),
                       message("group2", date(2), chat: "g"), message("other", date(2), chat: "g2"),
                       message("reaction", date(2), kind: .reaction), message("outside", date(3), chat: "b")]
        var data = dataset(records)
        data.people[0].displayName = "New Name"
        data.conversations[3].name = "New Group Name"
        let range = DateRange(start: date(1), end: date(3))
        let engine = StatisticsEngine(dataset: data, calendar: calendar)
        let highlights = engine.report(in: range).highlights
        #expect(highlights.map(\.kind) == [.busiestMonth, .topPerson, .topGroup, .activeDays])
        #expect(highlights[0].date == date(1))
        #expect(highlights[0].count == 3)
        #expect(highlights[0].isTie)
        #expect(highlights[1].name == "New Name")
        #expect(highlights[1].targetID == "alice")
        #expect(highlights[1].count == 2)
        #expect(highlights[2].name == "New Group Name")
        #expect(highlights[2].targetID == "g")
        #expect(highlights[2].count == 2)
        #expect(highlights[3].count == 3)
        #expect(Set(highlights.map(\.id)).count == highlights.count)

        let person = engine.report(for: .person("alice"), in: range).highlights
        #expect(person.map(\.kind) == [.busiestMonth, .activeDays])
        #expect(person.map(\.count) == [2, 2])
        #expect(!person[0].isTie)
        let group = engine.report(for: .group("g"), in: range).highlights
        #expect(group.map(\.kind) == [.busiestMonth, .activeDays])
        #expect(group.map(\.count) == [2, 1])

        let excluded = StatisticsEngine(dataset: data, excludedPersonIDs: ["alice"],
                                        excludedConversationIDs: ["g"], calendar: calendar).report(in: range).highlights
        #expect(excluded.first { $0.kind == .topPerson }?.targetID == "bob")
        #expect(excluded.first { $0.kind == .topGroup }?.targetID == "g2")
    }

    @Test("Highlights omit tied person and group winners and empty activity")
    func testHighlightsOmitAmbiguousContactAndGroupWinnersAndEmptyActivity() {
        let records = [message("a", date(1)), message("b", date(1), chat: "b"),
                       message("g", date(1), chat: "g"), message("g2", date(1), chat: "g2")]
        let engine = StatisticsEngine(dataset: dataset(records), calendar: calendar)
        let report = engine.report(in: DateRange(start: date(1), end: date(2)))
        #expect(report.highlights.map(\.kind) == [.busiestMonth, .activeDays])
        #expect(engine.report(in: DateRange(start: date(2), end: date(3))).highlights.isEmpty)
        #expect(engine.report(in: DateRange(start: date(1), end: date(1))).highlights.isEmpty)
        let events = StatisticsEngine(dataset: dataset([message("reaction", date(1), kind: .reaction)]), calendar: calendar)
        #expect(events.report(in: DateRange(start: date(1), end: date(2))).highlights.isEmpty)
    }
}
