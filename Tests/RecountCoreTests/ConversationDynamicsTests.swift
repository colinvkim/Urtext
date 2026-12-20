import Foundation
import Testing
@testable import RecountCore

@Suite("Conversation dynamics")
struct ConversationDynamicsTests {
    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return value
    }
    private func date(_ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2025, month: month, day: day, hour: hour, minute: minute))!
    }
    private func message(_ id: String, _ date: Date, chat: String = "a", me: Bool = false) -> MessageRecord {
        let sender = me ? nil : ["a": "alice", "b": "bob"][chat] ?? "alice"
        return MessageRecord(id: id, date: date, conversationID: chat, senderID: sender, isFromMe: me)
    }
    @Test("Edited messages count for whoever sent them, in the selected chat and dates")
    func editedMessages() {
        func edited(_ id: String, _ date: Date, chat: String = "a", me: Bool = false) -> MessageRecord {
            var record = message(id, date, chat: chat, me: me)
            record.isEdited = true
            return record
        }
        let report = engine([message("plain", date(3, 1)), edited("mine", date(3, 1), me: true),
                             edited("hers", date(3, 1)), edited("hers2", date(3, 2)),
                             edited("bob", date(3, 1), chat: "b"), edited("later", date(4, 1), me: true)])
            .report(for: .person("alice"), in: DateRange(start: date(3, 1, 0), end: date(3, 3, 0)))
        #expect(report.dynamics.editedByMe == 1)
        #expect(report.dynamics.editedByOthers == 2)
        #expect(report.total == 4)
    }

    private func engine(_ messages: [MessageRecord]) -> StatisticsEngine {
        let people = [Person(id: "alice", addresses: ["alice@example.com"]), Person(id: "bob", addresses: ["bob@example.com"])]
        let conversations = [Conversation(id: "a", title: "Alice", participantIDs: ["alice"], isGroup: false),
                             Conversation(id: "b", title: "Bob", participantIDs: ["bob"], isGroup: false),
                             Conversation(id: "g", title: "Friends", participantIDs: ["alice", "bob"], isGroup: true)]
        return StatisticsEngine(dataset: MessageDataset(messages: messages, people: people, conversations: conversations),
                                calendar: calendar)
    }
    private var march: DateRange { DateRange(start: date(3, 1, 0), end: date(4, 1, 0)) }

    @Test("A gap of six hours or more starts a new session, and so does the start of the range")
    func sessionsSplitAtTheGap() {
        let records = [message("before-range", date(2, 28, 23, 59), me: true),
                       message("first-in-range", date(3, 1, 0, 1)),
                       message("me", date(3, 1, 9, 0), me: true),
                       message("alice-1", date(3, 1, 9, 10)),
                       message("exactly-six-hours", date(3, 1, 15, 10)),
                       message("under-six-hours", date(3, 1, 21, 9), me: true)]
        let dynamics = engine(records).report(for: .person("alice"), in: march).dynamics
        #expect(dynamics.sessions == 3)
        #expect(dynamics.startedByMe == 1)
        #expect(dynamics.startedByOthers == 2)
    }

    @Test("A reply waits from the first message of the run it answers, and medians use every reply")
    func replyTimesStartAtTheFirstUnansweredMessage() throws {
        let records = [message("alice-1", date(3, 3, 10, 0)), message("alice-2", date(3, 3, 10, 30)),
                       message("me-60m", date(3, 3, 11, 0), me: true), message("me-more", date(3, 3, 11, 5), me: true),
                       message("alice-20m", date(3, 3, 11, 20)), message("alice-more", date(3, 3, 11, 21)),
                       message("me-10m", date(3, 3, 11, 30), me: true),
                       message("alice-5m", date(3, 3, 11, 35)), message("alice-more-again", date(3, 3, 11, 50)),
                       message("me-25m", date(3, 3, 12, 0), me: true),
                       message("alice-50m", date(3, 3, 12, 50))]
        let dynamics = engine(records).report(for: .person("alice"), in: march).dynamics
        let mine = try #require(dynamics.myReplies)
        let theirs = try #require(dynamics.theirReplies)
        #expect(mine.samples == 3)
        #expect(mine.median == 25 * 60)
        #expect(theirs.samples == 3)
        #expect(theirs.median == 20 * 60)
    }

    @Test("An even number of replies has the average of the middle two as its median")
    func evenMedian() throws {
        let records = [message("bob", date(3, 3, 9, 0), chat: "b"), message("me-10m", date(3, 3, 9, 10), chat: "b", me: true),
                       message("bob-30m", date(3, 3, 9, 40), chat: "b"), message("me-40m", date(3, 3, 10, 20), chat: "b", me: true)]
        let dynamics = engine(records).report(for: .person("bob"), in: march).dynamics
        #expect(dynamics.myReplies == ReplyTime(median: 25 * 60, samples: 2))
        #expect(dynamics.theirReplies == ReplyTime(median: 30 * 60, samples: 1))
    }

    @Test("All messages combine conversations without treating one chat's message as a reply in another")
    func overviewKeepsConversationsApart() {
        let records = [message("me-to-alice", date(3, 3, 10, 0), me: true),
                       message("bob-starts", date(3, 3, 10, 5), chat: "b"),
                       message("alice-replies", date(3, 3, 10, 10)),
                       message("group-starts", date(3, 3, 10, 15), chat: "g"),
                       message("me-in-group", date(3, 3, 10, 20), chat: "g", me: true)]
        let dynamics = engine(records).report(in: march).dynamics
        #expect(dynamics.startedByMe == 1)
        #expect(dynamics.startedByOthers == 2)
        #expect(dynamics.theirReplies == ReplyTime(median: 10 * 60, samples: 1))
        #expect(dynamics.myReplies == nil)
    }

    @Test("Groups count who starts sessions but report no reply times")
    func groupsHaveStartersButNoReplyTimes() {
        let records = [message("alice", date(3, 3, 10, 0), chat: "g"), message("me", date(3, 3, 10, 5), chat: "g", me: true),
                       message("alice-again", date(3, 3, 10, 6), chat: "g"),
                       message("me-later", date(3, 4, 10, 0), chat: "g", me: true)]
        let dynamics = engine(records).report(for: .group("g"), in: march).dynamics
        #expect(dynamics.startedByOthers == 1)
        #expect(dynamics.startedByMe == 1)
        #expect(dynamics.myReplies == nil)
        #expect(dynamics.theirReplies == nil)
    }

    @Test("Streaks count consecutive calendar days across a month boundary and stop at the range")
    func streaksCrossMonthBoundaries() throws {
        let records = [message("jan-10", date(1, 10)), message("jan-11", date(1, 11)),
                       message("jan-30", date(1, 30, 23, 59)), message("jan-31", date(1, 31, 0, 0)),
                       message("jan-31-again", date(1, 31, 18)), message("feb-1", date(2, 1, 8)),
                       message("feb-2", date(2, 2, 21)), message("feb-4", date(2, 4))]
        let engine = engine(records)
        let winter = engine.report(in: DateRange(start: date(1, 1, 0), end: date(3, 1, 0))).dynamics
        #expect(winter.longestStreak == DayStreak(start: date(1, 30, 0), days: 4))
        let february = engine.report(in: DateRange(start: date(2, 1, 0), end: date(3, 1, 0))).dynamics
        #expect(february.longestStreak == DayStreak(start: date(2, 1, 0), days: 2))
        let empty = engine.report(in: march).dynamics
        #expect(empty.longestStreak == nil)
        #expect(empty.sessions == 0)
        #expect(empty.myReplies == nil)
    }
}
