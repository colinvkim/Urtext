import Foundation

var calendar = Calendar(identifier: .gregorian)
calendar.timeZone = .current
calendar.firstWeekday = 2
func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0) -> Date {
    calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
}
let dayFormatter = DateFormatter()
dayFormatter.calendar = calendar
dayFormatter.locale = Locale(identifier: "en_US_POSIX")
dayFormatter.timeZone = calendar.timeZone
dayFormatter.dateFormat = "yyyy-MM-dd"
func day(_ value: Date?) -> String { value.map(dayFormatter.string(from:)) ?? "" }
func decimal(_ value: Double?) -> String {
    value.map { String(format: "%.8f", locale: Locale(identifier: "en_US_POSIX"), $0) } ?? ""
}
func highlight(_ value: StatisticsHighlight) -> String {
    [value.kind.rawValue.lowercased(), day(value.date), value.name ?? "", String(value.count),
     String(value.isTie), value.targetID ?? ""].joined(separator: "/")
}
func buckets(_ values: [DateBucket]) -> String {
    values.map { "\(day($0.date))/\($0.count)/\($0.sent)/\($0.received)" }.joined(separator: ",")
}
func rank(_ person: PersonStatistics) -> String {
    "\(person.id)/\(person.sent)/\(person.received)/\(person.activeDays)"
}

let now = date(2025, 4, 3, 12)
let data = DemoData.make(now: now, calendar: calendar)
let scopes = [StatisticsScope.all] + data.people.map { .person($0.id) }
    + data.conversations.filter(\.isGroup).map { .group($0.id) }
for exclude in [false, true] {
    let engine = StatisticsEngine(dataset: data, excludedPersonIDs: exclude ? ["demo-person-1"] : [],
                                  excludedConversationIDs: exclude ? ["demo-group-0"] : [], calendar: calendar)
    for preset in DatePreset.allCases {
        let range = preset.resolve(now: now, availableDates: data.messages.map(\.date),
                                   customStart: date(2025, 3, 8), customEnd: date(2025, 3, 10), calendar: calendar)
        for (index, scope) in scopes.enumerated() {
            let r = engine.report(for: scope, in: range)
            let totals = [r.total, r.sent, r.received, r.activeDays, r.periodDays, r.bothSentDays,
                          r.reactions, r.systemEvents, r.edits, r.directCount, r.groupCount,
                          r.previousTotal ?? -1, r.emojiAnalyzedMessages, r.emojiUnavailableMessages]
            var columns: [String] = ["\(exclude) \(preset.rawValue) \(index)", totals.map(String.init).joined(separator: ",")]
            columns += [buckets(r.activity), buckets(r.dailyActivity), buckets(r.monthlyActivity)]
            columns.append(r.hourlyActivity.map { String($0.count) }.joined(separator: ","))
            columns.append(r.weekdayActivity.map { String($0.count) }.joined(separator: ","))
            columns.append(r.emojis.map { "\($0.emoji)/\($0.sent)/\($0.received)" }.joined(separator: ","))
            columns.append(r.topContactsByMonth.map { day($0.date) + ":" + $0.leaders.map(rank).joined(separator: "=") }.joined(separator: ","))
            columns.append(r.participants.map { "\($0.id)/\($0.name)/\($0.count)/\($0.isMe)" }.joined(separator: ","))
            columns += [decimal(r.directShare), decimal(r.percentChange), r.comparisonNote ?? ""]
            columns += [day(r.previousRange?.start), day(r.previousRange?.end)]
            columns.append(r.firstAvailable.map { String(Int64($0.timeIntervalSince1970)) } ?? "")
            columns.append(r.latestAvailable.map { String(Int64($0.timeIntervalSince1970)) } ?? "")
            columns += [buckets([r.busiestDay].compactMap { $0 }), buckets([r.mostActiveMonth].compactMap { $0 })]
            columns += [r.activityGranularity.rawValue, String(r.emojiAnalysisEnabled), r.highlights.map(highlight).joined(separator: ",")]
            print(columns.joined(separator: "\t"))
        }
    }
}
