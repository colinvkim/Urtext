import Foundation

public enum StatisticsScope: Hashable, Sendable {
    case all
    case person(String)
    case group(String)
}

public enum DatePreset: CaseIterable, Identifiable, Sendable {
    case thisYear, lastYear, past12Months, allTime, custom
    public var id: Self { self }

    /// Custom end dates include the selected calendar day. All stored ranges are half-open.
    public func resolve(now: Date = .now, availableDates: @autoclosure () -> [Date] = [], customStart: Date? = nil,
                        customEnd: Date? = nil, calendar: Calendar = .current) -> DateRange {
        let today = calendar.startOfDay(for: now)
        let tomorrow = calendar.startOfNextDay(after: now)
        let yearStart = calendar.dateInterval(of: .year, for: today)!.start
        switch self {
        case .thisYear:
            let previousStart = calendar.date(byAdding: .year, value: -1, to: yearStart)!
            // Compare the same calendar dates last year, including all of today's date. Going back from tomorrow would
            // miss a day when tomorrow is February 29.
            let previousEnd = calendar.startOfNextDay(after: calendar.date(byAdding: .year, value: -1, to: today)!)
            return DateRange(start: yearStart, end: tomorrow,
                             previousInterval: DateInterval(start: previousStart, end: previousEnd))
        case .lastYear:
            let start = calendar.date(byAdding: .year, value: -1, to: yearStart)!
            let previous = calendar.date(byAdding: .year, value: -1, to: start)!
            return DateRange(start: start, end: yearStart,
                             previousInterval: DateInterval(start: previous, end: start))
        case .past12Months:
            let start = calendar.startOfDay(for: calendar.date(byAdding: .month, value: -12, to: tomorrow)!)
            let previous = calendar.startOfDay(for: calendar.date(byAdding: .month, value: -12, to: start)!)
            return DateRange(start: start, end: tomorrow,
                             previousInterval: DateInterval(start: previous, end: start))
        case .allTime:
            let dates = availableDates()
            return DateRange(start: calendar.startOfDay(for: dates.min() ?? now), end: calendar.startOfNextDay(after: dates.max() ?? now))
        case .custom:
            // Days that haven't happened can't be compared with a period that has.
            let first = min(calendar.startOfDay(for: customStart ?? yearStart), today)
            let last = min(calendar.startOfDay(for: customEnd ?? today), today)
            let start = min(first, last)
            let end = calendar.startOfNextDay(after: max(first, last))
            // Rounded, because a clock change makes one of the days an hour longer or shorter.
            let days = Int((end.timeIntervalSince(start) / 86_400).rounded())
            let previous = calendar.startOfDay(for: calendar.date(byAdding: .day, value: -days, to: start)!)
            return DateRange(start: start, end: end,
                             previousInterval: DateInterval(start: previous, end: start))
        }
    }
}

extension Calendar {
    /// Adding a day to a day's start isn't enough. Where clocks skip midnight that start is 1 AM, and so would be
    /// every day after it.
    func startOfNextDay(after date: Date) -> Date {
        startOfDay(for: self.date(byAdding: .day, value: 1, to: startOfDay(for: date))!)
    }
}

public struct DateRange: Sendable, Hashable {
    public var start: Date
    public var end: Date
    public var previousInterval: DateInterval?
    public init(start: Date, end: Date, previousInterval: DateInterval? = nil) {
        self.start = start; self.end = max(start, end); self.previousInterval = previousInterval
    }
    public var previousRange: DateRange? {
        previousInterval.map { DateRange(start: $0.start, end: $0.end) }
    }

    fileprivate func indices(count: Int, dateAt: (Int) -> Date) -> Range<Int> {
        guard start < end else { return 0..<0 }
        func lowerBound(_ date: Date) -> Int {
            var low = 0, high = count
            while low < high {
                let middle = (low + high) / 2
                if dateAt(middle) < date { low = middle + 1 } else { high = middle }
            }
            return low
        }
        return lowerBound(start)..<lowerBound(end)
    }
}

extension MessageDataset {
    /// The conversations that count while these people and groups are hidden. A hidden person's groups still do.
    public func includedConversationIDs(excludedPersonIDs: Set<String>, excludedConversationIDs: Set<String>) -> Set<String> {
        Set(conversations.lazy.filter { conversation in
            !excludedConversationIDs.contains(conversation.id) &&
            (conversation.isGroup || excludedPersonIDs.isDisjoint(with: conversation.participantIDs))
        }.map(\.id))
    }
}

/// A pure, local statistics engine. Only canonical message records contribute to message totals.
public struct StatisticsEngine: Sendable {
    /// Deduplicated records in date order, then ID order. Visibility lives in the indexes below.
    private let messages: [MessageRecord]
    /// Each scope indexes the same archive in chronological order.
    private let positions: [StatisticsScope: [Int]]
    private let directDates: [Date]
    private let peopleByID: [String: Person]
    private let conversationsByID: [String: Conversation]
    private let calendar: Calendar
    private let firstDatasetMessage: Date?
    private let importedThrough: Date
    /// Reactions that still stand, by record ID.
    private let standingReactions: [String: StandingReaction]
    /// People with an included direct message.
    private let directPeople: Set<String>
    /// Everyone with an included direct message, whatever dates are selected, the latest message first.
    public let allPeople: [Person]
    /// Every group with an included message, whatever dates are selected, the latest message first.
    public let allGroups: [Conversation]

    public init(dataset: MessageDataset, excludedPersonIDs: Set<String> = [],
                excludedConversationIDs: Set<String> = [], calendar: Calendar = .current) {
        self.calendar = calendar
        self.importedThrough = calendar.startOfNextDay(after: dataset.importedAt)
        self.peopleByID = Dictionary(dataset.people.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let conversations = Dictionary(dataset.conversations.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        self.conversationsByID = conversations
        let ordered: [MessageRecord]
        if dataset.hasCanonicalMessages {
            ordered = dataset.messages
        } else {
            // Public callers may supply unsorted or repeated records.
            var seen = Set<String>(minimumCapacity: dataset.messages.count)
            ordered = dataset.messages.filter { seen.insert($0.id).inserted }.sorted(by: MessageRecord.precedes)
        }
        messages = ordered
        firstDatasetMessage = ordered.first { $0.kind == .message }?.date
        let included = dataset.includedConversationIDs(excludedPersonIDs: excludedPersonIDs,
                                                       excludedConversationIDs: excludedConversationIDs)
        var visible: [Int] = []
        visible.reserveCapacity(ordered.count)
        var positions: [StatisticsScope: [Int]] = [:]
        var directDates: [Date] = []
        var latest: [StatisticsScope: Int] = [:]
        for (index, record) in ordered.enumerated() {
            guard included.contains(record.conversationID), let conversation = conversations[record.conversationID] else { continue }
            // A system event can still be the target of a reaction.
            visible.append(index)
            guard record.kind != .system else { continue }
            let scope: StatisticsScope
            if conversation.isGroup {
                scope = .group(conversation.id)
            } else {
                if record.kind == .message { directDates.append(record.date) }
                guard let id = conversation.personID else { continue }
                scope = .person(id)
            }
            positions[scope, default: []].append(index)
            if record.kind == .message { latest[scope] = index }
        }
        positions[.all] = visible
        standingReactions = Self.standingReactions(in: ordered, visible: visible)
        self.positions = positions
        self.directDates = directDates
        var people: [Person] = [], groups: [Conversation] = []
        for (scope, _) in latest.sorted(by: { $0.value > $1.value }) {
            switch scope {
            case .person(let id):
                if let person = peopleByID[id] { people.append(person) }
            case .group(let id):
                if let group = conversations[id] { groups.append(group) }
            case .all: break
            }
        }
        directPeople = Set(people.map(\.id))
        allPeople = people
        allGroups = groups
    }

    /// System events and cancelled reactions cannot add empty years to All Time.
    package var activityBounds: [Date] {
        func counts(_ record: MessageRecord) -> Bool {
            record.kind == .message || (record.kind == .reaction && standingReactions[record.id] != nil)
        }
        let visible = records()
        return [visible.first(where: counts)?.date, visible.last(where: counts)?.date].compactMap { $0 }
    }

    /// Uses the same canonical records, exclusions, scope, and dates as the statistics.
    public func searchableMessages(for scope: StatisticsScope, in range: DateRange) -> [MessageRecord] {
        records(for: scope, in: range).filter { $0.kind == .message }
    }

    public func report(for scope: StatisticsScope = .all, in range: DateRange) -> StatisticsReport {
        report(for: scope, in: range, checkCancellation: {})
    }

    package func report(for scope: StatisticsScope = .all, in range: DateRange,
                        checkCancellation: () throws -> Void) rethrows -> StatisticsReport {
        try checkCancellation()
        let isOverview = scope == .all
        var days = DayGrid(range: range, calendar: calendar)
        let months = periods(of: days.starts, by: .month)
        var daily = days.starts.map { DateBucket(date: $0) }
        var punchcard = Array(repeating: 0, count: 7 * 24)
        var hours = HourCursor()
        var sessions = SessionTracker()
        var total = 0, sent = 0, directCount = 0
        var editedByMe = 0, editedByOthers = 0
        var emojis = EmojiTally()
        var tapbacks = ReactionTally()
        var attachments = AttachmentTally()
        var senders: [String: Int] = [:]
        var people: [String: PersonTally] = [:]
        var groups: [String: ContactTally] = [:]
        var monthlyContacts = Array(repeating: [String: ContactTally](), count: months.starts.count)

        for (index, message) in records(for: scope, in: range).enumerated() {
            if index.isMultiple(of: 4096) { try checkCancellation() }
            guard let conversation = conversationsByID[message.conversationID] else { continue }
            switch message.kind {
            case .reaction:
                if let standing = standingReactions[message.id] { tapbacks.add(standing, by: Self.author(of: message)) }
                continue
            case .system: continue
            case .message: break
            }
            let day = days.index(of: message.date)
            total += 1
            if message.isFromMe { sent += 1; daily[day].sent += 1 } else { daily[day].received += 1 }
            if !conversation.isGroup { directCount += 1 }
            if message.isEdited { if message.isFromMe { editedByMe += 1 } else { editedByOthers += 1 } }
            punchcard[hours.cell(of: message.date, calendar: calendar)] += 1
            let replyTime = sessions.add(message, isDirect: !conversation.isGroup)
            emojis.add(message)
            if !message.attachments.isEmpty { attachments.add(message, by: Self.author(of: message)) }
            if case .group = scope { senders[Self.author(of: message), default: 0] += 1 }
            guard isOverview else { continue }
            if conversation.isGroup {
                groups[conversation.id, default: ContactTally()].add(message)
            } else if let personID = conversation.personID {
                people[personID, default: PersonTally()].add(message, day: day, theirReplyTime: message.isFromMe ? nil : replyTime)
                monthlyContacts[months.ofDay[day]][personID, default: ContactTally()].add(message)
            }
        }

        try checkCancellation()
        let monthly = buckets(daily, in: months)
        let granularity: ActivityGranularity = daily.count <= 90 ? .day : (daily.count <= 730 ? .week : .month)
        let activity = switch granularity {
        case .day: daily
        case .week: buckets(daily, in: periods(of: days.starts, by: .weekOfYear))
        case .month: monthly
        }
        var directShare: Double?
        if case .person = scope {
            let allDirectCount = range.indices(count: directDates.count) { directDates[$0] }.count
            if allDirectCount > 0 { directShare = Double(total) / Double(allDirectCount) }
        }
        let knownPeople = people.filter { peopleByID[$0.key] != nil }
        let comparison = comparison(scope: scope, range: range)
        var streak = StreakTracker()
        for (index, day) in daily.enumerated() where day.count > 0 { streak.add(day: index) }
        let dynamics = ConversationDynamics(
            startedByMe: sessions.startedByMe, startedByOthers: sessions.startedByOthers,
            myReplies: ReplyTime(sessions.myReplyTimes), theirReplies: ReplyTime(sessions.theirReplyTimes),
            longestStreak: days.streak(streak), editedByMe: editedByMe, editedByOthers: editedByOthers)
        return StatisticsReport(
            total: total, sent: sent, directCount: directCount, directShare: directShare,
            comparison: comparison, people: rankedPeople(knownPeople.mapValues(\.messages)), groups: rankedGroups(groups),
            movers: isOverview ? movers(since: comparison, current: knownPeople) : nil,
            dailyActivity: daily, activity: activity, activityGranularity: granularity,
            punchcard: punchcardCells(punchcard),
            participants: participants(scope: scope, senders: senders), dynamics: dynamics,
            highlights: highlights(daily: daily, monthly: monthly, days: days, people: knownPeople, groupTotals: groups.mapValues(\.total)),
            topContactsByMonth: isOverview ? monthlyLeaders(months: months.starts, contacts: monthlyContacts) : [],
            emojis: emojis.ranked, emojiAnalyzedMessages: emojis.analyzedMessages,
            reactionSummary: tapbacks.summary(for: scope, directPeople: directPeople),
            attachments: attachments.summary(for: scope, directPeople: directPeople),
            history: { if case .person(let id) = scope { history(for: id) } else { nil } }(),
            lastMessage: records(for: scope).last { $0.kind == .message }?.date,
            drifted: isOverview ? driftedPeople() : []
        )
    }

    /// People you texted often who have gone quiet, as of the import and whatever dates are selected.
    /// The most earlier messages first, at most `DriftedPerson.limit`.
    public func driftedPeople() -> [DriftedPerson] {
        let recentStart = calendar.date(byAdding: .day, value: -DriftedPerson.recentDays, to: importedThrough)!
        let earlierStart = calendar.date(byAdding: .month, value: -DriftedPerson.earlierMonths, to: recentStart)!
        let earlierDays = calendar.dateComponents([.day], from: earlierStart, to: recentStart).day!
        var tallies: [String: (earlier: Int, recent: Int, last: Date)] = [:]
        for message in records(in: DateRange(start: earlierStart, end: importedThrough)) where message.kind == .message {
            guard let personID = conversationsByID[message.conversationID]?.personID, peopleByID[personID] != nil else { continue }
            var tally = tallies[personID] ?? (0, 0, message.date)
            if message.date < recentStart { tally.earlier += 1 } else { tally.recent += 1 }
            tally.last = message.date
            tallies[personID] = tally
        }
        return tallies.compactMap { id, tally -> DriftedPerson? in
            // recent < earlier × recentDays ÷ earlierDays ÷ paceDivisor, kept in whole numbers.
            guard tally.earlier >= DriftedPerson.minimumEarlierMessages,
                  tally.recent * DriftedPerson.paceDivisor * earlierDays < tally.earlier * DriftedPerson.recentDays
            else { return nil }
            return DriftedPerson(personID: id, earlierCount: tally.earlier, recentCount: tally.recent, lastMessage: tally.last)
        }
        .sorted { $0.earlierCount == $1.earlierCount ? $0.personID < $1.personID : $0.earlierCount > $1.earlierCount }
        .prefix(DriftedPerson.limit).map { $0 }
    }

    /// Every direct message with a person, whatever dates are selected. Nil without any.
    /// Each year starts fresh sessions, so its numbers match a report for that year's dates.
    public func history(for personID: String) -> PersonHistory? {
        let direct = records(for: .person(personID)).lazy.filter { $0.kind == .message }
        guard let first = direct.first, let last = direct.last else { return nil }
        var months: [DateBucket] = []
        var monthStart = calendar.dateInterval(of: .month, for: first.date)!.start
        while monthStart <= last.date || monthStart < importedThrough {
            months.append(DateBucket(date: monthStart))
            monthStart = calendar.dateInterval(of: .month, for: monthStart)!.end
        }
        var month = 0
        var years: [YearTrend] = []
        var year = calendar.dateInterval(of: .year, for: first.date)!
        var sessions = SessionTracker()
        func endYear() {
            if let trend = YearTrend(year: year.start, sessions: sessions) { years.append(trend) }
        }
        for message in direct {
            while month + 1 < months.count && message.date >= months[month + 1].date { month += 1 }
            if message.isFromMe { months[month].sent += 1 } else { months[month].received += 1 }
            if message.date >= year.end {
                endYear()
                year = calendar.dateInterval(of: .year, for: message.date)!
                sessions = SessionTracker()
            }
            _ = sessions.add(message, isDirect: true)
        }
        endYear()
        return PersonHistory(firstMessage: first.date, months: months, years: years)
    }

    public func people(in range: DateRange) -> [PersonStatistics] {
        rankedPeople(tallies(in: range, by: \.personID))
    }

    public func groups(in range: DateRange) -> [GroupStatistics] {
        rankedGroups(tallies(in: range) { $0.isGroup ? $0.id : nil })
    }

    private func rankedPeople(_ tallies: [String: ContactTally]) -> [PersonStatistics] {
        tallies.compactMap { id, tally in
            peopleByID[id].map { PersonStatistics(person: $0, tally: tally) }
        }.sorted(by: PersonStatistics.precedes)
    }

    private func rankedGroups(_ tallies: [String: ContactTally]) -> [GroupStatistics] {
        tallies.compactMap { id, tally in
            conversationsByID[id].map { GroupStatistics(conversation: $0, tally: tally) }
        }.sorted {
            if $0.total != $1.total { return $0.total > $1.total }
            return Self.precedes($0.conversation.title ?? "", $0.id, $1.conversation.title ?? "", $1.id)
        }
    }

    // MARK: - Scope and dates

    fileprivate static let meID = "__urtext_me__"
    private static let unknownID = "__urtext_unknown__"

    /// Who wrote a record: me, a person ID, or the unknown-sender placeholder.
    private static func author(of message: MessageRecord) -> String {
        message.isFromMe ? meID : message.senderID ?? unknownID
    }

    /// Records arrive in date order. A removal cancels the standing reaction with the same sender,
    /// target part, and tapback, and a repeat of a standing reaction adds nothing. A removal with no
    /// target cancels nothing, and a reaction with no target always stands.
    private static func standingReactions(in archive: [MessageRecord], visible: [Int]) -> [String: StandingReaction] {
        struct Key: Hashable { var sender: String; var target: String; var part: Int; var tapback: Tapback }
        let messages = visible.lazy.map { archive[$0] }
        var open: [Key: String] = [:]
        var standing: [String: Reaction] = [:]
        for message in messages {
            guard var reaction = message.reaction else { continue }
            if case .emoji(let value?) = reaction.tapback {
                reaction.tapback = .emoji(EmojiExtractor.reaction(value))
            }
            guard let target = reaction.targetID, !reaction.isStickerPlacement else {
                if !reaction.isRemoval { standing[message.id] = reaction }
                continue
            }
            let key = Key(sender: author(of: message), target: target, part: reaction.targetPart, tapback: reaction.tapback)
            if reaction.isRemoval {
                if let add = open.removeValue(forKey: key) { standing[add] = nil }
            } else if open[key] == nil {
                open[key] = message.id
                standing[message.id] = reaction
            }
        }
        guard !standing.isEmpty else { return [:] }
        let targets = Set(standing.values.compactMap(\.targetID))
        var authors: [String: String] = [:]
        for message in messages where targets.contains(message.id) { authors[message.id] = author(of: message) }
        return standing.mapValues { StandingReaction(tapback: $0.tapback, targetAuthor: $0.targetID.flatMap { authors[$0] }) }
    }

    /// Scope offsets and the archive share the same order, so both can use a binary date lookup.
    private func records(for scope: StatisticsScope = .all, in range: DateRange? = nil) -> some RandomAccessCollection<MessageRecord> {
        let offsets = positions[scope, default: []]
        let messages = messages
        let window = range?.indices(count: offsets.count) { messages[offsets[$0]].date } ?? offsets.indices
        return offsets[window].lazy.map { messages[$0] }
    }

    /// For each day, the index of the week or month that contains it, plus each period's start.
    private func periods(of days: [Date], by component: Calendar.Component) -> (starts: [Date], ofDay: [Int]) {
        var starts: [Date] = []
        var ofDay: [Int] = []
        ofDay.reserveCapacity(days.count)
        var end = Date.distantPast
        for day in days {
            if day >= end {
                let interval = calendar.dateInterval(of: component, for: day)!
                starts.append(interval.start)
                end = interval.end
            }
            ofDay.append(starts.count - 1)
        }
        return (starts, ofDay)
    }

    private func buckets(_ daily: [DateBucket], in periods: (starts: [Date], ofDay: [Int])) -> [DateBucket] {
        var result = periods.starts.map { DateBucket(date: $0) }
        for (index, day) in daily.enumerated() {
            result[periods.ofDay[index]].sent += day.sent
            result[periods.ofDay[index]].received += day.received
        }
        return result
    }

    private func comparison(scope: StatisticsScope, range: DateRange) -> PeriodComparison {
        guard let previous = range.previousRange else { return .noPreviousPeriod }
        guard range.end <= importedThrough else { return .extendsPastImport }
        guard let earliest = firstDatasetMessage, calendar.startOfDay(for: earliest) <= previous.start else {
            return .notEnoughHistory
        }
        let count = records(for: scope, in: previous).count { $0.kind == .message }
        return .available(previousTotal: count, previousRange: previous)
    }

    // MARK: - Report parts

    private func movers(since comparison: PeriodComparison, current: [String: PersonTally]) -> Movers? {
        guard case .available(_, let previousRange) = comparison else { return nil }
        var previous: [String: Int] = [:]
        for message in records(in: previousRange) where message.kind == .message {
            guard let personID = conversationsByID[message.conversationID]?.personID else { continue }
            previous[personID, default: 0] += 1
        }
        let changes = Set(current.keys).union(previous.keys).filter { peopleByID[$0] != nil }.map {
            Mover(personID: $0, current: current[$0]?.total ?? 0, previous: previous[$0] ?? 0)
        }
        func biggest(_ movers: [Mover], by isBigger: (Int, Int) -> Bool) -> [Mover] {
            Array(movers.sorted { $0.change == $1.change ? $0.personID < $1.personID : isBigger($0.change, $1.change) }
                .prefix(Movers.limit))
        }
        return Movers(rising: biggest(changes.filter { $0.change >= Movers.minimumChange }, by: >),
                      falling: biggest(changes.filter { $0.change <= -Movers.minimumChange }, by: <))
    }

    private func punchcardCells(_ counts: [Int]) -> [PunchcardCell] {
        (0..<7).flatMap { row in
            let weekday = (calendar.firstWeekday - 1 + row) % 7 + 1
            return (0..<24).map { hour in PunchcardCell(weekday: weekday, hour: hour, count: counts[row * 24 + hour]) }
        }
    }

    private func participants(scope: StatisticsScope, senders: [String: Int]) -> [ParticipantStatistics] {
        guard case .group(let id) = scope, let conversation = conversationsByID[id] else { return [] }
        let ids = Set(conversation.participantIDs).union(senders.keys).union([Self.meID])
        return ids.map { id in ParticipantStatistics(id: id, count: senders[id] ?? 0, isMe: id == Self.meID) }
            .sorted { $0.count == $1.count ? $0.id < $1.id : $0.count > $1.count }
    }

    private func monthlyLeaders(months: [Date], contacts: [[String: ContactTally]]) -> [MonthlyTopContact] {
        zip(months, contacts).map { month, tallies in
            let known = tallies.compactMap { id, tally in peopleByID[id].map { PersonStatistics(person: $0, tally: tally) } }
            let maximum = known.lazy.map(\.total).max()
            let leaders = known.filter { $0.total == maximum }.sorted(by: PersonStatistics.precedes)
            return MonthlyTopContact(date: month, leaders: leaders)
        }
    }

    /// Busiest dates for every scope. People and groups only in the overview, where `people` and
    /// `groupTotals` are filled, and only when no one ties the leader.
    private func highlights(daily: [DateBucket], monthly: [DateBucket], days: DayGrid,
                            people: [String: PersonTally], groupTotals: [String: Int]) -> [StatisticsHighlight] {
        var result: [StatisticsHighlight] = []
        if let month = Self.busiest(monthly) {
            result.append(.busiestMonth(month.date, messages: month.count, isTie: monthly.count { $0.count == month.count } > 1))
        }
        if let day = Self.busiest(daily) {
            result.append(.busiestDay(day.date, messages: day.count, isTie: daily.count { $0.count == day.count } > 1))
        }
        if let top = Self.soleBest(people.mapValues(\.total), by: >) {
            result.append(.topPerson(personID: top.key, messages: top.value))
        }
        if let top = Self.soleBest(groupTotals, by: >) {
            result.append(.topGroup(conversationID: top.key, messages: top.value))
        }
        let streaks = people.compactMapValues { days.streak($0.streak) }.filter { $0.value.days >= 2 }
        if let top = Self.soleBest(streaks, by: { $0.days > $1.days }) {
            result.append(.longestStreak(personID: top.key, streak: top.value))
        }
        let replies = people.compactMapValues {
            $0.replyTimes.count >= StatisticsHighlight.quickestReplierMinimumReplies ? ReplyTime($0.replyTimes) : nil
        }
        if let top = Self.soleBest(replies, by: { $0.median < $1.median }) {
            result.append(.quickestReplier(personID: top.key, replies: top.value))
        }
        return result
    }

    /// The earliest bucket with the most messages, or nil when every bucket is empty.
    private static func busiest(_ buckets: [DateBucket]) -> DateBucket? {
        buckets.filter { $0.count > 0 }.max { lhs, rhs in
            lhs.count == rhs.count ? lhs.date > rhs.date : lhs.count < rhs.count
        }
    }

    /// The entry that beats every other entry, or nil when another entry ties it.
    private static func soleBest<Value>(_ values: [String: Value],
                                        by isBetter: (Value, Value) -> Bool) -> (key: String, value: Value)? {
        guard let best = values.max(by: { isBetter($1.value, $0.value) }),
              values.allSatisfy({ $0.key == best.key || isBetter(best.value, $0.value) }) else { return nil }
        return best
    }

    /// Orders by name, then ID, so equal names sort the same way every time.
    fileprivate static func precedes(_ name: String, _ id: String, _ otherName: String, _ otherID: String) -> Bool {
        let order = name.localizedStandardCompare(otherName)
        return order == .orderedSame ? id < otherID : order == .orderedAscending
    }

    /// Sent and received counts per key, for messages whose conversation has a key.
    private func tallies(in range: DateRange, by key: (Conversation) -> String?) -> [String: ContactTally] {
        var result: [String: ContactTally] = [:]
        for message in records(in: range) where message.kind == .message {
            guard let conversation = conversationsByID[message.conversationID], let key = key(conversation) else { continue }
            result[key, default: ContactTally()].add(message)
        }
        return result
    }
}

private extension Person {
    var sortName: String { displayName ?? addresses.first ?? "" }
}

extension PersonStatistics {
    package static func precedes(_ lhs: Self, _ rhs: Self) -> Bool {
        if lhs.total != rhs.total { return lhs.total > rhs.total }
        return StatisticsEngine.precedes(lhs.person.sortName, lhs.id, rhs.person.sortName, rhs.id)
    }
}

extension Conversation {
    /// The one participant of a direct conversation. Malformed direct conversations have none,
    /// so they never multiply a message across people.
    var personID: String? { !isGroup && participantIDs.count == 1 ? participantIDs[0] : nil }
}

/// The calendar days that overlap a range, walked in date order.
private struct DayGrid {
    let starts: [Date]
    private var current = 0

    init(range: DateRange, calendar: Calendar) {
        var starts: [Date] = []
        var day = calendar.startOfDay(for: range.start)
        // An empty range has no days, even though its start falls inside one.
        while range.start < range.end, day < range.end {
            starts.append(day)
            day = calendar.startOfNextDay(after: day)
        }
        self.starts = starts
    }

    /// The index of the day that contains `date`. Dates must arrive in order and fall inside the range.
    mutating func index(of date: Date) -> Int {
        while current + 1 < starts.count && date >= starts[current + 1] { current += 1 }
        return current
    }

    func streak(_ tracker: StreakTracker) -> DayStreak? {
        tracker.longest.map { DayStreak(start: starts[$0.start], days: $0.days) }
    }
}

/// Direct-message total, daily streak, and reply times for one person in the overview.
private struct PersonTally {
    var messages = ContactTally()
    var total: Int { messages.total }
    var streak = StreakTracker()
    var replyTimes: [TimeInterval] = []

    mutating func add(_ message: MessageRecord, day: Int, theirReplyTime: TimeInterval?) {
        messages.add(message)
        streak.add(day: day)
        if let theirReplyTime { replyTimes.append(theirReplyTime) }
    }
}

/// Maps dates in order to punchcard cells, asking the calendar once per clock hour.
private struct HourCursor {
    private var end = Date.distantPast
    private var cell = 0

    mutating func cell(of date: Date, calendar: Calendar) -> Int {
        if date >= end {
            let interval = calendar.dateInterval(of: .hour, for: date)!
            let parts = calendar.dateComponents([.weekday, .hour], from: interval.start)
            cell = (parts.weekday! - calendar.firstWeekday + 7) % 7 * 24 + parts.hour!
            end = interval.end
        }
        return cell
    }
}

/// Sent and received counts for one person or group, overall or in one month.
private struct ContactTally {
    var sent = 0
    var received = 0
    var total: Int { sent + received }
    var latestMessage: Date?

    /// Messages arrive in date order, so the last one added is the latest.
    mutating func add(_ message: MessageRecord) {
        if message.isFromMe { sent += 1 } else { received += 1 }
        latestMessage = message.date
    }
}

private struct EmojiTally {
    private var counts: [String: EmojiStatistics] = [:]
    private(set) var analyzedMessages = 0

    mutating func add(_ message: MessageRecord) {
        guard let emojis = message.emojiCounts else { return }
        analyzedMessages += 1
        for (emoji, count) in emojis where count > 0 && !emoji.isEmpty {
            if message.isFromMe {
                counts[emoji, default: EmojiStatistics(emoji: emoji, sent: 0, received: 0)].sent += count
            } else {
                counts[emoji, default: EmojiStatistics(emoji: emoji, sent: 0, received: 0)].received += count
            }
        }
    }

    var ranked: [EmojiStatistics] {
        counts.values.sorted { $0.total == $1.total ? $0.emoji < $1.emoji : $0.total > $1.total }
    }
}

/// Attachments by kind and direction, and by who sent them to me.
private struct AttachmentTally {
    private var counts: [AttachmentKind: AttachmentCount] = [:]
    private var senders: [AttachmentKind: [String: Int]] = [:]

    mutating func add(_ message: MessageRecord, by sender: String) {
        for (kind, count) in message.attachments {
            var total = counts[kind] ?? AttachmentCount(kind: kind, sent: 0, received: 0)
            if message.isFromMe {
                total.sent += count
            } else {
                total.received += count
                senders[kind, default: [:]][sender, default: 0] += count
            }
            counts[kind] = total
        }
    }

    func summary(for scope: StatisticsScope, directPeople: Set<String>) -> AttachmentSummary {
        func people(_ kind: AttachmentKind) -> [PersonCount] {
            scope == .all ? PersonCount.ranked(senders[kind] ?? [:], within: directPeople) : []
        }
        // Ties keep the order the kinds are declared in.
        let ranked = AttachmentKind.allCases.compactMap { counts[$0] }.enumerated()
            .sorted { $0.element.total == $1.element.total ? $0.offset < $1.offset : $0.element.total > $1.element.total }
            .map(\.element)
        return AttachmentSummary(counts: ranked, photoSenders: people(.photo), voiceMessageSenders: people(.voiceMessage))
    }
}

private extension PersonCount {
    /// Most first, keeping only `people`.
    static func ranked(_ counts: [String: Int], within people: Set<String>) -> [PersonCount] {
        counts.filter { people.contains($0.key) }.map { PersonCount(personID: $0.key, count: $0.value) }
            .sorted { $0.count == $1.count ? $0.personID < $1.personID : $0.count > $1.count }
    }
}

/// A reaction that still stands. `targetAuthor` wrote the message it answers: me, a person ID,
/// or nil when that message wasn't imported.
private struct StandingReaction {
    var tapback: Tapback
    var targetAuthor: String?
}

/// Standing reactions by tapback, by sender, and by whose message they answer.
private struct ReactionTally {
    private var mine: [Tapback: Int] = [:]
    private var theirs: [Tapback: Int] = [:]
    private var bySender: [String: Int] = [:]
    /// Reactions to my messages, by sender.
    private var toMe: [String: Int] = [:]
    /// My reactions, by the author of the message.
    private var fromMe: [String: Int] = [:]

    mutating func add(_ reaction: StandingReaction, by sender: String) {
        let isMine = sender == StatisticsEngine.meID
        if isMine { mine[reaction.tapback, default: 0] += 1 } else { theirs[reaction.tapback, default: 0] += 1 }
        bySender[sender, default: 0] += 1
        guard let author = reaction.targetAuthor else { return }
        if isMine && author != StatisticsEngine.meID { fromMe[author, default: 0] += 1 }
        if !isMine && author == StatisticsEngine.meID { toMe[sender, default: 0] += 1 }
    }

    /// People lists appear in the overview and list only people with direct messages. Reactors appear in a group.
    func summary(for scope: StatisticsScope, directPeople: Set<String>) -> ReactionSummary {
        func tapbacks(_ counts: [Tapback: Int]) -> [TapbackCount] {
            counts.map { TapbackCount(tapback: $0.key, count: $0.value) }
                .sorted { $0.count == $1.count ? $0.tapback.order < $1.tapback.order : $0.count > $1.count }
        }
        func people(_ counts: [String: Int]) -> [PersonCount] {
            scope == .all ? PersonCount.ranked(counts, within: directPeople) : []
        }
        var reactors: [ParticipantStatistics] = []
        if case .group = scope {
            reactors = bySender.map { ParticipantStatistics(id: $0.key, count: $0.value, isMe: $0.key == StatisticsEngine.meID) }
                .sorted { $0.count == $1.count ? $0.id < $1.id : $0.count > $1.count }
        }
        return ReactionSummary(mine: tapbacks(mine), theirs: tapbacks(theirs),
                               reactingToMe: people(toMe), reactedToByMe: people(fromMe), reactors: reactors)
    }
}

private extension YearTrend {
    /// Nil when either side replied fewer than `minimumReplies` times.
    init?(year: Date, sessions: SessionTracker) {
        guard let mine = ReplyTime(sessions.myReplyTimes), let theirs = ReplyTime(sessions.theirReplyTimes),
              min(mine.samples, theirs.samples) >= Self.minimumReplies else { return nil }
        self.init(year: year, startedByMe: sessions.startedByMe, startedByThem: sessions.startedByOthers,
                  myReplies: mine, theirReplies: theirs)
    }
}

private extension Tapback {
    /// Classic tapbacks in the order Messages shows them, then emoji by their text, then stickers.
    var order: (Int, String) {
        switch self {
        case .loved: (0, "")
        case .liked: (1, "")
        case .disliked: (2, "")
        case .laughed: (3, "")
        case .emphasized: (4, "")
        case .questioned: (5, "")
        case .emoji(let emoji): (6, emoji ?? "")
        case .sticker: (7, "")
        }
    }
}

private extension PersonStatistics {
    init(person: Person, tally: ContactTally) {
        self.init(person: person, sent: tally.sent, received: tally.received, latestMessage: tally.latestMessage)
    }
}

private extension GroupStatistics {
    init(conversation: Conversation, tally: ContactTally) {
        self.init(conversation: conversation, sent: tally.sent, received: tally.received, latestMessage: tally.latestMessage)
    }
}
