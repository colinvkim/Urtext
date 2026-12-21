import Foundation
import Testing
@testable import UrtextCore

@Suite("Reactions")
struct ReactionTests {
    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return value
    }
    private func date(_ day: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2025, month: 3, day: day, hour: 12, minute: minute))!
    }
    private var march: DateRange { DateRange(start: date(1).addingTimeInterval(-86_400), end: date(31)) }

    /// Alice and Bob have direct chats. Carol is only in the group.
    private func engine(_ records: [MessageRecord], hiding hidden: Set<String> = []) -> StatisticsEngine {
        let people = ["alice", "bob", "carol"].map { Person(id: $0, addresses: ["\($0)@example.com"]) }
        let conversations = [Conversation(id: "a", participantIDs: ["alice"], isGroup: false),
                             Conversation(id: "b", participantIDs: ["bob"], isGroup: false),
                             Conversation(id: "g", participantIDs: ["alice", "bob", "carol"], isGroup: true)]
        return StatisticsEngine(dataset: MessageDataset(messages: records, people: people, conversations: conversations),
                                excludedPersonIDs: hidden, calendar: calendar)
    }
    private func message(_ id: String, _ date: Date, in chat: String, from sender: String?) -> MessageRecord {
        MessageRecord(id: id, date: date, conversationID: chat, senderID: sender, isFromMe: sender == nil)
    }
    /// A reaction by `sender`, or by me when `sender` is nil.
    private func reaction(_ id: String, _ date: Date, in chat: String, from sender: String?, _ tapback: Tapback,
                          on target: String?, removing: Bool = false) -> MessageRecord {
        MessageRecord(id: id, date: date, conversationID: chat, senderID: sender, isFromMe: sender == nil, kind: .reaction,
                      reaction: Reaction(tapback: tapback, isRemoval: removing, targetID: target))
    }
    private func counts(_ tapbacks: [TapbackCount]) -> [Tapback: Int] {
        Dictionary(uniqueKeysWithValues: tapbacks.map { ($0.tapback, $0.count) })
    }
    private func counts(_ people: [PersonCount]) -> [String: Int] {
        Dictionary(uniqueKeysWithValues: people.map { ($0.personID, $0.count) })
    }

    @Test("A removal cancels the earlier add only with the same sender, target, and tapback")
    func removalCancelsMatchingAdd() {
        let records = [message("mine", date(2), in: "a", from: nil),
                       message("theirs", date(2, 1), in: "a", from: "alice"),
                       reaction("love", date(2, 2), in: "a", from: "alice", .loved, on: "mine"),
                       reaction("unlove", date(2, 3), in: "a", from: "alice", .loved, on: "mine", removing: true),
                       reaction("like", date(2, 4), in: "a", from: "alice", .liked, on: "mine"),
                       reaction("unlaugh", date(2, 5), in: "a", from: "alice", .laughed, on: "mine", removing: true),
                       reaction("my-like", date(2, 6), in: "a", from: nil, .liked, on: "theirs"),
                       reaction("wrong-sender", date(2, 7), in: "a", from: nil, .liked, on: "mine", removing: true),
                       reaction("fire", date(2, 8), in: "a", from: nil, .emoji("🔥"), on: "theirs"),
                       reaction("un-heart-eyes", date(2, 9), in: "a", from: nil, .emoji("😍"), on: "theirs", removing: true)]
        let summary = engine(records).report(for: .person("alice"), in: march).reactionSummary
        #expect(counts(summary.theirs) == [.liked: 1])
        #expect(counts(summary.mine) == [.emoji("🔥"): 1])
    }

    @Test("A reaction keeps its target's author even when the target is an event")
    func reactionToEvent() {
        let event = MessageRecord(id: "event", date: date(1), conversationID: "a", senderID: "alice",
                                  isFromMe: false, kind: .system)
        let records = [event, message("direct", date(2), in: "a", from: "alice"),
                       reaction("like", date(3), in: "a", from: nil, .liked, on: "event")]
        let report = engine(records).report(in: march)
        #expect(report.total == 1)
        #expect(counts(report.reactionSummary.reactedToByMe) == ["alice": 1])
    }

    @Test("Placed stickers survive removing a sticker Tapback on the same photo", arguments: [true, false])
    func stickerPlacements(removeTapback: Bool) throws {
        let fixture = try DatabaseFixture()
        try fixture.createSchema()
        try fixture.execute("""
            INSERT INTO chat (ROWID, style, chat_identifier) VALUES (1, 45, 'alice@example.com');
            INSERT INTO message (ROWID, guid, date, is_from_me, associated_message_type, associated_message_guid) VALUES
              (1, 'photos', 700000000, 1, 0, NULL),
              (2, 'placed', 700000001, 0, 1000, 'p:1/photos'),
              (3, 'PLACED', 700000001, 0, 1000, 'p:1/photos'),
              (4, 'another', 700000002, 0, 1000, 'p:1/photos'),
              (5, 'tapback', 700000003, 0, 2007, 'p:1/photos'),
              (6, 'repeat', 700000004, 0, 2007, 'p:1/photos'),
              (7, 'remove', 700000005, 0, 3007, 'p:1/photos');
            INSERT INTO attachment (ROWID, is_sticker, mime_type) VALUES (1, 1, 'image/png'), (2, 1, 'image/png');
            INSERT INTO message_attachment_join VALUES (2, 1), (4, 2);
            INSERT INTO chat_message_join SELECT 1, ROWID FROM message WHERE ROWID <= \(removeTapback ? 7 : 6);
            """)
        let data = try MessagesImporter().load(from: fixture.url)
        let range = DatePreset.allTime.resolve(availableDates: data.messages.map(\.date), calendar: calendar)
        let report = StatisticsEngine(dataset: data, calendar: calendar).report(in: range)
        let expected = removeTapback ? 2 : 3
        #expect(report.total == 1)
        #expect(report.attachments.counts.isEmpty)
        #expect(report.reactionSummary.theirs == [TapbackCount(tapback: .sticker, count: expected)])
        #expect(report.reactionSummary.reactingToMe == [PersonCount(personID: "address:alice@example.com", count: expected)])
    }

    @Test("Each photo in a message keeps its own reactions")
    func partsAreSeparate() throws {
        let fixture = try DatabaseFixture()
        try fixture.createSchema()
        try fixture.execute("""
            INSERT INTO chat (ROWID, style, chat_identifier) VALUES (1, 45, 'alice@example.com');
            INSERT INTO message (ROWID, guid, date, is_from_me, associated_message_type, associated_message_guid) VALUES
              (1, 'photos', 700000000, 1, 0, NULL), (2, 'love-first', 700000001, 0, 2000, 'p:0/photos'),
              (3, 'love-second', 700000002, 0, 2000, 'p:1/photos'), (4, 'unlove-second', 700000003, 0, 3000, 'p:1/photos');
            INSERT INTO chat_message_join SELECT 1, ROWID FROM message;
            """)
        let data = try MessagesImporter().load(from: fixture.url)
        let range = DatePreset.allTime.resolve(availableDates: data.messages.map(\.date), calendar: calendar)
        let summary = StatisticsEngine(dataset: data, calendar: calendar).report(in: range).reactionSummary
        #expect(summary.theirs == [TapbackCount(tapback: .loved, count: 1)])
    }

    @Test("Emoji additions, duplicates and removals agree across presentation variants", arguments: [
        ("⭐", "⭐️"), ("❤", "❤️"), ("☕︎", "☕"), ("👩‍⚕", "👩‍⚕️"), ("👍🏽", "👍️🏽")
    ])
    func reactionVariants(first: String, second: String) {
        let records = [
            message("mine", date(2), in: "a", from: nil),
            reaction("add", date(2, 1), in: "a", from: "alice", .emoji(first), on: "mine"),
            reaction("again", date(2, 2), in: "a", from: "alice", .emoji(second), on: "mine")
        ]
        let standing = engine(records).report(in: march).reactionSummary.theirs
        #expect(standing.map(\.count) == [1])
        let removal = reaction("remove", date(2, 3), in: "a", from: "alice", .emoji(second), on: "mine", removing: true)
        #expect(engine(records + [removal]).report(in: march).reactionSummary.isEmpty)
    }

    @Test("Rows with the same second keep the order of additions, removals, and repeat additions")
    func equalDates() throws {
        let fixture = try DatabaseFixture()
        try fixture.createSchema()
        try fixture.execute("""
            INSERT INTO chat (ROWID, style, chat_identifier) VALUES (1, 45, 'alice@example.com');
            INSERT INTO message (ROWID, guid, date, associated_message_type, associated_message_guid) VALUES
              (1, 'target', 700000000, 0, NULL),
              (2, 'z-add', 700000001, 2000, 'p:0/target'),
              (3, 'a-remove', 700000001, 3000, 'p:0/target'),
              (4, 'b-add', 700000001, 2001, 'p:0/target'),
              (5, 'd-remove', 700000001, 3001, 'p:0/target'),
              (6, 'c-readd', 700000001, 2001, 'p:0/target');
            INSERT INTO chat_message_join SELECT 1, ROWID FROM message;
            """)
        var data = try MessagesImporter().load(from: fixture.url)
        let range = DatePreset.allTime.resolve(availableDates: data.messages.map(\.date), calendar: calendar)
        for _ in 0..<2 {
            let result = StatisticsEngine(dataset: data, calendar: calendar).report(in: range)
            #expect(result.reactionSummary.theirs == [TapbackCount(tapback: .liked, count: 1)])
            data.messages.reverse()
        }
    }

    @Test("Nanosecond dates preserve event order and the last instant before midnight")
    func nanosecondDates() throws {
        let fixture = try DatabaseFixture()
        try fixture.createSchema()
        let midnight = calendar.startOfDay(for: date(3))
        let nanos = Int64(midnight.timeIntervalSinceReferenceDate) * 1_000_000_000
        try fixture.execute("""
            INSERT INTO chat (ROWID, style, chat_identifier) VALUES (1, 45, 'alice@example.com');
            INSERT INTO message (ROWID, guid, date, associated_message_type, associated_message_guid) VALUES
              (1, 'target', \(nanos - 1), 0, NULL),
              (2, 'remove', \(nanos + 1), 3001, 'p:0/target'),
              (3, 'add', \(nanos), 2001, 'p:0/target');
            INSERT INTO chat_message_join SELECT 1, ROWID FROM message;
            """)
        var data = try MessagesImporter().load(from: fixture.url)
        #expect(data.messages.map(\.id) == ["target", "add", "remove"])
        data.messages.reverse()
        let engine = StatisticsEngine(dataset: data, calendar: calendar)
        #expect(engine.report(in: DateRange(start: date(2), end: midnight)).total == 1)
        #expect(engine.report(in: march).reactionSummary.isEmpty)
    }

    @Test("A removal with no earlier add counts nothing, and a reaction added again after removal counts once")
    func unmatchedRemovalCountsNothing() {
        let records = [message("mine", date(2), in: "a", from: nil),
                       reaction("unlove-first", date(2, 1), in: "a", from: "alice", .loved, on: "mine", removing: true),
                       reaction("love", date(2, 2), in: "a", from: "alice", .loved, on: "mine"),
                       reaction("love-again", date(2, 3), in: "a", from: "alice", .loved, on: "mine"),
                       reaction("unsticker", date(2, 4), in: "a", from: "alice", .sticker, on: nil, removing: true)]
        let summary = engine(records).report(for: .person("alice"), in: march).reactionSummary
        #expect(counts(summary.theirs) == [.loved: 1])
        #expect(summary.mine.isEmpty)
    }

    @Test("Reactions to my messages and my reactions to theirs land on separate lists, groups included")
    func reactionsToMeAndFromMe() {
        let records = [message("to-bob", date(3), in: "b", from: nil),
                       message("to-alice", date(3), in: "a", from: nil),
                       message("from-alice", date(3, 1), in: "a", from: "alice"),
                       message("to-group", date(3, 2), in: "g", from: nil),
                       message("from-bob", date(3, 3), in: "g", from: "bob"),
                       message("from-carol", date(3, 4), in: "g", from: "carol"),
                       reaction("alice-loves-mine", date(3, 5), in: "a", from: "alice", .loved, on: "to-alice"),
                       reaction("alice-laughs-at-mine", date(3, 6), in: "g", from: "alice", .laughed, on: "to-group"),
                       reaction("bob-loves-mine", date(3, 7), in: "g", from: "bob", .loved, on: "to-group"),
                       reaction("carol-loves-mine", date(3, 8), in: "g", from: "carol", .loved, on: "to-group"),
                       reaction("alice-on-bob", date(3, 9), in: "g", from: "alice", .liked, on: "from-bob"),
                       reaction("i-like-alice", date(3, 10), in: "a", from: nil, .liked, on: "from-alice"),
                       reaction("i-laugh-at-bob", date(3, 11), in: "g", from: nil, .laughed, on: "from-bob"),
                       reaction("i-laugh-at-carol", date(3, 12), in: "g", from: nil, .laughed, on: "from-carol"),
                       reaction("i-love-mine", date(3, 13), in: "g", from: nil, .loved, on: "to-group"),
                       reaction("unknown-target", date(3, 14), in: "g", from: nil, .loved, on: "not-imported")]
        let summary = engine(records).report(in: march).reactionSummary
        // Carol has no direct chat, so she isn't listed, though her reactions still count.
        #expect(summary.reactingToMe == [PersonCount(personID: "alice", count: 2), PersonCount(personID: "bob", count: 1)])
        #expect(summary.reactedToByMe == [PersonCount(personID: "alice", count: 1), PersonCount(personID: "bob", count: 1)])
        // Ties follow the order Messages shows tapbacks in.
        #expect(summary.mine == [TapbackCount(tapback: .loved, count: 2), TapbackCount(tapback: .laughed, count: 2),
                                 TapbackCount(tapback: .liked, count: 1)])
        #expect(counts(summary.theirs) == [.loved: 3, .laughed: 1, .liked: 1])
        #expect(summary.reactors.isEmpty)

        let group = engine(records).report(for: .group("g"), in: march).reactionSummary
        #expect(group.reactors.map(\.count) == [4, 2, 1, 1])
        #expect(group.reactors.first?.isMe == true)
        #expect(group.reactingToMe.isEmpty && group.reactedToByMe.isEmpty)

        let alice = engine(records).report(for: .person("alice"), in: march).reactionSummary
        #expect(counts(alice.mine) == [.liked: 1])
        #expect(counts(alice.theirs) == [.loved: 1])
    }

    @Test("Replacements keep their first date and later removals never restore an older Tapback")
    func rangeLimitsReactions() {
        let records = [message("mine", date(1), in: "a", from: nil),
                       reaction("before", date(1, 1).addingTimeInterval(-40 * 86_400), in: "a", from: "alice", .liked, on: "mine"),
                       reaction("inside", date(2), in: "a", from: "alice", .loved, on: "mine"),
                       reaction("old", date(2, 1), in: "a", from: "alice", .liked, on: "other"),
                       reaction("repeat", date(3), in: "a", from: "alice", .loved, on: "mine"),
                       reaction("removed-later", date(3), in: "a", from: "alice", .laughed, on: "other"),
                       reaction("removal", date(3).addingTimeInterval(40 * 86_400), in: "a", from: "alice", .laughed,
                                on: "other", removing: true)]
        let engine = engine(records)
        let earlier = DateRange(start: date(1).addingTimeInterval(-45 * 86_400), end: date(2))
        let replacement = DateRange(start: date(2), end: date(3))
        #expect(engine.report(in: earlier).reactionSummary.isEmpty)
        #expect(counts(engine.report(in: replacement).reactionSummary.theirs) == [.loved: 1])
        let summary = engine.report(in: march).reactionSummary
        #expect(counts(summary.theirs) == [.loved: 1])
        #expect(summary.reactingToMe == [PersonCount(personID: "alice", count: 1)])
    }

    @Test("Hiding a person drops their direct reactions and keeps them off the lists")
    func hiddenPeopleAreExcluded() {
        let records = [message("to-bob", date(4), in: "b", from: nil),
                       message("to-alice", date(4), in: "a", from: nil),
                       message("to-group", date(4, 1), in: "g", from: nil),
                       reaction("direct", date(4, 2), in: "a", from: "alice", .loved, on: "to-alice"),
                       reaction("in-group", date(4, 3), in: "g", from: "alice", .liked, on: "to-group"),
                       reaction("bob-in-group", date(4, 4), in: "g", from: "bob", .liked, on: "to-group")]
        let hidden = engine(records, hiding: ["alice"])
        let summary = hidden.report(in: march).reactionSummary
        #expect(summary.reactingToMe == [PersonCount(personID: "bob", count: 1)])
        #expect(counts(summary.theirs) == [.liked: 2])
        #expect(hidden.report(for: .person("alice"), in: march).reactionSummary.isEmpty)
    }

    @Test("Someone whose direct chat has only events stays off Overview's lists")
    func eventsAreNotDirectMessages() {
        let location = MessageRecord(id: "location", date: date(5), conversationID: "b", senderID: "bob", isFromMe: false, kind: .system)
        let records = [location, message("to-alice", date(5), in: "a", from: nil), message("to-group", date(5), in: "g", from: nil),
                       reaction("alice", date(5, 1), in: "g", from: "alice", .loved, on: "to-group"),
                       reaction("bob", date(5, 2), in: "g", from: "bob", .loved, on: "to-group")]
        #expect(engine(records).report(in: march).reactionSummary.reactingToMe == [PersonCount(personID: "alice", count: 1)])
    }
}
