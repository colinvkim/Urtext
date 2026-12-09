import Foundation

/// Statistics for one scope and date range. Every count covers actual messages unless named as an event.
public struct StatisticsReport: Sendable {
    public var total: Int
    public var sent: Int
    public var reactions: Int
    public var systemEvents: Int
    public var edits: Int
    public var directCount: Int
    /// For a person, their fraction of all included direct messages. For all messages, the direct fraction.
    public var directShare: Double?
    public var comparison: PeriodComparison
    public var firstAvailable: Date?
    public var latestAvailable: Date?
    /// One bucket per calendar day that overlaps the range, including empty days.
    public var dailyActivity: [DateBucket]
    public var monthlyActivity: [DateBucket]
    public var activity: [DateBucket]
    public var activityGranularity: ActivityGranularity
    /// Seven weekdays of 24 hours, starting at the calendar's first weekday.
    public var punchcard: [PunchcardCell]
    public var participants: [ParticipantStatistics]
    public var dynamics: ConversationDynamics
    public var highlights: [StatisticsHighlight]
    /// Monthly direct-message leaders, available in the overview scope only.
    public var topContactsByMonth: [MonthlyTopContact]
    public var emojiAnalysisEnabled: Bool
    public var emojis: [EmojiStatistics]
    /// Actual messages with readable, analyzed text, including messages that contain no emojis.
    public var emojiAnalyzedMessages: Int

    public var received: Int { total - sent }
    public var groupCount: Int { total - directCount }
    public var periodDays: Int { dailyActivity.count }
    public var activeDays: Int { dailyActivity.count { $0.count > 0 } }
    public var bothSentDays: Int { dailyActivity.count { $0.sent > 0 && $0.received > 0 } }
    /// The earliest day with the most messages.
    public var busiestDay: DateBucket? { Self.busiest(dailyActivity) }
    /// The earliest month with the most messages.
    public var mostActiveMonth: DateBucket? { Self.busiest(monthlyActivity) }
    /// Actual messages without emoji analysis. Reactions and other events are never included.
    public var emojiUnavailableMessages: Int { total - emojiAnalyzedMessages }

    /// Percentage points: 25 means a 25% increase. Nil without a comparison or with an empty previous period.
    public var percentChange: Double? {
        guard case .available(let previous, _) = comparison, previous > 0 else { return nil }
        return Double(total - previous) / Double(previous) * 100
    }

    static func busiest(_ buckets: [DateBucket]) -> DateBucket? {
        buckets.filter { $0.count > 0 }.max { lhs, rhs in
            lhs.count == rhs.count ? lhs.date > rhs.date : lhs.count < rhs.count
        }
    }
}

/// How the selected period compares with the one before it.
public enum PeriodComparison: Sendable, Hashable {
    /// Imported history covers the previous period.
    case available(previousTotal: Int, previousRange: DateRange)
    /// The selected dates continue past the import date, so a drop would be misleading.
    case extendsPastImport
    /// Imported history starts after the previous period begins.
    case notEnoughHistory
    /// The selection has no previous period, as with All time.
    case noPreviousPeriod
}

public enum ActivityGranularity: String, Sendable { case day, week, month }

public struct DateBucket: Identifiable, Sendable, Hashable {
    public var date: Date
    public var sent: Int
    public var received: Int
    public var count: Int { sent + received }
    public var id: Date { date }
    public init(date: Date, sent: Int = 0, received: Int = 0) {
        self.date = date; self.sent = sent; self.received = received
    }
}

/// Messages sent or received in one hour of one weekday, across the whole range.
public struct PunchcardCell: Identifiable, Sendable, Hashable {
    /// The `Calendar` weekday number, where 1 is Sunday.
    public var weekday: Int
    /// The hour of the day, 0 through 23.
    public var hour: Int
    public var count: Int
    public var id: Int { weekday * 24 + hour }
}

public struct ParticipantStatistics: Identifiable, Sendable {
    public var id: String
    public var name: String
    public var count: Int
    public var isMe: Bool
}

public struct PersonStatistics: Identifiable, Sendable {
    public var person: Person
    public var sent: Int
    public var received: Int
    public var activeDays: Int
    public var latestMessage: Date?
    public var total: Int { sent + received }
    public var id: String { person.id }
}

public struct GroupStatistics: Identifiable, Sendable {
    public var conversation: Conversation
    public var sent: Int
    public var received: Int
    public var activeDays: Int
    public var latestMessage: Date?
    public var total: Int { sent + received }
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
