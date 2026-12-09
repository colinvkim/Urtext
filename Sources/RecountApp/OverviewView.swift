import SwiftUI
import Charts
import RecountCore

struct OverviewView: View {
    let store: AppStore
    let report: StatisticsReport
    var body: some View {
        PageHeader(title: "Overview", subtitle: store.periodDescription)
        MetricStrip(report: report, calendar: store.calendar)
        ActivityPanel(report: report, calendar: store.calendar)
        HighlightsPanel(store: store, report: report)
        ReportPair {
            TopContactsPanel(store: store)
        } trailing: {
            PatternsPanel(report: report)
        }
        ReportPair(minimumWidth: 780) {
            MonthlyTopContactsPanel(store: store, report: report)
        } trailing: {
            EmojiPanel(store: store, report: report)
        }
        Panel {
            VStack(alignment: .leading, spacing: 18) {
                SectionHeading(title: "Conversation details")
                ConversationSplit(report: report)
                Divider()
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 24) {
                        busiestDay
                        otherActivity
                    }.frame(minWidth: 560)
                    VStack(alignment: .leading, spacing: 14) {
                        busiestDay
                        otherActivity
                    }
                }
            }
        }
    }

    private var busiestDay: some View {
        let includesYear = ActivityDateLabels.spansYears([report.dailyActivity.first?.date, report.dailyActivity.last?.date].compactMap { $0 }, calendar: store.calendar)
        return CompactStat(symbol: "sun.max", title: "Busiest day", value: report.busiestDay.map {
            ActivityDateLabels.day($0.date, calendar: store.calendar, includeYear: includesYear)
        } ?? "—", note: report.busiestDay.map { "\($0.count.formatted()) messages" })
    }

    private var otherActivity: some View {
        CompactStat(symbol: "bubble.left.and.exclamationmark.bubble.right", title: "Other activity", value: "\(report.reactions.formatted()) reactions", note: "\(report.edits.formatted()) edited messages · \(report.systemEvents.formatted()) other events")
    }
}

struct TopContactsPanel: View {
    let store: AppStore
    var body: some View {
        Panel {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    SectionHeading(title: "Top people", subtitle: "Direct conversations")
                    Spacer()
                    Button("View all") {
                        store.selectedPersonID = nil
                        store.navigate(to: .people)
                    }.buttonStyle(.link).font(.callout)
                }
                if store.people.isEmpty {
                    Text("No direct messages in this period.").foregroundStyle(.secondary).frame(height: 214)
                } else {
                    let maximum = max(store.people.first?.total ?? 0, 1)
                    VStack(spacing: 16) {
                        ForEach(Array(store.people.prefix(5).enumerated()), id: \.element.id) { index, person in
                            Button { store.openPerson(person.id) } label: {
                                HStack(spacing: 10) {
                                    Text("\(index + 1)").font(.callout).foregroundStyle(.secondary).frame(width: 12)
                                    Avatar(name: person.person.name, index: index, size: 33, photoData: store.contactPhoto(for: person.id))
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(person.person.name).font(.body.weight(.medium)).lineLimit(1)
                                        Gauge(value: Double(person.total), in: 0...Double(maximum)) { EmptyView() }
                                            .gaugeStyle(.linearCapacity)
                                            .controlSize(.mini)
                                            .tint(RecountStyle.forest)
                                            .accessibilityHidden(true)
                                    }
                                    Text(person.total.formatted()).font(.body.weight(.medium)).monospacedDigit().frame(minWidth: 54, alignment: .trailing)
                                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .statisticHover(title: person.person.name, lines: ["\(person.total.formatted()) direct messages", "\(person.sent.formatted()) sent · \(person.received.formatted()) received"])
                            .accessibilityLabel("\(index + 1). \(person.person.name)")
                            .accessibilityValue("\(person.total.formatted()) direct messages, \(person.sent.formatted()) sent and \(person.received.formatted()) received")
                            .accessibilityHint("Show conversation statistics")
                        }
                    }
                }
            }
        }
    }
}

struct PatternsPanel: View {
    let report: StatisticsReport
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.locale) private var locale
    @State private var selectedHour: Int?
    @State private var selectedWeekday: String?
    var body: some View {
        Panel {
            VStack(alignment: .leading, spacing: 16) {
                SectionHeading(title: "Activity patterns", subtitle: "Sent and received messages")
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("By hour").foregroundStyle(.secondary)
                        Spacer()
                        Text(peakHour).fontWeight(.medium)
                    }.font(.callout)
                    Chart {
                        ForEach(report.hourlyActivity, id: \.index) { bucket in
                            BarMark(x: .value("Hour", bucket.index), y: .value("Messages", bucket.count))
                                .foregroundStyle(bucket.count == report.hourlyActivity.map(\.count).max() && bucket.count > 0 ? RecountStyle.forest : RecountStyle.forest.opacity(contrast == .increased ? 0.85 : 0.6))
                                .cornerRadius(2)
                                .accessibilityLabel(Text(ActivityDateLabels.hour(bucket.index, locale: locale)))
                                .accessibilityValue(Text("\(bucket.count.formatted()) messages"))
                        }
                        if let selectedHour, let bucket = report.hourlyActivity.first(where: { $0.index == selectedHour }) {
                            RuleMark(x: .value("Selected hour", bucket.index))
                                .foregroundStyle(.secondary.opacity(0.5))
                                .annotation(position: .top, overflowResolution: .init(x: .fit, y: .fit)) {
                                    PatternHoverAnnotation(title: ActivityDateLabels.hour(bucket.index, locale: locale), count: bucket.count)
                                }
                                .accessibilityHidden(true)
                        }
                    }
                    .chartXAxis { AxisMarks(values: [0, 6, 12, 18, 23]) { value in
                        AxisValueLabel { if let hour = value.as(Int.self) { Text(ActivityDateLabels.hour(hour, locale: locale)).font(.callout) } }
                    } }
                    .chartYAxis(.hidden).frame(height: 66)
                    .chartXSelection(value: $selectedHour)
                    .accessibilityLabel("Messages by hour")
                    .accessibilityValue(report.total == 0 ? "No messages" : "Busiest hour: \(peakHour)")
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("By weekday").foregroundStyle(.secondary)
                        Spacer()
                        Text(report.weekdayActivity.max(by: { $0.count < $1.count }).flatMap { $0.count > 0 ? $0.label : nil } ?? "—").fontWeight(.medium)
                    }.font(.callout)
                    Chart {
                        ForEach(report.weekdayActivity, id: \.index) { bucket in
                            BarMark(x: .value("Day", bucket.label), y: .value("Messages", bucket.count))
                                .foregroundStyle(bucket.count == report.weekdayActivity.map(\.count).max() && bucket.count > 0 ? RecountStyle.forest : RecountStyle.forest.opacity(contrast == .increased ? 0.85 : 0.6))
                                .cornerRadius(3)
                                .accessibilityLabel(Text(bucket.label))
                                .accessibilityValue(Text("\(bucket.count.formatted()) messages"))
                        }
                        if let selectedWeekday, let bucket = report.weekdayActivity.first(where: { $0.label == selectedWeekday }) {
                            RuleMark(x: .value("Selected weekday", bucket.label))
                                .foregroundStyle(.secondary.opacity(0.5))
                                .annotation(position: .top, overflowResolution: .init(x: .fit, y: .fit)) {
                                    PatternHoverAnnotation(title: bucket.label, count: bucket.count)
                                }
                                .accessibilityHidden(true)
                        }
                    }
                    .chartXAxis { AxisMarks { value in AxisValueLabel { if let label = value.as(String.self) { Text(String(label.prefix(3))).font(.callout) } } } }
                    .chartYAxis(.hidden).frame(height: 66)
                    .chartXSelection(value: $selectedWeekday)
                    .accessibilityLabel("Messages by weekday")
                    .accessibilityValue(report.total == 0 ? "No messages" : "\(report.total.formatted()) messages across the week")
                }
            }
        }
    }
    private var peakHour: String {
        guard let peak = report.hourlyActivity.max(by: { $0.count < $1.count }), peak.count > 0 else { return "—" }
        return ActivityDateLabels.hour(peak.index, locale: locale)
    }
}

private struct PatternHoverAnnotation: View {
    let title: String
    let count: Int
    var body: some View {
        VStack(spacing: 2) {
            Text(title).fontWeight(.semibold)
            Text("\(count.formatted()) messages").foregroundStyle(.secondary)
        }
        .font(.callout).fixedSize()
        .padding(6)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
        .allowsHitTesting(false)
    }
}

/// Hour and weekday totals for the bar charts above, summed from the punchcard.
private struct PatternBucket {
    let index: Int
    let label: String
    let count: Int
}

private extension StatisticsReport {
    var hourlyActivity: [PatternBucket] {
        var counts = Array(repeating: 0, count: 24)
        for cell in punchcard { counts[cell.hour] += cell.count }
        return counts.enumerated().map { PatternBucket(index: $0.offset, label: "", count: $0.element) }
    }

    /// Weekdays in the punchcard's order, which starts at the calendar's first weekday.
    var weekdayActivity: [PatternBucket] {
        let symbols = Calendar.autoupdatingCurrent.shortWeekdaySymbols
        return stride(from: 0, to: punchcard.count, by: 24).map { start in
            let weekday = punchcard[start].weekday
            return PatternBucket(index: weekday, label: symbols[weekday - 1],
                                 count: punchcard[start..<start + 24].map(\.count).reduce(0, +))
        }
    }
}

struct ConversationSplit: View {
    let report: StatisticsReport
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Direct messages & groups").font(.callout).foregroundStyle(.secondary)
            GeometryReader { geometry in
                let total = max(report.directCount + report.groupCount, 1)
                let spacing: CGFloat = report.directCount > 0 && report.groupCount > 0 ? 3 : 0
                HStack(spacing: spacing) {
                    if report.directCount > 0 {
                        Capsule().fill(RecountStyle.forest)
                            .frame(width: max(0, geometry.size.width - spacing) * Double(report.directCount) / Double(total))
                    }
                    if report.groupCount > 0 {
                        Capsule().fill(RecountStyle.received)
                            .frame(width: max(0, geometry.size.width - spacing) * Double(report.groupCount) / Double(total))
                    }
                }
                .frame(width: geometry.size.width, height: 6, alignment: .leading)
                .background(Capsule().fill(Color.primary.opacity(0.06)))
            }.frame(height: 6).accessibilityHidden(true)
            HStack {
                Label("\(percentage(report.directCount, of: report.total)) direct", systemImage: "person")
                Spacer()
                Label("\(percentage(report.groupCount, of: report.total)) groups", systemImage: "person.3")
            }.font(.callout).foregroundStyle(.secondary)
        }
        .statisticHover(title: "Direct messages and groups", lines: [
            "\(report.directCount.formatted()) direct messages · \(percentage(report.directCount, of: report.total))",
            "\(report.groupCount.formatted()) group messages · \(percentage(report.groupCount, of: report.total))"
        ])
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Direct messages and groups")
        .accessibilityValue("\(report.directCount.formatted()) direct messages, \(percentage(report.directCount, of: report.total)); \(report.groupCount.formatted()) group messages, \(percentage(report.groupCount, of: report.total))")
    }
}
