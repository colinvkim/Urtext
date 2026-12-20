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
        [Person(id: "alice", addresses: ["alice@example.com"], displayName: "Alice"),
         Person(id: "bob", addresses: ["bob@example.com"], displayName: "Bob")]
    }

    private var conversations: [Conversation] {
        [Conversation(id: "a", title: "Old Alice label", participantIDs: ["alice"], isGroup: false),
         Conversation(id: "a-sms", title: "Alice SMS", participantIDs: ["alice"], isGroup: false),
         Conversation(id: "b", title: "Bob", participantIDs: ["bob"], isGroup: false),
         Conversation(id: "g", title: "Weekend Plans", participantIDs: ["alice", "bob"], isGroup: true),
         Conversation(id: "g2", title: "Other Group", participantIDs: ["alice", "bob"], isGroup: true)]
    }

    private func message(_ id: String, _ date: Date, chat: String = "a", sent: Bool = false,
                         kind: MessageKind = .message, emojis: [String: Int]? = nil) -> MessageRecord {
        MessageRecord(id: id, date: date, conversationID: chat, senderID: sent ? nil : "alice",
                      isFromMe: sent, kind: kind, emojiCounts: emojis)
    }

    private func dataset(_ messages: [MessageRecord]) -> MessageDataset {
        MessageDataset(messages: messages, people: people, conversations: conversations)
    }

    @Test("Attachments add up by kind and direction, and Overview ranks who sends photos and voice messages")
    func attachments() {
        func message(_ id: String, _ day: Int, in chat: String, from sender: String?, _ attachments: [AttachmentKind: Int]) -> MessageRecord {
            MessageRecord(id: id, date: date(1, day), conversationID: chat, senderID: sender, isFromMe: sender == nil, attachments: attachments)
        }
        let engine = StatisticsEngine(dataset: dataset([
            message("mine", 1, in: "a", from: nil, [.photo: 2]),
            message("alice", 2, in: "a", from: "alice", [.photo: 1, .video: 1]),
            message("bob", 2, in: "b", from: "bob", [:]),
            message("alice-group", 3, in: "g", from: "alice", [.photo: 3]),
            message("bob-group", 3, in: "g", from: "bob", [.photo: 1, .voiceMessage: 1]),
            message("stranger", 3, in: "g", from: "stranger", [.voiceMessage: 4]),
            message("later", 20, in: "a", from: "alice", [.file: 9])
        ]), calendar: calendar)
        let range = DateRange(start: date(1, 1), end: date(1, 10))

        let overview = engine.report(in: range).attachments
        #expect(overview.counts == [AttachmentCount(kind: .photo, sent: 2, received: 5),
                                    AttachmentCount(kind: .voiceMessage, sent: 0, received: 5),
                                    AttachmentCount(kind: .video, sent: 0, received: 1)])
        #expect(overview.photoSenders == [PersonCount(personID: "alice", count: 4), PersonCount(personID: "bob", count: 1)])
        #expect(overview.voiceMessageSenders == [PersonCount(personID: "bob", count: 1)])

        let alice = engine.report(for: .person("alice"), in: range).attachments
        #expect(alice.counts == [AttachmentCount(kind: .photo, sent: 2, received: 1), AttachmentCount(kind: .video, sent: 0, received: 1)])
        #expect(alice.photoSenders.isEmpty)
    }

    @Test("Emoji counts separate directions, events, duplicates, and unavailable text")
    func testEmojiOccurrencesSeparateDirectionsEventsDuplicatesAndMissingText() {
        let sent = message("sent", date(1, 1, 12), sent: true, emojis: ["👍🏽": 3, "❤️": 1])
        let records = [sent, sent,
                       message("received", date(1, 2), emojis: ["👍🏽": 1, "❤️": 3]),
                       message("no-emojis", date(1, 3), emojis: [:]),
                       message("unavailable", date(1, 4)),
                       message("reaction", date(1, 5), kind: .reaction, emojis: ["😂": 10]),
                       message("system", date(1, 5), kind: .system, emojis: ["😂": 10]),
                       message("end", date(2), emojis: ["😂": 10])]
        let report = StatisticsEngine(dataset: dataset(records), calendar: calendar)
            .report(in: DateRange(start: date(1), end: date(2)))

        #expect(report.total == 4)
        #expect(report.emojiAnalyzedMessages == 3)
        #expect(report.emojis.map(\.emoji) == ["👍🏽", "❤️"].sorted())
        #expect(report.emojis.map(\.total) == [4, 4])
        let thumbs = report.emojis.first { $0.emoji == "👍🏽" }
        #expect(thumbs?.sent == 3)
        #expect(thumbs?.received == 1)
    }

    @Test("Emoji rankings respect scope and exclusions")
    func testEmojiRankingsRespectScopeAndExclusions() {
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
    }

    @Test("Sent emoji rank by how often I sent them and leave out emoji I only received")
    func testSentEmojiRankBySentCount() {
        let records = [message("sent", date(1), sent: true, emojis: ["😂": 1, "👍": 3, "🎉": 3]),
                       message("received", date(1), emojis: ["😂": 10, "❤️": 5, "👍": 1])]
        let report = StatisticsEngine(dataset: dataset(records), calendar: calendar)
            .report(in: DateRange(start: date(1), end: date(2)))

        #expect(report.emojis(for: .all).map(\.emoji) == ["😂", "❤️", "👍", "🎉"])
        #expect(report.emojis(for: .all).map { $0.count(for: .all) } == [11, 5, 4, 3])
        #expect(report.emojis(for: .sent).map(\.emoji) == ["🎉", "👍", "😂"])
        #expect(report.emojis(for: .sent).map { $0.count(for: .sent) } == [3, 3, 1])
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
        #expect(report.topContactsByMonth[0].leaders.first?.person.displayName == "Renamed Alice")
        #expect(report.topContactsByMonth[0].leaders.first?.total == 2)
        #expect(report.topContactsByMonth[0].leaders.first?.sent == 1)
        #expect(report.topContactsByMonth[0].leaders.first?.received == 1)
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
        data.people = people.map { Person(id: $0.id, addresses: $0.addresses, displayName: "Same Name") }
        data.conversations += [Conversation(id: "bad", title: "Bad direct", participantIDs: ["alice", "bob"], isGroup: false),
                               Conversation(id: "unknown", title: "Unknown", participantIDs: ["unknown"], isGroup: false)]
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

    @Test("Highlights use included messages, IDs, and the selected scope")
    func testHighlightsUseIncludedMessagesIDsAndScope() {
        let records = [message("a1", date(1)), message("a2", date(1, 2), chat: "a-sms"),
                       message("b1", date(1), chat: "b"), message("group1", date(2), chat: "g"),
                       message("group2", date(2), chat: "g"), message("other", date(2), chat: "g2"),
                       message("reaction", date(2), kind: .reaction), message("outside", date(3), chat: "b")]
        let range = DateRange(start: date(1), end: date(3))
        let engine = StatisticsEngine(dataset: dataset(records), calendar: calendar)
        #expect(engine.report(in: range).highlights == [
            .busiestMonth(date(1), messages: 3, isTie: true),
            .busiestDay(date(2), messages: 3, isTie: false),
            .topPerson(personID: "alice", messages: 2),
            .topGroup(conversationID: "g", messages: 2),
            .longestStreak(personID: "alice", streak: DayStreak(start: date(1), days: 2))
        ])
        #expect(engine.report(for: .person("alice"), in: range).highlights == [
            .busiestMonth(date(1), messages: 2, isTie: false),
            .busiestDay(date(1), messages: 1, isTie: true)
        ])
        #expect(engine.report(for: .group("g"), in: range).highlights == [
            .busiestMonth(date(2), messages: 2, isTie: false),
            .busiestDay(date(2), messages: 2, isTie: false)
        ])

        let excluded = StatisticsEngine(dataset: dataset(records), excludedPersonIDs: ["alice"],
                                        excludedConversationIDs: ["g"], calendar: calendar).report(in: range).highlights
        #expect(excluded.contains(.topPerson(personID: "bob", messages: 1)))
        #expect(excluded.contains(.topGroup(conversationID: "g2", messages: 1)))
    }

    @Test("Highlights omit tied person and group winners and empty activity")
    func testHighlightsOmitAmbiguousContactAndGroupWinnersAndEmptyActivity() {
        let records = [message("a", date(1)), message("b", date(1), chat: "b"),
                       message("g", date(1), chat: "g"), message("g2", date(1), chat: "g2")]
        let engine = StatisticsEngine(dataset: dataset(records), calendar: calendar)
        let report = engine.report(in: DateRange(start: date(1), end: date(2)))
        #expect(report.highlights == [.busiestMonth(date(1), messages: 4, isTie: false),
                                      .busiestDay(date(1), messages: 4, isTie: false)])
        #expect(engine.report(in: DateRange(start: date(2), end: date(3))).highlights.isEmpty)
        #expect(engine.report(in: DateRange(start: date(1), end: date(1))).highlights.isEmpty)
        let events = StatisticsEngine(dataset: dataset([message("reaction", date(1), kind: .reaction)]), calendar: calendar)
        #expect(events.report(in: DateRange(start: date(1), end: date(2))).highlights.isEmpty)
    }

    @Test("The longest-streak highlight needs a sole leader with at least two days")
    func testLongestStreakHighlightNeedsASoleLeader() {
        let range = DateRange(start: date(1), end: date(2))
        func streaks(_ records: [MessageRecord]) -> [StatisticsHighlight] {
            StatisticsEngine(dataset: dataset(records), calendar: calendar).report(in: range).highlights.filter {
                if case .longestStreak = $0 { true } else { false }
            }
        }
        let alice = (1...3).map { message("alice-\($0)", date(1, $0)) }
        let bob = (10...12).map { message("bob-\($0)", date(1, $0), chat: "b") }
        #expect(streaks(alice + bob).isEmpty)
        #expect(streaks(alice + bob + [message("bob-13", date(1, 13), chat: "b")])
                == [.longestStreak(personID: "bob", streak: DayStreak(start: date(1, 10), days: 4))])
        #expect(streaks([message("one-day", date(1, 5)), message("same-day", date(1, 5, 9))]).isEmpty)
    }

    @Test("The quickest replier needs enough replies and a sole fastest median")
    func testQuickestReplierNeedsEnoughRepliesAndASoleLeader() {
        let range = DateRange(start: date(1), end: date(2))
        let minimum = StatisticsHighlight.quickestReplierMinimumReplies
        #expect(minimum == 20)
        /// I write, then they answer after `wait` seconds, every ten minutes.
        func exchanges(_ chat: String, _ count: Int, wait: TimeInterval, day: Int) -> [MessageRecord] {
            (0..<count).flatMap { index in
                let start = date(1, day).addingTimeInterval(Double(index) * 600)
                return [message("\(chat)-me-\(index)", start, chat: chat, sent: true),
                        message("\(chat)-reply-\(index)", start.addingTimeInterval(wait), chat: chat)]
            }
        }
        func quickest(_ records: [MessageRecord]) -> [StatisticsHighlight] {
            StatisticsEngine(dataset: dataset(records), calendar: calendar).report(in: range).highlights.filter {
                if case .quickestReplier = $0 { true } else { false }
            }
        }
        let alice = exchanges("a", minimum, wait: 120, day: 5)
        #expect(quickest(alice + exchanges("b", minimum - 1, wait: 30, day: 6))
                == [.quickestReplier(personID: "alice", replies: ReplyTime(median: 120, samples: minimum))])
        #expect(quickest(alice + exchanges("b", minimum, wait: 30, day: 6))
                == [.quickestReplier(personID: "bob", replies: ReplyTime(median: 30, samples: minimum))])
        #expect(quickest(alice + exchanges("b", minimum, wait: 120, day: 6)).isEmpty)
    }

    @Test("Movers list the three biggest direct-message changes of at least ten, in each direction")
    func testMoversUseThresholdAndLimit() throws {
        /// Each person's direct messages in January (the previous period) and February (the selected one).
        let counts: [String: (january: Int, february: Int)] = [
            "p-30": (0, 30), "p-10": (5, 15), "p-9": (5, 14),
            "m-25": (25, 0), "m-20": (20, 0), "m-12": (14, 2), "m-10": (12, 2), "m-9": (11, 2)
        ]
        var records: [MessageRecord] = []
        for (id, count) in counts {
            records += (0..<count.january).map { message("\(id)-jan-\($0)", date(1, 1 + $0 % 28, 12), chat: id) }
            records += (0..<count.february).map { message("\(id)-feb-\($0)", date(2, 1 + $0 % 28, 12), chat: id, sent: true) }
        }
        records += (0..<40).map { message("group-\($0)", date(2, 3), chat: "g") }
        var data = dataset(records)
        data.people += counts.keys.map { Person(id: $0, addresses: ["\($0)@example.com"]) }
        data.conversations += counts.keys.map { Conversation(id: $0, title: $0, participantIDs: [$0], isGroup: false) }
        let february = DateRange(start: date(2), end: date(3), previousInterval: DateInterval(start: date(1), end: date(2)))
        let engine = StatisticsEngine(dataset: data, calendar: calendar)

        let movers = try #require(engine.report(in: february).movers)
        #expect(movers.rising == [Mover(personID: "p-30", current: 30, previous: 0),
                                  Mover(personID: "p-10", current: 15, previous: 5)])
        #expect(movers.falling == [Mover(personID: "m-25", current: 0, previous: 25),
                                   Mover(personID: "m-20", current: 0, previous: 20),
                                   Mover(personID: "m-12", current: 2, previous: 14)])
        #expect(engine.report(for: .person("p-30"), in: february).movers == nil)
        #expect(engine.report(in: DateRange(start: date(2), end: date(3))).movers == nil)
        let tooEarly = DateRange(start: date(1), end: date(2),
                                 previousInterval: DateInterval(start: date(1).addingTimeInterval(-31 * 86_400), end: date(1)))
        #expect(engine.report(in: tooEarly).movers == nil)
    }
}
