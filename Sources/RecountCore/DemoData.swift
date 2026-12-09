import Foundation

/// Invented, deterministic metadata for exploring Recount without accessing Messages or Contacts.
public enum DemoData {
    public static func make(now: Date = .now, calendar: Calendar = .current) -> MessageDataset {
        let names = ["Maya Chen", "Alex Morgan", "Sam Rivera", "Jamie Park", "Priya Shah", "Oliver Brooks",
                     "Sophie Nguyen", "Noah Kim", "Emma Wilson", "Leo Martinez", "Zoe Cooper", "Avery Taylor"]
        let people = names.enumerated().map { index, name in
            Person(id: "demo-person-\(index)", addresses: ["\(name.lowercased().replacingOccurrences(of: " ", with: "."))@example.com"], displayName: name)
        }
        let direct = people.map { Conversation(id: "direct-\($0.id)", participantIDs: [$0.id], isGroup: false) }
        let groupDefinitions: [(String, [Int])] = [
            ("The Sunday Club", [0, 1, 2, 4, 8]),
            ("Family", [3, 5, 9]),
            ("Weekend Wanderers", [0, 2, 6, 10]),
            ("Dinner plans", [1, 4, 7, 11]),
            ("Book Club", [3, 6, 8, 10, 11])
        ]
        let groups = groupDefinitions.enumerated().map { index, definition in
            Conversation(id: "demo-group-\(index)", title: definition.0, participantIDs: definition.1.map { people[$0].id }, isGroup: true)
        }
        let yearStart = calendar.dateInterval(of: .year, for: now)!.start
        let start = calendar.date(byAdding: .year, value: -2, to: yearStart)!
        let end = calendar.startOfDay(for: now)
        var random = Generator(seed: 0x5245434f554e54)
        var records: [MessageRecord] = []
        records.reserveCapacity(100_000)
        var sequence = 0
        let hours = [8, 9, 9, 10, 11, 12, 12, 13, 14, 16, 17, 17, 18, 18, 19, 19, 19, 20, 20, 20, 21, 21, 22, 23]
        // Share immutable samples across records rather than allocating a dictionary per bubble.
        let laughingEmojiCounts = (1...3).map { ["😂": $0] }
        let otherEmojiCounts = [["❤️": 1], ["🙌": 1, "🎉": 1], ["👍🏽": 1], ["👩🏽‍💻": 1]]
        let distinctHours = Set(hours)
        var hourStarts: [Int: Date] = [:]
        let myTapbacks: [Tapback] = [.loved, .loved, .loved, .loved, .liked, .liked, .liked, .laughed, .laughed,
                                     .emphasized, .emoji("🔥"), .questioned]
        let theirTapbacks: [Tapback] = [.laughed, .laughed, .laughed, .loved, .loved, .loved, .liked, .liked,
                                        .emphasized, .emoji("🥹"), .emoji("🙏"), .disliked]
        func append(day: Date, conversation: Conversation, count: Int, fromMeRate: Int) {
            for _ in 0..<count {
                let hour = hours[random.next(hours.count)]
                let minute = random.next(60)
                let second = random.next(60)
                let date = hourStarts[hour].map { $0.addingTimeInterval(Double(minute * 60 + second)) }
                    ?? calendar.date(bySettingHour: hour, minute: minute, second: second, of: day)
                guard let date, date <= now else { continue }
                let fromMe = random.next(100) < fromMeRate
                let sender = fromMe ? nil : conversation.participantIDs[random.next(conversation.participantIDs.count)]
                sequence += 1
                // Use the existing sequence so emoji samples do not alter the message history.
                let emojiCounts: [String: Int] = switch sequence % 13 {
                case 0, 1: laughingEmojiCounts[sequence % 3]
                case 2...5: otherEmojiCounts[sequence % 13 - 2]
                default: [:]
                }
                let id = "demo-\(sequence)"
                records.append(MessageRecord(id: id, date: date, conversationID: conversation.id,
                                             senderID: sender, isFromMe: fromMe, emojiCounts: emojiCounts))
                let event = random.next(120)
                if event < 8 {
                    // Someone else reacts a few minutes later: me to their message, or anyone to mine.
                    // In a group, others react to each other too. Now and then a reaction is taken back.
                    let others = conversation.participantIDs.filter { $0 != sender }
                    let reactor = fromMe || (conversation.isGroup && sequence % 2 == 1 && !others.isEmpty)
                        ? others[sequence % others.count] : nil
                    // Halve the sequence first: in a group, its parity already picked who reacts.
                    let tapback = reactor == nil ? myTapbacks[sequence / 2 % myTapbacks.count]
                        : theirTapbacks[sequence / 2 % theirTapbacks.count]
                    let reacted = min(date.addingTimeInterval(Double(60 + sequence % 900)), now)
                    sequence += 1
                    records.append(MessageRecord(id: "demo-\(sequence)", date: reacted, conversationID: conversation.id,
                                                 senderID: reactor, isFromMe: reactor == nil, kind: .reaction,
                                                 reaction: Reaction(tapback: tapback, targetID: id)))
                    if sequence % 11 == 0 {
                        sequence += 1
                        records.append(MessageRecord(id: "demo-\(sequence)", date: min(reacted.addingTimeInterval(20), now),
                                                     conversationID: conversation.id, senderID: reactor, isFromMe: reactor == nil,
                                                     kind: .reaction, reaction: Reaction(tapback: tapback, isRemoval: true, targetID: id)))
                    }
                } else if event == 8 {
                    sequence += 1
                    records.append(MessageRecord(id: "demo-\(sequence)", date: date, conversationID: conversation.id,
                                                 senderID: sender, isFromMe: fromMe, kind: .edit))
                }
            }
        }
        let volumes = [29, 24, 19, 16, 13, 11, 9, 7, 6, 5, 4, 3]
        var day = start
        var dayIndex = 0
        while day <= end {
            if Task.isCancelled { return .empty }
            let components = calendar.dateComponents([.year, .month, .day, .weekday], from: day)
            let month = components.month ?? 1
            let weekday = components.weekday ?? 1
            let weekend = weekday == 1 || weekday == 7
            let yearOffset = calendar.dateComponents([.year], from: start, to: day).year ?? 0
            // Occasional quiet days and varying conversational rhythms keep the sample natural.
            let quiet = random.next(100) < 5 && dayIndex > 0
            if !quiet {
                hourStarts.removeAll(keepingCapacity: true)
                for hour in distinctHours {
                    guard let hourStart = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day),
                          calendar.component(.hour, from: hourStart) == hour,
                          let interval = calendar.dateInterval(of: .hour, for: hourStart),
                          interval.start == hourStart, interval.duration == 3_600 else { continue }
                    // Minute/second offsets match Calendar within a normal hour. Unusual
                    // clock transitions keep the original Calendar matching behavior.
                    hourStarts[hour] = hourStart
                }
                for (index, conversation) in direct.enumerated() {
                    let chance = max(17, 84 - index * 5)
                    guard dayIndex == 0 || random.next(100) < chance else { continue }
                    let seasonal = 0.82 + 0.28 * sin(Double(month + index * 2) / 12 * .pi * 2)
                    let trend = 0.86 + Double(yearOffset) * 0.10
                    let base = Double(volumes[index]) * seasonal * trend
                    var count = max(1, Int(base * Double(45 + random.next(115)) / 100))
                    if month == 7 && components.day == 14 && index < 3 { count *= 3 }
                    if dayIndex % 43 == index { count += 35 + random.next(40) }
                    append(day: day, conversation: conversation, count: count, fromMeRate: 43 + index % 4 * 3)
                }
                for (index, conversation) in groups.enumerated() {
                    let chance = [71, 79, 47, 34, 24][index] + (weekend ? 12 : 0)
                    guard random.next(100) < chance else { continue }
                    var count = [19, 15, 14, 11, 9][index] + random.next(18)
                    if weekend { count = Int(Double(count) * 1.25) }
                    if dayIndex % 67 == index { count *= 3 }
                    append(day: day, conversation: conversation, count: count, fromMeRate: 22 + index * 3)
                    if random.next(180) == 0 {
                        sequence += 1
                        records.append(MessageRecord(id: "demo-\(sequence)", date: day, conversationID: conversation.id,
                                                     senderID: nil, isFromMe: false, kind: .system))
                    }
                }
            }
            day = calendar.date(byAdding: .day, value: 1, to: day)!
            dayIndex += 1
        }
        // Maya and Alex go back two more years, when you started more of the conversations.
        hourStarts.removeAll()
        var earlier = calendar.date(byAdding: .year, value: -2, to: start)!
        while earlier < start {
            if Task.isCancelled { return .empty }
            for (index, conversation) in direct.prefix(2).enumerated() where random.next(100) < 70 {
                append(day: earlier, conversation: conversation, count: [6, 4][index] + random.next(8), fromMeRate: 62)
            }
            earlier = calendar.date(byAdding: .day, value: 1, to: earlier)!
        }
        // Leo stopped writing about four months ago.
        let stopped = calendar.date(byAdding: .month, value: -4, to: end)!
        records.removeAll { $0.conversationID == direct[9].id && $0.date >= stopped }
        // Maya texts from her phone on weekends, so Messages has her under two handles.
        let mayaPhone = Person(id: "demo-phone-0", addresses: [Self.mayaPhone], displayName: people[0].displayName)
        let mayaPhoneChat = Conversation(id: "direct-\(mayaPhone.id)", participantIDs: [mayaPhone.id], isGroup: false)
        for index in records.indices where records[index].conversationID == direct[0].id && calendar.isDateInWeekend(records[index].date) {
            records[index].conversationID = mayaPhoneChat.id
            if !records[index].isFromMe { records[index].senderID = mayaPhone.id }
        }
        return MessageDataset(messages: records.sorted { $0.date == $1.date ? $0.id < $1.id : $0.date < $1.date },
                              people: people + [mayaPhone], conversations: direct + [mayaPhoneChat] + groups, importedAt: now,
                              emojiAnalysisEnabled: true)
    }

    private static let mayaPhone = "+1 (555) 010-0123"

    /// The invented contact card behind each sample address that shares one, as Contacts would report it.
    /// Sample mode combines Maya's email and phone through it.
    public static let contactCards = ["maya.chen@example.com": "demo-card-maya", mayaPhone: "demo-card-maya"]

    private struct Generator {
        var state: UInt64
        init(seed: UInt64) { state = seed }
        mutating func next(_ upperBound: Int) -> Int {
            state &+= 0x9e3779b97f4a7c15
            var value = state
            value = (value ^ (value >> 30)) &* 0xbf58476d1ce4e5b9
            value = (value ^ (value >> 27)) &* 0x94d049bb133111eb
            value ^= value >> 31
            return Int(value % UInt64(upperBound))
        }
    }
}
