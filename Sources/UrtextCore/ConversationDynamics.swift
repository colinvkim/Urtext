import Foundation

/// Who starts conversations, how quickly each side answers, and the longest run of active days.
///
/// Each conversation splits into sessions on its own, so messages from different conversations
/// never interleave. Reply times come from direct conversations only: in a group, the time since
/// "the others" last spoke says little about whether anyone was answering.
public struct ConversationDynamics: Sendable, Hashable {
    /// A message this long or longer after the previous one in its conversation starts a new session.
    public static let sessionGap: TimeInterval = 6 * 60 * 60

    public var startedByMe: Int
    /// Sessions that someone else started. In a group, that is anyone but me.
    public var startedByOthers: Int
    /// How long I take to answer. Nil without samples, and always nil for a group.
    public var myReplies: ReplyTime?
    /// How long the other side takes to answer me. Nil without samples, and always nil for a group.
    public var theirReplies: ReplyTime?
    /// The longest run of consecutive calendar days with a message. Ties go to the earliest run.
    public var longestStreak: DayStreak?
    /// Messages I edited, each counted once however often it changed.
    public var editedByMe: Int
    public var editedByOthers: Int

    public var sessions: Int { startedByMe + startedByOthers }
}

/// Reply times, measured from the first message of the run being answered.
public struct ReplyTime: Sendable, Hashable {
    public var median: TimeInterval
    public var samples: Int
}

extension ReplyTime {
    /// Nil when there are no reply times.
    init?(_ times: [TimeInterval]) {
        guard !times.isEmpty else { return nil }
        let sorted = times.sorted()
        let middle = sorted.count / 2
        median = sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
        samples = sorted.count
    }
}

public struct DayStreak: Sendable, Hashable {
    /// The start of the streak's first day.
    public var start: Date
    public var days: Int
}

/// Splits each conversation into sessions and measures replies. Messages must arrive in date order.
struct SessionTracker {
    private(set) var startedByMe = 0
    private(set) var startedByOthers = 0
    private(set) var myReplyTimes: [TimeInterval] = []
    private(set) var theirReplyTimes: [TimeInterval] = []
    private var threads: [String: Thread] = [:]

    /// Returns the reply time when the message answers the other side of a direct conversation.
    mutating func add(_ message: MessageRecord, isDirect: Bool) -> TimeInterval? {
        switch threads[message.conversationID, default: Thread()].add(message) {
        case .started:
            if message.isFromMe { startedByMe += 1 } else { startedByOthers += 1 }
            return nil
        case .continued:
            return nil
        case .replied(let wait):
            guard isDirect else { return nil }
            if message.isFromMe { myReplyTimes.append(wait) } else { theirReplyTimes.append(wait) }
            return wait
        }
    }

    private enum Turn {
        case started, continued, replied(after: TimeInterval)
    }

    /// One conversation's latest message and the start of the current side's unanswered run.
    private struct Thread {
        var last: Date?
        var lastFromMe = false
        var runStart = Date.distantPast

        mutating func add(_ message: MessageRecord) -> Turn {
            let previous = last
            last = message.date
            guard let previous, message.date.timeIntervalSince(previous) < ConversationDynamics.sessionGap else {
                lastFromMe = message.isFromMe
                runStart = message.date
                return .started
            }
            guard message.isFromMe != lastFromMe else { return .continued }
            let wait = message.date.timeIntervalSince(runStart)
            lastFromMe = message.isFromMe
            runStart = message.date
            return .replied(after: wait)
        }
    }
}

/// Finds the longest run of consecutive day indexes. Days must arrive in order; repeats are ignored.
struct StreakTracker {
    private var last: Int?
    private var runStart = 0
    private(set) var longest: (start: Int, days: Int)?

    mutating func add(day: Int) {
        if day == last { return }
        if last.map({ day != $0 + 1 }) ?? true { runStart = day }
        last = day
        let days = day - runStart + 1
        if days > longest?.days ?? 0 { longest = (runStart, days) }
    }
}
