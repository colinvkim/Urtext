import Foundation

/// Statistics for one scope and date range. Every count covers actual messages.
public struct StatisticsReport: Sendable {
    public var total: Int
    public var sent: Int
    public var directCount: Int
    /// Person scope only: their fraction of all included direct messages.
    public var directShare: Double?
    public var comparison: PeriodComparison
    /// Rankings from the same messages as the overview. Empty on detail reports.
    public var people: [PersonStatistics]
    public var groups: [GroupStatistics]
    /// People whose direct messages rose or fell most. Overview only, and only with an available comparison.
    public var movers: Movers?
    /// One bucket per calendar day that overlaps the range, including empty days.
    public var dailyActivity: [DateBucket]
    public var activity: [DateBucket]
    public var activityGranularity: ActivityGranularity
    /// Seven weekdays of 24 hours, starting at the calendar's first weekday.
    public var punchcard: [PunchcardCell]
    public var participants: [ParticipantStatistics]
    public var dynamics: ConversationDynamics
    public var highlights: [StatisticsHighlight]
    /// Monthly direct-message leaders, available in the overview scope only.
    public var topContactsByMonth: [MonthlyTopContact]
    public var emojis: [EmojiStatistics]
    /// Actual messages with readable, analyzed text, including messages that contain no emojis.
    public var emojiAnalyzedMessages: Int
    public var reactionSummary: ReactionSummary
    public var attachments: AttachmentSummary
    /// A person's whole history, whatever the range. Person scope only, and nil without direct messages.
    public var history: PersonHistory?
    /// The scope's latest message, whatever the range. Nil without any.
    public var lastMessage: Date?
    /// People who went quiet, as of the import and whatever the range. Overview only.
    public var drifted: [DriftedPerson]

    public var received: Int { total - sent }
    public var periodDays: Int { dailyActivity.count }
    public var activeDays: Int { dailyActivity.count { $0.count > 0 } }
    public var bothSentDays: Int { dailyActivity.count { $0.sent > 0 && $0.received > 0 } }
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

/// The people whose direct-message totals changed most against the previous period.
public struct Movers: Sendable, Hashable {
    /// Changes smaller than this, up or down, are left out.
    public static let minimumChange = 10
    /// The most people listed in each direction.
    public static let limit = 3

    /// Biggest rise first. Equal changes sort by person ID.
    public var rising: [Mover]
    /// Biggest drop first. Equal changes sort by person ID.
    public var falling: [Mover]
}

public struct Mover: Identifiable, Sendable, Hashable {
    public var personID: String
    public var current: Int
    public var previous: Int
    public var change: Int { current - previous }
    public var id: String { personID }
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

/// One sender in a group. `id` is a person ID, or a placeholder for me or for an unknown sender.
public struct ParticipantStatistics: Identifiable, Sendable {
    public var id: String
    public var count: Int
    public var isMe: Bool
}

public struct PersonStatistics: Identifiable, Sendable {
    public var person: Person
    public var sent: Int
    public var received: Int
    public var latestMessage: Date?
    public var total: Int { sent + received }
    public var id: String { person.id }
}

public struct GroupStatistics: Identifiable, Sendable {
    public var conversation: Conversation
    public var sent: Int
    public var received: Int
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

    public func count(for source: EmojiSource) -> Int {
        switch source { case .all: total; case .sent: sent }
    }
}

/// Whose emoji to count: everyone's, or only mine.
public enum EmojiSource: Sendable {
    case all, sent
}

extension StatisticsReport {
    /// The emoji used by a source, most used first.
    public func emojis(for source: EmojiSource) -> [EmojiStatistics] {
        switch source {
        case .all: emojis
        case .sent: emojis.filter { $0.sent > 0 }
            .sorted { $0.sent == $1.sent ? $0.emoji < $1.emoji : $0.sent > $1.sent }
        }
    }
}

/// Reactions dated inside the range that still stand. A reaction removed later never counts.
public struct ReactionSummary: Sendable {
    /// The tapbacks I used, most used first.
    public var mine: [TapbackCount]
    /// The tapbacks everyone else used, most used first.
    public var theirs: [TapbackCount]
    /// Overview only: people who reacted to my messages in any conversation, most first.
    /// Only people with direct messages in the statistics appear.
    public var reactingToMe: [PersonCount]
    /// Overview only: people whose messages I reacted to in any conversation, most first.
    /// Only people with direct messages in the statistics appear.
    public var reactedToByMe: [PersonCount]
    /// Group only: everyone who reacted in the group, me included, most first.
    public var reactors: [ParticipantStatistics]

    public var isEmpty: Bool { mine.isEmpty && theirs.isEmpty }
}

public struct AttachmentSummary: Sendable {
    /// The kinds with at least one attachment, most first.
    public var counts: [AttachmentCount]
    /// Overview only: people who sent photos in any conversation, most first.
    /// Only people with direct messages in the statistics appear.
    public var photoSenders: [PersonCount]
    /// Overview only: the same for voice messages.
    public var voiceMessageSenders: [PersonCount]
}

public struct AttachmentCount: Identifiable, Sendable, Hashable {
    public var kind: AttachmentKind
    public var sent: Int
    public var received: Int
    public var total: Int { sent + received }
    public var id: AttachmentKind { kind }
}

public struct TapbackCount: Identifiable, Sendable, Hashable {
    public var tapback: Tapback
    public var count: Int
    public var id: Tapback { tapback }
}

public struct PersonCount: Identifiable, Sendable, Hashable {
    public var personID: String
    public var count: Int
    public var id: String { personID }
}

/// Every direct message with one person, whatever dates are selected.
public struct PersonHistory: Sendable, Hashable {
    public var firstMessage: Date
    /// One bucket per calendar month from the first message through the import, empty months included.
    public var months: [DateBucket]
    /// Calendar years in which each side replied at least `YearTrend.minimumReplies` times, oldest first.
    public var years: [YearTrend]
}

/// Who started conversations in one calendar year, and how fast each side replied. These are the
/// same numbers `ConversationDynamics` gives for that year's dates.
public struct YearTrend: Identifiable, Sendable, Hashable {
    /// A year appears only when each side replied at least this many times in it.
    public static let minimumReplies = 10

    /// The start of the year.
    public var year: Date
    public var startedByMe: Int
    public var startedByThem: Int
    public var myReplies: ReplyTime
    public var theirReplies: ReplyTime
    public var id: Date { year }
    /// The fraction of conversations I started.
    public var startShare: Double { Double(startedByMe) / Double(max(startedByMe + startedByThem, 1)) }
}

/// Someone you used to text often who has gone quiet. Their direct messages in the last
/// `recentDays` before the import fell below a tenth of their pace in the `earlierMonths` before that.
public struct DriftedPerson: Identifiable, Sendable, Hashable {
    /// The recent window ends with the day of the import.
    public static let recentDays = 90
    /// The earlier window ends where the recent window starts.
    public static let earlierMonths = 12
    /// The fewest direct messages in the earlier window that count as texting often.
    public static let minimumEarlierMessages = 200
    /// The recent count must fall below the earlier window's pace for `recentDays`, divided by this.
    public static let paceDivisor = 10
    /// The most people listed.
    public static let limit = 5

    public var personID: String
    /// Direct messages in the earlier window.
    public var earlierCount: Int
    /// Direct messages in the recent window.
    public var recentCount: Int
    /// The latest direct message before the end of the import day.
    public var lastMessage: Date
    public var id: String { personID }
    public var earlierMonthlyAverage: Double { Double(earlierCount) / Double(Self.earlierMonths) }
}

public struct MonthlyTopContact: Identifiable, Sendable {
    public var date: Date
    /// All contacts tied for the most direct messages; empty when the month has no direct messages.
    public var leaders: [PersonStatistics]
    public var id: Date { date }
}

/// A fact worth calling out. Highlights carry IDs, not names, because contact names and local
/// labels can change after the calculation.
public enum StatisticsHighlight: Identifiable, Sendable, Hashable {
    /// The earliest month with the most messages. `isTie` means another month had as many.
    case busiestMonth(Date, messages: Int, isTie: Bool)
    /// The earliest day with the most messages. `isTie` means another day had as many.
    case busiestDay(Date, messages: Int, isTie: Bool)
    /// The person with the most direct messages, when no one ties them.
    case topPerson(personID: String, messages: Int)
    /// The group with the most messages, when no group ties it.
    case topGroup(conversationID: String, messages: Int)
    /// The person with the longest daily streak of direct messages, at least two days, when no one ties them.
    case longestStreak(personID: String, streak: DayStreak)
    /// The person with the fastest median reply to me, among people with at least
    /// `quickestReplierMinimumReplies` replies, when no one ties them.
    case quickestReplier(personID: String, replies: ReplyTime)

    public static let quickestReplierMinimumReplies = 20

    public var id: Self { self }
}
