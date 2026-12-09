import SwiftUI
import RecountCore

struct HighlightsPanel: View {
    let store: AppStore
    let report: StatisticsReport

    var body: some View {
        if !report.highlights.isEmpty {
            Panel {
                VStack(alignment: .leading, spacing: 16) {
                    SectionHeading(title: "Highlights")
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 20, alignment: .topLeading),
                                        GridItem(.flexible(), alignment: .topLeading)], alignment: .leading, spacing: 16) {
                        ForEach(report.highlights) { highlight in
                            highlightView(highlight)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func highlightView(_ highlight: StatisticsHighlight) -> some View {
        let presentation = HighlightPresentation(highlight, calendar: store.calendar)
        if let targetID = highlight.targetID, highlight.kind == .topPerson || highlight.kind == .topGroup {
            Button {
                if highlight.kind == .topPerson { store.openPerson(targetID) }
                else { store.openGroup(targetID) }
            } label: {
                highlightContent(presentation, navigable: true)
            }
            .buttonStyle(.plain)
            .statisticHover(title: presentation.title, lines: [presentation.detail, "Included messages in this period"])
            .accessibilityLabel(presentation.title)
            .accessibilityValue(presentation.detail)
            .accessibilityHint("Show conversation statistics for this period")
        } else {
            highlightContent(presentation, navigable: false)
                .accessibilityElement(children: .combine)
        }
    }

    private func highlightContent(_ presentation: HighlightPresentation, navigable: Bool) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: presentation.symbol)
                .font(.callout.weight(.medium)).foregroundStyle(RecountStyle.forest)
                .frame(width: 29, height: 29)
                .background(RecountStyle.forest.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(presentation.category).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                Text(presentation.value).font(.title3.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                Text(presentation.detail).font(.callout).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if navigable {
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    .padding(.top, 4).accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

struct HighlightPresentation {
    let category: String
    let value: String
    let title: String
    let detail: String
    let symbol: String

    init(_ highlight: StatisticsHighlight, calendar: Calendar, locale: Locale = .autoupdatingCurrent) {
        switch highlight.kind {
        case .busiestMonth:
            let month = highlight.date.map {
                ActivityDateLabels.bucket($0, granularity: .month, calendar: calendar, includeYear: true, locale: locale)
            } ?? "A month"
            category = highlight.isTie ? "Busiest month · Tied" : "Busiest month"
            value = month
            title = highlight.isTie ? "\(month) tied for your busiest month" : "\(month) was your busiest month"
            detail = "\(highlight.count.formatted()) messages in the selected dates"
            symbol = "calendar"
        case .topPerson:
            let name = highlight.name ?? "A person"
            category = highlight.isTie ? "Top contact · Tied" : "Top contact"
            value = name
            title = highlight.isTie ? "\(name) tied for your top contact" : "\(name) was your top contact"
            detail = "\(highlight.count.formatted()) direct messages"
            symbol = "person.bubble"
        case .topGroup:
            let name = highlight.name ?? "A group"
            category = highlight.isTie ? "Most active group · Tied" : "Most active group"
            value = name
            title = highlight.isTie ? "\(name) tied for your most active group" : "\(name) was your most active group"
            detail = "\(highlight.count.formatted()) group messages"
            symbol = "person.3"
        case .activeDays:
            category = "Active days"
            value = "\(highlight.count.formatted()) \(highlight.count == 1 ? "day" : "days")"
            title = "Your conversations were active on \(value)"
            detail = "Days with sent or received messages"
            symbol = "bubble.left.and.bubble.right"
        }
    }
}

struct MonthlyTopContactsPanel: View {
    let store: AppStore
    let report: StatisticsReport
    @State private var selectedYear: Int?

    private var years: [Int] {
        Set(report.topContactsByMonth.map { store.calendar.component(.year, from: $0.date) }).sorted(by: >)
    }
    private var visibleYear: Int? {
        selectedYear.flatMap { years.contains($0) ? $0 : nil } ?? years.first
    }
    private var months: [MonthlyTopContact] {
        report.topContactsByMonth.filter { store.calendar.component(.year, from: $0.date) == visibleYear }
            .sorted { $0.date > $1.date }
    }

    var body: some View {
        Panel {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top) {
                    SectionHeading(title: "Top contact by month", subtitle: "Direct messages in this period")
                    Spacer(minLength: 8)
                    if years.count > 1 {
                        Picker("Year", selection: Binding(get: { visibleYear ?? 0 }, set: { selectedYear = $0 })) {
                            ForEach(years, id: \.self) { year in Text(String(year)).tag(year) }
                        }
                        .labelsHidden().fixedSize()
                        .accessibilityLabel("Year for top contact by month")
                    }
                }
                if months.isEmpty {
                    Text("No months in this period.").foregroundStyle(.secondary)
                } else {
                    VStack(spacing: 12) {
                        ForEach(months) { month in
                            monthRow(month)
                            if month.id != months.last?.id { Divider() }
                        }
                    }
                }
                Text("Monthly totals use only the selected dates. \(store.timezoneLabel).")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func monthRow(_ month: MonthlyTopContact) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(ActivityDateLabels.bucket(month.date, granularity: .month, calendar: store.calendar, includeYear: true))
                .font(.callout).foregroundStyle(.secondary)
                .frame(width: 106, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                .padding(.top, month.leaders.isEmpty ? 0 : 6)
            if month.leaders.isEmpty {
                Text("No direct messages").font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(month.leaders) { person in
                        Button { store.openPerson(person.id) } label: {
                            HStack(spacing: 8) {
                                Avatar(name: person.person.name, size: 28, photoData: store.contactPhoto(for: person.id))
                                Text(person.person.name).font(.body.weight(.medium)).lineLimit(2)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Text(person.total.formatted()).font(.callout.weight(.medium)).monospacedDigit()
                                Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                            }.contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .statisticHover(title: person.person.name, lines: [
                            "\(person.total.formatted()) direct messages this month",
                            "\(person.sent.formatted()) sent · \(person.received.formatted()) received",
                            month.leaders.count > 1 ? "Tied for most messages" : "Most direct messages this month"
                        ])
                        .accessibilityLabel("\(ActivityDateLabels.bucket(month.date, granularity: .month, calendar: store.calendar, includeYear: true)), \(person.person.name)")
                        .accessibilityValue("\(person.total.formatted()) direct messages\(month.leaders.count > 1 ? ", tied for most" : "")")
                        .accessibilityHint("Show conversation statistics for the selected period")
                    }
                    if month.leaders.count > 1 {
                        Text("Tied for most messages").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

enum EmojiDirection: String, CaseIterable, Identifiable {
    case all = "All", sent = "Sent", received = "Received"
    var id: Self { self }
    var color: Color {
        switch self { case .all: RecountStyle.forest; case .sent: RecountStyle.sent; case .received: RecountStyle.received }
    }
    func count(_ emoji: EmojiStatistics) -> Int {
        switch self { case .all: emoji.total; case .sent: emoji.sent; case .received: emoji.received }
    }
    func ranked(_ emojis: [EmojiStatistics]) -> [EmojiStatistics] {
        emojis.filter { count($0) > 0 }.sorted {
            count($0) == count($1) ? $0.emoji < $1.emoji : count($0) > count($1)
        }
    }
}

struct EmojiPanel: View {
    let store: AppStore
    let report: StatisticsReport
    var limit = 5
    @State private var direction: EmojiDirection = .all

    private var total: Int { report.emojis.reduce(0) { $0 + direction.count($1) } }
    private var emptyMessage: String {
        if report.total == 0 { return "No messages in this period." }
        if report.emojiAnalyzedMessages == 0 { return "No message text was available to analyze in this period." }
        switch direction {
        case .all: return "No emojis found in the analyzed messages."
        case .sent: return "No sent emojis found in the analyzed messages."
        case .received: return "No received emojis found in the analyzed messages."
        }
    }

    var body: some View {
        let ranked = direction.ranked(report.emojis)
        let maximum = max(ranked.first.map { direction.count($0) } ?? 1, 1)
        Panel {
            VStack(alignment: .leading, spacing: 16) {
                SectionHeading(title: "Most-used emojis", subtitle: "Occurrences in message text · This period")
                if report.emojiAnalysisEnabled {
                    Picker("Emoji direction", selection: $direction) {
                        ForEach(EmojiDirection.allCases) { value in Text(value.rawValue).tag(value) }
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 270)
                    if ranked.isEmpty {
                        Text(emptyMessage).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 100, alignment: .leading)
                    } else {
                        VStack(spacing: 14) {
                            ForEach(Array(ranked.prefix(limit))) { emoji in emojiRow(emoji, maximum: maximum) }
                        }
                        Text("\(total.formatted()) emoji uses · Showing \(min(limit, ranked.count)) of \(ranked.count.formatted()) emojis")
                            .font(.callout).foregroundStyle(.secondary)
                            .accessibilityLabel("\(total.formatted()) \(direction == .all ? "total" : direction.rawValue.lowercased()) emoji uses. Showing \(min(limit, ranked.count)) of \(ranked.count.formatted()) emojis.")
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Text analyzed in \(report.emojiAnalyzedMessages.formatted()) of \(report.total.formatted()) messages.")
                        if report.emojiUnavailableMessages > 0 {
                            Text("Text unavailable in \(report.emojiUnavailableMessages.formatted()) messages; those emojis are not included.")
                        }
                        Text("Formatted text is not analyzed, so rankings may be incomplete.")
                        Text("Repeated emojis count separately. Reactions are excluded.")
                    }
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        Image(systemName: "face.smiling").font(.system(size: 28)).foregroundStyle(RecountStyle.forest).accessibilityHidden(true)
                        Text("Enable emoji analysis when importing. Text is processed locally; only emoji counts are kept.")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        Button("Set Up Emoji Analysis…") { store.showImport = true }
                            .disabled(store.isImporting)
                    }
                    .padding(.vertical, 6)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func emojiRow(_ emoji: EmojiStatistics, maximum: Int) -> some View {
        HStack(spacing: 12) {
            Text(emoji.emoji).font(.system(size: 27)).frame(width: 38)
            Gauge(value: Double(direction.count(emoji)), in: 0...Double(maximum)) { EmptyView() }
                .gaugeStyle(.linearCapacity)
                .controlSize(.mini)
                .tint(direction.color)
                .accessibilityHidden(true)
            Text(direction.count(emoji).formatted()).font(.body.weight(.medium)).monospacedDigit()
                .frame(minWidth: 40, alignment: .trailing)
        }
        .statisticHover(title: emoji.emoji, lines: ["\(emoji.total.formatted()) uses", "\(emoji.sent.formatted()) sent · \(emoji.received.formatted()) received"])
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(emoji.emoji)
        .accessibilityValue("\(direction.count(emoji).formatted()) \(direction == .all ? "total" : direction.rawValue.lowercased()) uses; \(emoji.sent.formatted()) sent and \(emoji.received.formatted()) received")
    }
}
