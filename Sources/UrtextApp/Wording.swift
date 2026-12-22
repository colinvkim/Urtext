import Foundation
import UrtextCore

// Words for the typed values UrtextCore returns. Core holds no user-facing text.

extension Person {
    var name: String { displayName ?? addresses.first ?? String(localized: .unknownSender) }

    /// The addresses to show under the name, leaving out one that already is the name.
    var shownAddresses: [String] { addresses.filter { $0 != name } }

    var addressSummary: String? {
        guard let first = shownAddresses.first else { return nil }
        let more = shownAddresses.count - 1
        return more == 0 ? first : String(localized: .addressSummary(address: first, more: more))
    }
}

extension Conversation {
    var name: String { displayName ?? title ?? String(localized: .unnamedGroup) }
}

extension SearchResults.PersonResult {
    var notes: [String] { isOutsidePeriod ? [SearchResults.outsidePeriod] : [] }
}

extension SearchResults.GroupResult {
    var notes: [String] {
        var notes: [String] = []
        if let first = matchingMembers.first {
            let more = matchingMembers.count - 1
            notes.append(String(localized: more == 0 ? .searchIncludes(name: first.name)
                                : .searchIncludesMore(name: first.name, more: more)))
        }
        if isOutsidePeriod { notes.append(SearchResults.outsidePeriod) }
        return notes
    }
}

private extension SearchResults {
    static var outsidePeriod: String { String(localized: .noMessagesInPeriod) }
}

extension URL {
    var databaseName: String {
        standardizedFileURL == URL.messagesDatabase.standardizedFileURL ? String(localized: .messagesOnThisMac)
            : lastPathComponent
    }
}

extension DatePreset {
    var title: LocalizedStringResource {
        switch self {
        case .thisYear: .periodThisYear
        case .lastYear: .periodLastYear
        case .past12Months: .periodPast12Months
        case .allTime: .periodAllTime
        case .custom: .periodCustom
        }
    }
}

struct DirectionNames: Equatable {
    var sent = String(localized: .sent)
    var received = String(localized: .received)

    func counts(sent sentCount: Int, received receivedCount: Int) -> String {
        String(localized: self == DirectionNames() ? .directionCounts(sent: sentCount, received: receivedCount)
               : .namedDirectionCounts(sender: sent, sent: sentCount, receiver: received, received: receivedCount))
    }
}

extension StatisticsReport {
    func change(calendar: Calendar, locale: Locale = .autoupdatingCurrent) -> (text: String, symbol: String)? {
        switch comparison {
        case .available(let previous, let range) where previous == 0:
            let dates = DateLabels.range(range, calendar: calendar, locale: locale)
            return (String(localized: .changeNoneBefore(dates: dates)), total == 0 ? "equal" : "arrow.up.right")
        case .available(let previous, let range):
            let dates = DateLabels.range(range, calendar: calendar, locale: locale)
            let change = (Double(total - previous) / Double(previous) * 100).rounded()
            let percent = (abs(change) / 100).wholePercent
            if change == 0 { return (String(localized: .changeSame(dates: dates)), "equal") }
            return change > 0 ? (String(localized: .changeUp(percent: percent, dates: dates)), "arrow.up.right")
                : (String(localized: .changeDown(percent: percent, dates: dates)), "arrow.down.right")
        case .extendsPastImport:
            return (String(localized: .changeNeedsRefresh), "arrow.clockwise")
        case .notEnoughHistory:
            return (String(localized: .changeNoHistory), "minus")
        case .noPreviousPeriod:
            return nil
        }
    }
}

struct ImportWarning {
    let title: String
    let detail: String

    init?(_ note: ImportNote) {
        switch note {
        case .missingEventMetadata:
            title = String(localized: .warningReactionsTitle)
            detail = String(localized: .warningReactionsDetail)
        case .missingMessageIdentifiers:
            title = String(localized: .warningDuplicatesTitle)
            detail = String(localized: .warningDuplicatesDetail)
        case .missingAttachmentMetadata:
            title = String(localized: .warningAttachmentsTitle)
            detail = String(localized: .warningAttachmentsDetail)
        case .missingVoiceMessageFlag:
            title = String(localized: .warningVoiceMessagesTitle)
            detail = String(localized: .warningVoiceMessagesDetail)
        case .invalidDates(let count) where count > 0:
            title = String(localized: .warningSkippedTitle(count: count))
            detail = String(localized: count == 1 ? .warningSkippedDetailOne : .warningSkippedDetailMany)
        default:
            return nil
        }
    }
}

extension MessagesImportError {
    var message: String {
        switch self {
        case .notLocalFile: String(localized: .errorNotLocalFile)
        case .cannotOpen: String(localized: .errorCannotOpen)
        case .unsupportedSchema: String(localized: .errorNotMessages)
        case .busy: String(localized: .errorBusy)
        case .unreadable: String(localized: .errorUnreadable)
        }
    }
}

extension WordSearchError {
    var message: String { String(localized: .errorNotOneWord) }
}

func errorMessage(_ error: any Error) -> String {
    switch error {
    case let error as MessagesImportError: error.message
    case let error as WordSearchError: error.message
    default: error.localizedDescription
    }
}

extension ReplyTime {
    var text: String {
        Duration.seconds(median).formatted(.units(allowed: [.days, .hours, .minutes, .seconds], width: .abbreviated,
                                                  maximumUnitCount: 1))
    }
}

extension Tapback {
    var name: String {
        switch self {
        case .loved: String(localized: .reactionHeart)
        case .liked: String(localized: .reactionThumbsUp)
        case .disliked: String(localized: .reactionThumbsDown)
        case .laughed: String(localized: .reactionLaugh)
        case .emphasized: String(localized: .reactionEmphasis)
        case .questioned: String(localized: .reactionQuestion)
        case .emoji(let emoji): emoji ?? String(localized: .reactionEmoji)
        case .sticker: String(localized: .reactionSticker)
        }
    }
}

extension StatisticsHighlight {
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

    func sentence(calendar: Calendar, locale: Locale = .autoupdatingCurrent, name: (String) -> String) -> LocalizedStringResource {
        switch self {
        case .busiestMonth(let date, let messages, let isTie):
            let month = DateLabels.bucket(date, granularity: .month, calendar: calendar, includeYear: true, locale: locale)
            return isTie ? .highlightBusiestMonthTied(month: month, messages: messages)
                : .highlightBusiestMonth(month: month, messages: messages)
        case .busiestDay(let date, let messages, let isTie):
            let day = DateLabels.day(date, calendar: calendar, includeYear: true, locale: locale)
            return isTie ? .highlightBusiestDayTied(day: day, messages: messages)
                : .highlightBusiestDay(day: day, messages: messages)
        case .topPerson(let id, let messages):
            return .highlightTopPerson(name: name(id), messages: messages)
        case .topGroup(let id, let messages):
            return .highlightTopGroup(name: name(id), messages: messages)
        case .longestStreak(let id, let streak):
            let start = DateLabels.day(streak.start, calendar: calendar, includeYear: false, locale: locale)
            return .highlightLongestStreak(name: name(id), days: streak.days, day: start)
        case .quickestReplier(let id, let replies):
            return .highlightQuickestReplier(name: name(id), time: replies.text)
        }
    }
}

extension Double {
    var wholePercent: String { formatted(.percent.precision(.fractionLength(0))) }
}

extension StatisticsReport {
    var perActiveDay: String {
        activeDays == 0 ? 0.formatted() : (Double(total) / Double(activeDays)).formatted(.number.precision(.fractionLength(0)))
    }

    var busiestHour: Int? {
        var counts = Array(repeating: 0, count: 24)
        for cell in punchcard { counts[cell.hour] += cell.count }
        guard let peak = counts.max(), peak > 0 else { return nil }
        return counts.firstIndex(of: peak)
    }
}

extension ConversationDynamics {
    var startShare: String {
        guard sessions > 0 else { return String(localized: .noneValue) }
        return (Double(startedByMe) / Double(sessions)).wholePercent
    }
}

extension AttachmentKind {
    var name: LocalizedStringResource {
        switch self {
        case .photo: .attachmentPhotos
        case .video: .attachmentVideos
        case .gif: .attachmentGIFs
        case .voiceMessage: .attachmentVoiceMessages
        case .sticker: .attachmentStickers
        case .file: .attachmentFiles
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
