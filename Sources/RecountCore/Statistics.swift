import Foundation

public enum StatisticsScope: Hashable, Sendable {
    case all
    case person(String)
    case group(String)
}

public enum DatePreset: String, CaseIterable, Identifiable, Sendable {
    case thisYear = "This year"
    case lastYear = "Last year"
    case past12Months = "Past 12 months"
    case allTime = "All time"
    case custom = "Custom"
    public var id: String { rawValue }

    /// Custom end dates include the selected calendar day. All stored ranges are half-open.
    public func resolve(now: Date = .now, availableDates: [Date] = [], customStart: Date? = nil,
                        customEnd: Date? = nil, calendar: Calendar = .current) -> DateRange {
        let today = calendar.startOfDay(for: now)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today)!
        let yearStart = calendar.dateInterval(of: .year, for: today)!.start
        switch self {
        case .thisYear:
            let previousStart = calendar.date(byAdding: .year, value: -1, to: yearStart)!
            // Compare the same calendar dates last year, including today's entire day.
            let previousEnd = calendar.date(byAdding: .year, value: -1, to: tomorrow)!
            return DateRange(start: yearStart, end: tomorrow, label: rawValue,
                             previousInterval: DateInterval(start: previousStart, end: previousEnd))
        case .lastYear:
            let start = calendar.date(byAdding: .year, value: -1, to: yearStart)!
            let previous = calendar.date(byAdding: .year, value: -1, to: start)!
            return DateRange(start: start, end: yearStart, label: rawValue,
                             previousInterval: DateInterval(start: previous, end: start))
        case .past12Months:
            let start = calendar.date(byAdding: .month, value: -12, to: tomorrow)!
            let previous = calendar.date(byAdding: .month, value: -12, to: start)!
            return DateRange(start: start, end: tomorrow, label: rawValue,
                             previousInterval: DateInterval(start: previous, end: start))
        case .allTime:
            let start = calendar.startOfDay(for: availableDates.min() ?? now)
            let latest = calendar.startOfDay(for: availableDates.max() ?? now)
            return DateRange(start: start, end: calendar.date(byAdding: .day, value: 1, to: latest)!, label: rawValue)
        case .custom:
            let first = calendar.startOfDay(for: customStart ?? yearStart)
            let last = calendar.startOfDay(for: customEnd ?? today)
            let start = min(first, last)
            let end = calendar.date(byAdding: .day, value: 1, to: max(first, last))!
            let days = calendar.dateComponents([.day], from: start, to: end).day ?? 1
            let previous = calendar.date(byAdding: .day, value: -days, to: start)!
            return DateRange(start: start, end: end, label: rawValue,
                             previousInterval: DateInterval(start: previous, end: start))
        }
    }
}

public struct DateRange: Sendable, Hashable {
    public var start: Date
    public var end: Date
    public var label: String
    public var previousInterval: DateInterval?
    public init(start: Date, end: Date, label: String = "Selected period", previousInterval: DateInterval? = nil) {
        self.start = start; self.end = max(start, end); self.label = label; self.previousInterval = previousInterval
    }
    public var previousRange: DateRange? {
        previousInterval.map { DateRange(start: $0.start, end: $0.end, label: "Previous period") }
    }
    public func contains(_ date: Date) -> Bool { date >= start && date < end }
}

public enum ActivityGranularity: String, Sendable { case day, week, month }

public struct DateBucket: Identifiable, Sendable, Hashable {
    public var date: Date
    public var count: Int
    public var sent: Int
    public var received: Int
    public var id: Date { date }
    public init(date: Date, count: Int = 0, sent: Int = 0, received: Int = 0) {
        self.date = date; self.count = count; self.sent = sent; self.received = received
    }
}

public struct PatternBucket: Identifiable, Sendable, Hashable {
    public var index: Int
    public var label: String
    public var count: Int
    public var id: Int { index }
}

public struct ParticipantStatistics: Identifiable, Sendable {
    public var id: String
    public var name: String
    public var count: Int
    public var isMe: Bool
}

public struct PersonStatistics: Identifiable, Sendable {
    public var person: Person
    public var total: Int
    public var sent: Int
    public var received: Int
    public var activeDays: Int
    public var latestMessage: Date?
    public var id: String { person.id }
}

public struct GroupStatistics: Identifiable, Sendable {
    public var conversation: Conversation
    public var total: Int
    public var sent: Int
    public var received: Int
    public var activeDays: Int
    public var latestMessage: Date?
    public var id: String { conversation.id }
}

public struct EmojiStatistics: Identifiable, Sendable, Hashable {
    public var emoji: String
    public var sent: Int
    public var received: Int
    public var total: Int { sent + received }
    public var id: String { emoji }
}

public struct MonthlyTopContact: Identifiable, Sendable {
    public var date: Date
    /// All contacts tied for the most direct messages; empty when the month has no direct messages.
    public var leaders: [PersonStatistics]
    public var id: Date { date }
}

/// Facts for local, deterministic highlight templates. Names follow the current contact labels.
public struct StatisticsHighlight: Identifiable, Sendable, Hashable {
    public enum Kind: String, Sendable { case busiestMonth, topPerson, topGroup, activeDays }
    public var kind: Kind
    public var date: Date?
    public var name: String?
    public var count: Int
    public var isTie: Bool
    public var targetID: String?
    public var id: Kind { kind }
}

public struct StatisticsReport: Sendable {
    public var total: Int
    public var sent: Int
    public var received: Int
    public var activeDays: Int
    public var periodDays: Int
    public var bothSentDays: Int
    public var reactions: Int
    public var systemEvents: Int
    public var edits: Int
    public var directCount: Int
    public var groupCount: Int
    /// For a person, their fraction of all included direct messages. For all messages, the direct fraction.
    public var directShare: Double?
    public var previousTotal: Int?
    /// The half-open comparison dates, available when the baseline is complete.
    public var previousRange: DateRange?
    /// Percentage points, e.g. 25 means a 25% increase. Nil when the baseline is zero or unavailable.
    public var percentChange: Double?
    public var comparisonNote: String?
    public var firstAvailable: Date?
    public var latestAvailable: Date?
    public var busiestDay: DateBucket?
    public var mostActiveMonth: DateBucket?
    public var dailyActivity: [DateBucket]
    public var monthlyActivity: [DateBucket]
    public var activity: [DateBucket]
    public var activityGranularity: ActivityGranularity
    public var hourlyActivity: [PatternBucket]
    public var weekdayActivity: [PatternBucket]
    public var participants: [ParticipantStatistics]
    public var highlights: [StatisticsHighlight]
    /// Monthly direct-message leaders, available in the overview scope only.
    public var topContactsByMonth: [MonthlyTopContact]
    public var emojiAnalysisEnabled: Bool
    public var emojis: [EmojiStatistics]
    /// Actual messages with readable, analyzed text, including messages that contain no emojis.
    public var emojiAnalyzedMessages: Int
    /// Actual messages without emoji analysis; reactions and other events are never included.
    public var emojiUnavailableMessages: Int
}

/// A pure, local statistics engine. Only canonical message records contribute to message totals.
public struct StatisticsEngine: Sendable {
    private let messages: [MessageRecord]
    private let peopleByID: [String: Person]
    private let conversationsByID: [String: Conversation]
    private let includedConversations: [Conversation]
    private let calendar: Calendar
    private let firstDatasetMessage: Date?
    private let importedThrough: Date
    private let emojiAnalysisEnabled: Bool

    public init(dataset: MessageDataset, excludedPersonIDs: Set<String> = [],
                excludedConversationIDs: Set<String> = [], calendar: Calendar = .current) {
        self.calendar = calendar
        self.emojiAnalysisEnabled = dataset.emojiAnalysisEnabled
        self.importedThrough = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: dataset.importedAt))!
        self.peopleByID = Dictionary(dataset.people.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let conversations = Dictionary(dataset.conversations.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        self.conversationsByID = conversations
        let included = conversations.values.filter { conversation in
            !excludedConversationIDs.contains(conversation.id) &&
            (conversation.isGroup || Set(conversation.participantIDs).isDisjoint(with: excludedPersonIDs))
        }
        self.includedConversations = Array(included)
        let includedIDs = Set(included.map(\.id))
        // A message can appear through multiple chat joins. Count its stable identifier once.
        var seen = Set<String>()
        let unique = dataset.messages.filter { seen.insert($0.id).inserted }
        self.firstDatasetMessage = unique.lazy.filter { $0.kind == .message }.map(\.date).min()
        self.messages = unique.filter { includedIDs.contains($0.conversationID) }.sorted {
            $0.date == $1.date ? $0.id < $1.id : $0.date < $1.date
        }
    }

    /// Uses the same canonical records, exclusions, scope, and dates as the statistics.
    public func searchableMessages(for scope: StatisticsScope, in range: DateRange) -> [MessageRecord] {
        scopedMessages(scope).filter { $0.kind == .message && range.contains($0.date) }
    }

    public func report(for scope: StatisticsScope = .all, in range: DateRange) -> StatisticsReport {
        let history = scopedMessages(scope)
        let selected = history.filter { range.contains($0.date) }
        let actual = selected.filter { $0.kind == .message }
        let available = history.filter { $0.kind == .message }
        let sent = actual.filter(\.isFromMe).count
        let daily = buckets(actual, range: range, component: .day)
        let monthly = buckets(actual, range: range, component: .month)
        let periodDays = dayCount(range)
        let granularity: ActivityGranularity = periodDays <= 90 ? .day : (periodDays <= 730 ? .week : .month)
        let activity: [DateBucket]
        switch granularity {
        case .day: activity = daily
        case .week: activity = buckets(actual, range: range, component: .weekOfYear)
        case .month: activity = monthly
        }
        let directCount = actual.filter { conversationsByID[$0.conversationID]?.isGroup == false }.count
        let allDirectCount = messages.filter {
            $0.kind == .message && range.contains($0.date) && conversationsByID[$0.conversationID]?.isGroup == false
        }.count
        let directShare: Double?
        switch scope {
        case .person: directShare = allDirectCount > 0 ? Double(actual.count) / Double(allDirectCount) : nil
        case .all: directShare = actual.isEmpty ? nil : Double(directCount) / Double(actual.count)
        case .group: directShare = nil
        }
        var previousTotal: Int?
        var percentChange: Double?
        var comparisonNote: String?
        if let previous = range.previousRange {
            if range.end > importedThrough {
                comparisonNote = "This period extends beyond the import date."
            } else if let earliest = firstDatasetMessage, calendar.startOfDay(for: earliest) <= previous.start {
                let count = available.filter { previous.contains($0.date) }.count
                previousTotal = count
                if count > 0 {
                    percentChange = (Double(actual.count) - Double(count)) / Double(count) * 100
                } else {
                    comparisonNote = "No messages in the previous period."
                }
            } else {
                comparisonNote = "Not enough earlier local history for a comparison."
            }
        } else {
            comparisonNote = "All available local history."
        }
        let hours = Dictionary(grouping: actual, by: { calendar.component(.hour, from: $0.date) })
        let weekdays = Dictionary(grouping: actual, by: { calendar.component(.weekday, from: $0.date) })
        let symbols = calendar.shortWeekdaySymbols
        let activeDays = daily.filter { $0.count > 0 }.count
        let extras = extraStatistics(scope: scope, messages: actual, monthly: monthly, activeDays: activeDays)
        return StatisticsReport(
            total: actual.count, sent: sent, received: actual.count - sent,
            activeDays: activeDays, periodDays: periodDays,
            bothSentDays: daily.filter { $0.sent > 0 && $0.received > 0 }.count,
            reactions: selected.filter { $0.kind == .reaction }.count,
            systemEvents: selected.filter { $0.kind == .system }.count,
            edits: selected.filter { $0.kind == .edit }.count,
            directCount: directCount, groupCount: actual.count - directCount,
            directShare: directShare, previousTotal: previousTotal,
            previousRange: previousTotal == nil ? nil : range.previousRange, percentChange: percentChange,
            comparisonNote: comparisonNote, firstAvailable: available.first?.date, latestAvailable: available.last?.date,
            busiestDay: busiest(daily), mostActiveMonth: busiest(monthly), dailyActivity: daily,
            monthlyActivity: monthly, activity: activity, activityGranularity: granularity,
            hourlyActivity: (0..<24).map { PatternBucket(index: $0, label: String(format: "%02d:00", $0), count: hours[$0]?.count ?? 0) },
            weekdayActivity: (0..<7).map { offset in
                let day = (calendar.firstWeekday - 1 + offset) % 7 + 1
                return PatternBucket(index: day, label: symbols[day - 1], count: weekdays[day]?.count ?? 0)
            },
            participants: participantStatistics(scope: scope, messages: actual),
            highlights: extras.highlights, topContactsByMonth: extras.monthlyLeaders,
            emojiAnalysisEnabled: emojiAnalysisEnabled, emojis: extras.emojis,
            emojiAnalyzedMessages: extras.analyzedMessages, emojiUnavailableMessages: actual.count - extras.analyzedMessages
        )
    }

    public func people(in range: DateRange) -> [PersonStatistics] {
        personStatistics(messages: messages.filter { $0.kind == .message && range.contains($0.date) })
    }

    private func personStatistics(messages: [MessageRecord]) -> [PersonStatistics] {
        let grouped = Dictionary(grouping: messages, by: \.conversationID)
        var personMessages: [String: [MessageRecord]] = [:]
        for conversation in includedConversations where !conversation.isGroup {
            // Malformed direct conversations must not multiply a message across people.
            guard conversation.participantIDs.count == 1, let personID = conversation.participantIDs.first else { continue }
            personMessages[personID, default: []].append(contentsOf: grouped[conversation.id] ?? [])
        }
        return personMessages.compactMap { id, records in
            guard let person = peopleByID[id], !records.isEmpty else { return nil }
            let sent = records.filter(\.isFromMe).count
            return PersonStatistics(person: person, total: records.count, sent: sent, received: records.count - sent,
                                    activeDays: Set(records.map { calendar.startOfDay(for: $0.date) }).count,
                                    latestMessage: records.map(\.date).max())
        }.sorted {
            if $0.total != $1.total { return $0.total > $1.total }
            let names = $0.person.name.localizedStandardCompare($1.person.name)
            return names == .orderedSame ? $0.id < $1.id : names == .orderedAscending
        }
    }

    public func groups(in range: DateRange) -> [GroupStatistics] {
        groupStatistics(messages: messages.filter { $0.kind == .message && range.contains($0.date) })
    }

    private func groupStatistics(messages: [MessageRecord]) -> [GroupStatistics] {
        let grouped = Dictionary(grouping: messages, by: \.conversationID)
        return includedConversations.filter(\.isGroup).compactMap { conversation in
            let records = grouped[conversation.id] ?? []
            guard !records.isEmpty else { return nil }
            let sent = records.filter(\.isFromMe).count
            return GroupStatistics(conversation: conversation, total: records.count, sent: sent, received: records.count - sent,
                                   activeDays: Set(records.map { calendar.startOfDay(for: $0.date) }).count,
                                   latestMessage: records.map(\.date).max())
        }.sorted {
            if $0.total != $1.total { return $0.total > $1.total }
            let names = $0.conversation.name.localizedStandardCompare($1.conversation.name)
            return names == .orderedSame ? $0.id < $1.id : names == .orderedAscending
        }
    }

    private struct ContactMonthCounts {
        var sent = 0
        var received = 0
        var activeDays = 0
        var lastDay: Date?
        var latestMessage: Date?
        var total: Int { sent + received }

        mutating func include(_ message: MessageRecord, day: Date) {
            if message.isFromMe { sent += 1 } else { received += 1 }
            // Engine records are chronological, so counting day changes avoids retaining a set of dates.
            if lastDay != day { activeDays += 1; lastDay = day }
            latestMessage = message.date
        }
    }

    private struct ExtraStatistics {
        var emojis: [EmojiStatistics]
        var analyzedMessages: Int
        var monthlyLeaders: [MonthlyTopContact]
        var highlights: [StatisticsHighlight]
    }

    /// Retains counters per emoji/contact/month, never another copy of the selected message history.
    private func extraStatistics(scope: StatisticsScope, messages: [MessageRecord], monthly: [DateBucket],
                                 activeDays: Int) -> ExtraStatistics {
        var emojiCounts: [String: EmojiStatistics] = [:]
        var analyzedMessages = 0
        var personCounts: [String: Int] = [:]
        var groupCounts: [String: Int] = [:]
        var contactMonths: [Date: [String: ContactMonthCounts]] = [:]
        var dayInterval: DateInterval?
        var monthInterval: DateInterval?
        for message in messages {
            if emojiAnalysisEnabled, let counts = message.emojiCounts {
                analyzedMessages += 1
                for (emoji, count) in counts where count > 0 && !emoji.isEmpty {
                    if message.isFromMe {
                        emojiCounts[emoji, default: EmojiStatistics(emoji: emoji, sent: 0, received: 0)].sent += count
                    } else {
                        emojiCounts[emoji, default: EmojiStatistics(emoji: emoji, sent: 0, received: 0)].received += count
                    }
                }
            }
            guard scope == .all, let conversation = conversationsByID[message.conversationID] else { continue }
            if conversation.isGroup {
                groupCounts[conversation.id, default: 0] += 1
            } else {
                guard conversation.participantIDs.count == 1, let personID = conversation.participantIDs.first,
                      peopleByID[personID] != nil else { continue }
                personCounts[personID, default: 0] += 1
                if dayInterval == nil || message.date >= dayInterval!.end {
                    dayInterval = calendar.dateInterval(of: .day, for: message.date)!
                }
                if monthInterval == nil || message.date >= monthInterval!.end {
                    monthInterval = calendar.dateInterval(of: .month, for: message.date)!
                }
                contactMonths[monthInterval!.start, default: [:]][personID, default: ContactMonthCounts()]
                    .include(message, day: dayInterval!.start)
            }
        }
        let monthlyLeaders: [MonthlyTopContact] = scope == .all ? monthly.map { month in
            let counts = contactMonths[month.date] ?? [:]
            let maximum = counts.values.lazy.map(\.total).max()
            let leaders = counts.compactMap { id, counts -> PersonStatistics? in
                guard counts.total == maximum, let person = peopleByID[id] else { return nil }
                return PersonStatistics(person: person, total: counts.total, sent: counts.sent, received: counts.received,
                                        activeDays: counts.activeDays, latestMessage: counts.latestMessage)
            }.sorted {
                let names = $0.person.name.localizedStandardCompare($1.person.name)
                return names == .orderedSame ? $0.id < $1.id : names == .orderedAscending
            }
            return MonthlyTopContact(date: month.date, leaders: leaders)
        } : []
        let emojis = emojiCounts.values.sorted {
            $0.total == $1.total ? $0.emoji < $1.emoji : $0.total > $1.total
        }
        let facts = highlights(monthly: monthly, activeDays: activeDays,
                               personCounts: personCounts, groupCounts: groupCounts)
        return ExtraStatistics(
            emojis: emojis,
            analyzedMessages: analyzedMessages, monthlyLeaders: monthlyLeaders,
            highlights: facts
        )
    }

    private func highlights(monthly: [DateBucket], activeDays: Int, personCounts: [String: Int],
                            groupCounts: [String: Int]) -> [StatisticsHighlight] {
        guard activeDays > 0 else { return [] }
        var result: [StatisticsHighlight] = []
        if let month = busiest(monthly) {
            result.append(StatisticsHighlight(kind: .busiestMonth, date: month.date, name: nil, count: month.count,
                                              isTie: monthly.filter { $0.count == month.count }.count > 1, targetID: nil))
        }
        if let topPerson = uniqueLeader(in: personCounts), let person = peopleByID[topPerson.id] {
            result.append(StatisticsHighlight(kind: .topPerson, date: nil, name: person.name,
                                              count: topPerson.count, isTie: false, targetID: person.id))
        }
        if let topGroup = uniqueLeader(in: groupCounts), let group = conversationsByID[topGroup.id] {
            result.append(StatisticsHighlight(kind: .topGroup, date: nil, name: group.name,
                                              count: topGroup.count, isTie: false, targetID: group.id))
        }
        if activeDays > 0 {
            result.append(StatisticsHighlight(kind: .activeDays, date: nil, name: nil, count: activeDays,
                                              isTie: false, targetID: nil))
        }
        return result
    }

    private func uniqueLeader(in counts: [String: Int]) -> (id: String, count: Int)? {
        guard let top = counts.max(by: { $0.value < $1.value }),
              !counts.contains(where: { $0.key != top.key && $0.value == top.value }) else { return nil }
        return (top.key, top.value)
    }

    private func scopedMessages(_ scope: StatisticsScope) -> [MessageRecord] {
        switch scope {
        case .all: return messages
        case .person(let id):
            let ids = Set(includedConversations.filter { !$0.isGroup && $0.participantIDs == [id] }.map(\.id))
            return messages.filter { ids.contains($0.conversationID) }
        case .group(let id):
            guard conversationsByID[id]?.isGroup == true else { return [] }
            return messages.filter { $0.conversationID == id }
        }
    }

    private func dayCount(_ range: DateRange) -> Int {
        guard range.end > range.start else { return 0 }
        let start = calendar.startOfDay(for: range.start)
        let end = calendar.startOfDay(for: range.end)
        return (calendar.dateComponents([.day], from: start, to: end).day ?? 0) + (range.end > end ? 1 : 0)
    }

    private func buckets(_ records: [MessageRecord], range: DateRange, component: Calendar.Component) -> [DateBucket] {
        guard range.start < range.end else { return [] }
        func beginning(_ date: Date) -> Date { calendar.dateInterval(of: component, for: date)!.start }
        let grouped = Dictionary(grouping: records, by: { beginning($0.date) })
        var result: [DateBucket] = []
        var date = beginning(range.start)
        while date < range.end {
            let records = grouped[date] ?? []
            let sent = records.filter(\.isFromMe).count
            result.append(DateBucket(date: date, count: records.count, sent: sent, received: records.count - sent))
            guard let next = calendar.date(byAdding: component, value: 1, to: date), next > date else { break }
            date = next
        }
        return result
    }

    private func busiest(_ buckets: [DateBucket]) -> DateBucket? {
        buckets.filter { $0.count > 0 }.max { lhs, rhs in
            lhs.count == rhs.count ? lhs.date > rhs.date : lhs.count < rhs.count
        }
    }

    private func participantStatistics(scope: StatisticsScope, messages: [MessageRecord]) -> [ParticipantStatistics] {
        guard case .group(let id) = scope, let conversation = conversationsByID[id] else { return [] }
        let me = "__recount_me__"
        let unknown = "__recount_unknown__"
        let grouped = Dictionary(grouping: messages, by: { $0.isFromMe ? me : ($0.senderID ?? unknown) })
        let ids = Set(conversation.participantIDs).union(grouped.keys).union([me])
        return ids.map { id in
            ParticipantStatistics(id: id, name: id == me ? "You" : (peopleByID[id]?.name ?? "Unknown participant"),
                                  count: grouped[id]?.count ?? 0, isMe: id == me)
        }.sorted { $0.count == $1.count ? $0.name < $1.name : $0.count > $1.count }
    }
}
