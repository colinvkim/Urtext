import Foundation
import Testing
@testable import RecountCore

@Suite("Combining a person's addresses")
struct CombinedPeopleTests {
    private let phone = "address:+14155550101"
    private let email = "address:sam@example.com"
    private let bob = "address:bob@example.com"
    private let missing = "address:gone@example.com"

    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return value
    }
    private var march: DateRange { DateRange(start: date(1, 0), end: date(31, 0)) }
    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2025, month: 3, day: day, hour: hour, minute: minute))!
    }

    /// Sam texts from a phone and an email. Sam's first message arrives by email and the reply goes to the phone.
    private var data: MessageDataset {
        func message(_ id: String, _ minute: Int, in chat: String, from sender: String?) -> MessageRecord {
            MessageRecord(id: id, date: date(3, 10, minute), conversationID: chat, senderID: sender, isFromMe: sender == nil)
        }
        return MessageDataset(messages: [
            message("sam-by-email", 0, in: "direct:\(email)", from: email),
            message("me-by-phone", 5, in: "direct:\(phone)", from: nil),
            message("sam-by-phone", 20, in: "direct:\(phone)", from: phone),
            message("bob", 30, in: "direct:\(bob)", from: bob),
            message("group-phone", 40, in: "group:friends", from: phone),
            message("group-email", 41, in: "group:friends", from: email),
            message("group-bob", 42, in: "group:friends", from: bob),
            message("group-me", 43, in: "group:friends", from: nil)
        ], people: [
            Person(id: phone, addresses: ["+1 (415) 555-0101"]),
            Person(id: bob, addresses: ["bob@example.com"]),
            Person(id: email, addresses: ["sam@example.com"])
        ], conversations: [
            Conversation(id: "direct:\(phone)", participantIDs: [phone], isGroup: false),
            Conversation(id: "direct:\(bob)", participantIDs: [bob], isGroup: false),
            Conversation(id: "direct:\(email)", participantIDs: [email], isGroup: false),
            Conversation(id: "group:friends", title: "Friends", participantIDs: [phone, bob, email], isGroup: true)
        ])
    }

    private func engine(_ data: MessageDataset) -> StatisticsEngine { StatisticsEngine(dataset: data, calendar: calendar) }

    @Test("Combining moves both direct chats into one without changing any total")
    func combiningKeepsTotals() throws {
        let combined = data.combiningPeople([[phone, email]])
        let before = engine(data).report(in: march)
        let after = engine(combined).report(in: march)
        #expect(after.total == before.total)
        #expect(after.sent == before.sent)
        #expect(after.directCount == before.directCount)
        #expect(Set(combined.messages.map(\.id)) == Set(data.messages.map(\.id)))

        #expect(combined.people.map(\.id) == [phone, bob])
        #expect(combined.people.first?.addresses == ["+1 (415) 555-0101", "sam@example.com"])
        let direct = combined.conversations.filter { !$0.isGroup && $0.participantIDs == [phone] }
        #expect(direct.map(\.id) == ["direct:\(phone)"])
        #expect(combined.messages.filter { $0.conversationID == "direct:\(phone)" }.map(\.id)
                == ["sam-by-email", "me-by-phone", "sam-by-phone"])

        let people = engine(combined).people(in: march)
        #expect(people.map(\.id) == [phone, bob])
        #expect(people.first?.total == 3)
        #expect(engine(combined).report(for: .person(phone), in: march).total == 3)
    }

    @Test("Replies count across the combined chat")
    func repliesSpanTheCombinedChat() throws {
        let separate = engine(data).report(for: .person(phone), in: march).dynamics
        #expect(separate.myReplies == nil)

        let combined = engine(data.combiningPeople([[phone, email]])).report(for: .person(phone), in: march).dynamics
        #expect(combined.myReplies == ReplyTime(median: 5 * 60, samples: 1))
        #expect(combined.theirReplies == ReplyTime(median: 15 * 60, samples: 1))
        #expect(combined.startedByOthers == 1)
    }

    @Test("A group lists the combined person once, with all of their messages")
    func groupParticipantsAreDeduplicated() throws {
        let combined = data.combiningPeople([[phone, email]])
        let group = try #require(combined.conversations.first { $0.id == "group:friends" })
        #expect(group.participantIDs == [phone, bob])

        let participants = engine(combined).report(for: .group("group:friends"), in: march).participants
        #expect(participants.first { $0.id == phone }?.count == 2)
        #expect(participants.first { $0.id == bob }?.count == 1)
        #expect(!participants.contains { $0.id == email })
    }

    @Test("The result is the same in any order, and groups that share a member combine")
    func combiningIsDeterministic() {
        let reference = data.combiningPeople([[phone, email]])
        for groups: [Set<String>] in [[[email, phone]], [[phone], [email, phone, missing]], [[email, phone], [phone, email]]] {
            let other = data.combiningPeople(groups)
            #expect(other.people == reference.people)
            #expect(other.conversations == reference.conversations)
            #expect(other.messages == reference.messages)
        }

        let chained = data.combiningPeople([[email, bob], [phone, email]])
        #expect(chained.messages == data.combiningPeople([[phone, email], [bob, email]]).messages)
        #expect(chained.people.map(\.id) == [phone])
        #expect(chained.people.first?.addresses == ["+1 (415) 555-0101", "bob@example.com", "sam@example.com"])
    }

    @Test("IDs missing from the data are ignored")
    func missingMembersAreIgnored() {
        #expect(data.combinedPersonIDs([[phone, missing], [missing]]).isEmpty)
        let unchanged = data.combiningPeople([[phone, missing]])
        #expect(unchanged.people == data.people)
        #expect(unchanged.conversations == data.conversations)
        #expect(unchanged.messages == data.messages)

        #expect(data.combinedPersonIDs([[phone, email, missing]]) == [phone: phone, email: phone])
        #expect(data.combiningPeople([[phone, email, missing]]).people.map(\.id) == [phone, bob])
    }
}
