import Foundation
import RecountCore

// Words for the typed values RecountCore returns. Core holds no user-facing text.

extension Person {
    var name: String { displayName ?? addresses.first ?? "Unknown sender" }

    /// The addresses to show under the name, leaving out one that already is the name.
    var shownAddresses: [String] { addresses.filter { $0 != name } }

    /// "+1 555 0100", or "+1 555 0100 and 1 more" when the person has several addresses.
    var addressSummary: String? {
        guard let first = shownAddresses.first else { return nil }
        let more = shownAddresses.count - 1
        return more == 0 ? first : "\(first) and \(more.formatted()) more"
    }
}

extension Conversation {
    var name: String { displayName ?? title ?? "Unnamed group" }
}

extension SearchResults.PersonResult {
    /// What the row says under the name.
    var notes: [String] { isOutsidePeriod ? [SearchResults.outsidePeriod] : [] }
}

extension SearchResults.GroupResult {
    /// Why the group is in the results when its name doesn't say, and whether the period has any of its messages.
    var notes: [String] {
        var notes: [String] = []
        if let first = matchingMembers.first {
            let more = matchingMembers.count - 1
            notes.append("Includes \(first.name)" + (more == 0 ? "" : " +\(more.formatted())"))
        }
        if isOutsidePeriod { notes.append(SearchResults.outsidePeriod) }
        return notes
    }
}

private extension SearchResults {
    static let outsidePeriod = "No messages in this period"
}

extension URL {
    var databaseName: String {
        standardizedFileURL == URL.messagesDatabase.standardizedFileURL ? "Messages on this Mac" : lastPathComponent
    }
}

extension DatePreset {
    var title: String {
        switch self {
        case .thisYear: "This Year"
        case .lastYear: "Last Year"
        case .past12Months: "Past 12 Months"
        case .allTime: "All Time"
        case .custom: "Custom"
        }
    }
}

/// What a chart or split calls the two directions.
struct DirectionNames: Equatable {
    var sent = "Sent"
    var received = "Received"

    /// "61 sent, 102 received", or "You 61, Maya 102" when the sides have names.
    func counts(sent sentCount: Int, received receivedCount: Int) -> String {
        self == DirectionNames() ? "\(sentCount.formatted()) sent, \(receivedCount.formatted()) received"
            : "\(sent) \(sentCount.formatted()), \(received) \(receivedCount.formatted())"
    }
}

extension StatisticsReport {
    /// How this period compares with the one before, or nil when there is nothing to compare.
    func change(calendar: Calendar, locale: Locale = .autoupdatingCurrent) -> (text: String, symbol: String)? {
        switch comparison {
        case .available(let previous, let range) where previous == 0:
            return ("None in \(DateLabels.range(range, calendar: calendar, locale: locale))", total == 0 ? "equal" : "arrow.up.right")
        case .available(let previous, let range):
            let dates = DateLabels.range(range, calendar: calendar, locale: locale)
            let change = (Double(total - previous) / Double(previous) * 100).rounded()
            let percent = (abs(change) / 100).wholePercent
            if change == 0 { return ("Same as \(dates)", "equal") }
            return change > 0 ? ("Up \(percent) from \(dates)", "arrow.up.right")
                : ("Down \(percent) from \(dates)", "arrow.down.right")
        case .extendsPastImport:
            return ("Refresh to compare with the previous period", "arrow.clockwise")
        case .notEnoughHistory:
            return ("No history for the previous period", "minus")
        case .noPreviousPeriod:
            return nil
        }
    }
}

extension ImportNote {
    var text: String {
        switch self {
        case .missingEventMetadata: "This older database doesn’t mark reactions, so some may count as messages."
        case .missingMessageIdentifiers: "This database has no message IDs, so repeated rows can’t be merged."
        case .orphanedRecords(let count): "Skipped \(plural(count, "record")) with no associated conversation."
        case .multipleConversations(let count): "\(plural(count, "message")) \(count == 1 ? "appears" : "appear") in multiple conversations. Each message counts once."
        case .invalidDates(let count): "Skipped \(plural(count, "record")) with no valid date."
        case .unsentMessages(let count): "Skipped \(plural(count, "outgoing message")) marked as neither sent nor delivered."
        case .retractedMessages(let mine, let others):
            "Counted \(plural(mine + others, "unsent message")): \(mine.formatted()) by you and \(others.formatted()) by others."
        case .duplicateMessages(let count): "Counted \(plural(count, "repeated message")) once."
        case .unknownSenders(let count): "No phone number or email address was available for \(plural(count, "sender"))."
        case .uncertainConversations(let count): "Recount couldn’t identify all participants in \(plural(count, "conversation"))."
        case .unrecognizedEvents(let count): "Treated \(plural(count, "unrecognized record")) as \(count == 1 ? "an event" : "events")."
        case .editedMessages(let count): "Counted \(plural(count, "edited message")) once using the original send date."
        case .messagesWithoutText(let count): "Skipped \(plural(count, "message")) with no readable text when counting emoji."
        }
    }
}

extension MessagesImportError {
    var message: String {
        switch self {
        case .notLocalFile: "Choose a database file on this Mac."
        case .cannotOpen: "Recount can’t open this database. Choose Import Messages to check folder access, or open a readable database copy."
        case .unsupportedSchema: "This file isn’t a Messages database."
        case .busy: "Messages is updating its database. Try again in a moment."
        case .unreadable: "This database couldn’t be read. It may be damaged."
        }
    }
}

extension WordSearchError {
    var message: String { "Enter one word." }
}

/// What to tell the user about an error from an import or a word count.
func errorMessage(_ error: any Error) -> String {
    switch error {
    case let error as MessagesImportError: error.message
    case let error as WordSearchError: error.message
    default: error.localizedDescription
    }
}

extension ReplyTime {
    /// "4 min", "2 hr", "3 days".
    var text: String {
        Duration.seconds(median).formatted(.units(allowed: [.days, .hours, .minutes, .seconds], width: .abbreviated,
                                                  maximumUnitCount: 1))
    }
}

extension Tapback {
    /// The tapback's name, or the emoji itself.
    var name: String {
        switch self {
        case .loved: "Heart"
        case .liked: "Thumbs up"
        case .disliked: "Thumbs down"
        case .laughed: "Ha ha"
        case .emphasized: "Exclamation marks"
        case .questioned: "Question mark"
        case .emoji(let emoji): emoji ?? "Emoji"
        case .sticker: "Sticker"
        }
    }
}

extension StatisticsHighlight {
    /// The person or group the highlight is about.
    var subject: StatisticsScope? {
        switch self {
        case .topPerson(let id, _), .longestStreak(let id, _), .quickestReplier(let id, _): .person(id)
        case .topGroup(let id, _): .group(id)
        case .busiestMonth, .busiestDay: nil
        }
    }

    var symbol: String {
        switch self {
        case .busiestMonth: "calendar"
        case .busiestDay: "sun.max"
        case .topPerson: "star"
        case .topGroup: "person.3"
        case .longestStreak: "flame"
        case .quickestReplier: "bolt"
        }
    }

    /// One sentence. `name` turns a person or group ID into the name on screen.
    func sentence(calendar: Calendar, locale: Locale = .autoupdatingCurrent, name: (String) -> String) -> String {
        switch self {
        case .busiestMonth(let date, let messages, let isTie):
            let month = DateLabels.bucket(date, granularity: .month, calendar: calendar, includeYear: true, locale: locale)
            return "\(month) \(isTie ? "tied for" : "was") your busiest month, with \(plural(messages, "message"))."
        case .busiestDay(let date, let messages, let isTie):
            let day = DateLabels.day(date, calendar: calendar, includeYear: true, locale: locale)
            return "\(day) \(isTie ? "tied for" : "was") your busiest day, with \(plural(messages, "message"))."
        case .topPerson(let id, let messages):
            return "Your busiest direct chat was with \(name(id)) (\(plural(messages, "message")))."
        case .topGroup(let id, let messages):
            return "\(name(id)) was your busiest group, with \(plural(messages, "message"))."
        case .longestStreak(let id, let streak):
            let start = DateLabels.day(streak.start, calendar: calendar, includeYear: false, locale: locale)
            return "You and \(name(id)) talked \(streak.days.formatted()) days in a row, starting \(start)."
        case .quickestReplier(let id, let replies):
            return "\(name(id)) replies fastest, usually within \(replies.text)."
        }
    }
}

extension Double {
    /// A fraction as a percentage without decimals: 0.25 is "25%".
    var wholePercent: String { formatted(.percent.precision(.fractionLength(0))) }
}

/// "1 message", "2 messages". Pass the plural when adding "s" is wrong.
func plural(_ count: Int, _ noun: String, _ plural: String? = nil) -> String {
    "\(count.formatted()) \(count == 1 ? noun : plural ?? noun + "s")"
}

extension StatisticsReport {
    var perActiveDay: String {
        activeDays == 0 ? "0" : (Double(total) / Double(activeDays)).formatted(.number.precision(.fractionLength(0)))
    }

    /// The hour of the day with the most messages, or nil with none.
    var busiestHour: Int? {
        var counts = Array(repeating: 0, count: 24)
        for cell in punchcard { counts[cell.hour] += cell.count }
        guard let peak = counts.max(), peak > 0 else { return nil }
        return counts.firstIndex(of: peak)
    }
}

extension ConversationDynamics {
    /// The share of conversations I started, as a percentage.
    var startShare: String {
        guard sessions > 0 else { return "None" }
        return (Double(startedByMe) / Double(sessions)).wholePercent
    }
}

extension AttachmentKind {
    var name: String {
        switch self {
        case .photo: "Photos"
        case .video: "Videos"
        case .gif: "GIFs"
        case .voiceMessage: "Voice messages"
        case .sticker: "Stickers"
        case .file: "Files"
        }
    }

    var symbol: String {
        switch self {
        case .photo: "photo"
        case .video: "video"
        case .gif: "photo.stack"
        case .voiceMessage: "waveform"
        case .sticker: "seal"
        case .file: "doc"
        }
    }
}
