import RecountCore
import SwiftUI

struct OverviewPage: View {
    let store: AppStore

    var body: some View {
        ReportScroll(anchor: store.isCalculating ? nil : "overview") {
            if let report = store.overviewReport {
                PageSection(title: "Summary") {
                    Summary(report: report, stats: [
                        StatView(title: "Active days", value: report.activeDays.formatted(),
                                 detail: "of \(report.periodDays.formatted()) days"),
                        StatView(title: "Per active day", value: report.perActiveDay, detail: "messages on average"),
                        StatView(title: "Conversations you started", value: report.dynamics.startShare,
                                 detail: report.dynamics.sessions > 0
                                    ? "\(report.dynamics.startedByMe.formatted()) of \(report.dynamics.sessions.formatted())" : nil)
                    ])
                    ActivityChart(report: report, calendar: store.calendar)
                    Highlights(store: store, report: report)
                }
                PageSection(title: "People") {
                    Columns {
                        TopPeople(store: store)
                    } trailing: {
                        if let movers = report.movers, !movers.rising.isEmpty || !movers.falling.isEmpty {
                            MoversSection(store: store, movers: movers)
                        }
                    }
                    MonthlyLeaders(store: store, months: report.topContactsByMonth)
                }
                .id("people")
                PageSection(title: "Habits") {
                    ReportSection(title: "When you text") {
                        Punchcard(cells: report.punchcard, calendar: store.calendar)
                    }
                    .id("punchcard")
                    ReactionsCard(store: store, summary: report.reactionSummary).id("reactions")
                    EmojiSection(report: report)
                }
                .id("habits")
                if !report.drifted.isEmpty {
                    AllTimeSection { DriftedSection(store: store, people: report.drifted).id("drifted") }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 300)
            }
        }
        .navigationTitle("Overview")
        .navigationSubtitle(store.periodDescription ?? "")
    }
}

/// The scrolling page every report uses. DEBUG builds scroll to `-RecountScrollTo <id>` for screenshots.
struct ReportScroll<Content: View>: View {
    var anchor: String? = nil
    @ViewBuilder var content: Content

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) { content }
                    .padding(.horizontal, 28)
                    .padding(.vertical, 24)
                    .frame(maxWidth: 1100)
                    .frame(maxWidth: .infinity)
            }
            #if DEBUG
            .task(id: anchor) {
                guard anchor != nil, let target = UserDefaults.standard.string(forKey: "RecountScrollTo") else { return }
                try? await Task.sleep(for: .milliseconds(300))
                proxy.scrollTo(target, anchor: .top)
            }
            #endif
        }
    }
}

/// Two sections side by side when the window is wide enough, stacked when it isn't.
struct Columns<Leading: View, Trailing: View>: View {
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 16) {
                leading.frame(minWidth: 340, maxWidth: .infinity)
                trailing.frame(minWidth: 340, maxWidth: .infinity)
            }
            VStack(spacing: 16) {
                leading
                trailing
            }
        }
    }
}

private struct Highlights: View {
    let store: AppStore
    let report: StatisticsReport

    var body: some View {
        if !report.highlights.isEmpty {
            ReportSection(title: "Highlights") {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(report.highlights.enumerated()), id: \.element) { index, highlight in
                        if index > 0 { Divider().padding(.leading, 34) }
                        row(highlight)
                    }
                }
            }
        }
    }

    @ViewBuilder private func row(_ highlight: StatisticsHighlight) -> some View {
        let label = HStack(spacing: 12) {
            Image(systemName: highlight.symbol)
                .foregroundStyle(.tint)
                .frame(width: 22)
            Text(highlight.sentence(calendar: store.calendar, name: name))
                .frame(maxWidth: .infinity, alignment: .leading)
            if highlight.subject != nil {
                Image(systemName: "chevron.forward").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 9)
        .contentShape(.rect)
        if let subject = highlight.subject {
            Button { store.open(subject) } label: { label }.buttonStyle(.plain)
        } else {
            label.accessibilityElement(children: .combine)
        }
    }

    private func name(_ id: String) -> String {
        store.person(id)?.name ?? store.group(id)?.name ?? "Someone"
    }
}

private struct TopPeople: View {
    let store: AppStore

    var body: some View {
        ReportSection(title: "Top people") {
            Button("Show All") { store.section = .people }.buttonStyle(.link)
        } content: {
            if store.people.isEmpty {
                Text("No direct messages in this period.").foregroundStyle(.secondary)
            } else {
                VStack(spacing: 4) {
                    ForEach(store.topPeople) { row($0) }
                }
            }
        }
    }

    private func row(_ person: PersonStatistics) -> some View {
        Button { store.open(.person(person.id)) } label: {
            HStack(spacing: 12) {
                Avatar(name: person.person.name, size: 32, photo: store.contactPhoto(for: person.id))
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(person.person.name).lineLimit(1)
                        Spacer()
                        Text(person.total.formatted()).monospacedDigit().foregroundStyle(.secondary)
                    }
                    SplitBar(leading: person.sent, trailing: person.received, height: 5)
                }
            }
            .padding(.vertical, 5)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help("\(person.sent.formatted()) sent, \(person.received.formatted()) received")
        .accessibilityLabel(person.person.name)
        .accessibilityValue("\(person.total.formatted()) messages")
    }
}

private struct MoversSection: View {
    let store: AppStore
    let movers: Movers

    var body: some View {
        ReportSection(title: "Changes", subtitle: "Compared with the previous period") {
            VStack(alignment: .leading, spacing: 14) {
                if !movers.rising.isEmpty { group("Talking more", movers.rising) }
                if !movers.falling.isEmpty { group("Talking less", movers.falling) }
            }
        }
    }

    private func group(_ title: String, _ movers: [Mover]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
            ForEach(movers) { mover in
                let name = store.person(mover.personID)?.name ?? "Unknown sender"
                Button { store.open(.person(mover.personID)) } label: {
                    HStack(spacing: 12) {
                        Avatar(name: name, size: 28, photo: store.contactPhoto(for: mover.personID))
                        Text(name).lineLimit(1)
                        Spacer()
                        Text(mover.change, format: .number.sign(strategy: .always()))
                            .monospacedDigit()
                            .foregroundStyle(mover.change > 0 ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    }
                    .padding(.vertical, 3)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help("\(mover.previous.formatted()) then, \(mover.current.formatted()) now")
            }
        }
    }
}

/// People you used to text often who have gone quiet, measured at the import.
private struct DriftedSection: View {
    let store: AppStore
    let people: [DriftedPerson]

    var body: some View {
        let asOf = store.dataset.map { DateLabels.day($0.importedAt, calendar: store.calendar, includeYear: true) }
        ReportSection(title: "Drifted apart", subtitle: asOf.map { "As of \($0)" }) {
            VStack(spacing: 4) {
                ForEach(people) { row($0) }
            }
        }
    }

    private func row(_ drifted: DriftedPerson) -> some View {
        let name = store.person(drifted.personID)?.name ?? "Unknown sender"
        return Button { store.open(.person(drifted.personID)) } label: {
            HStack(spacing: 12) {
                Avatar(name: name, size: 32, photo: store.contactPhoto(for: drifted.personID))
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).lineLimit(1)
                    Text("Last message \(drifted.lastMessage, format: .relative(presentation: .named))")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Text("Previously \(drifted.earlierMonthlyAverage.formatted(.number.precision(.fractionLength(0)))) messages per month")
                    .monospacedDigit().foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help("\(plural(drifted.earlierCount, "message")) in the year before the last \(DriftedPerson.recentDays) days, \(drifted.recentCount.formatted()) since")
        .accessibilityLabel(name)
    }
}

private struct MonthlyLeaders: View {
    let store: AppStore
    let months: [MonthlyTopContact]
    @State private var year: Int?

    private var years: [Int] {
        Set(months.map { store.calendar.component(.year, from: $0.date) }).sorted(by: >)
    }

    var body: some View {
        let shownYear = year.flatMap { years.contains($0) ? $0 : nil } ?? years.first
        let shown = months.filter { store.calendar.component(.year, from: $0.date) == shownYear }
        ReportSection(title: "Top person by month") {
            if years.count > 1 {
                Picker("Year", selection: Binding { shownYear ?? 0 } set: { year = $0 }) {
                    ForEach(years, id: \.self) { Text(String($0)).tag($0) }
                }
                .labelsHidden().fixedSize()
            }
        } content: {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12, alignment: .leading)], spacing: 14) {
                ForEach(shown) { cell($0) }
            }
        }
    }

    @ViewBuilder private func cell(_ month: MonthlyTopContact) -> some View {
        let title = DateLabels.month(month.date, calendar: store.calendar)
        if let leader = month.leaders.first {
            Button { store.open(.person(leader.id)) } label: {
                HStack(spacing: 8) {
                    Avatar(name: leader.person.name, size: 26, photo: store.contactPhoto(for: leader.id))
                    VStack(alignment: .leading, spacing: 0) {
                        Text(title).font(.caption).foregroundStyle(.secondary)
                        Text(month.leaders.count > 1 ? "\(leader.person.name) +\(month.leaders.count - 1)" : leader.person.name)
                            .font(.callout).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help(month.leaders.map(\.person.name).formatted(.list(type: .and)) + ", \(plural(leader.total, "message"))")
        } else {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.caption).foregroundStyle(.secondary)
                Text("No messages").font(.callout).foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct EmojiSection: View {
    let report: StatisticsReport
    var limit = 24

    var body: some View {
        ReportSection(title: "Emoji") {
            if !report.emojiAnalysisEnabled {
                HStack {
                    Text("Emoji counting is off.").foregroundStyle(.secondary)
                    SettingsLink { Text("Settings…") }.buttonStyle(.link)
                }
            } else if report.emojis.isEmpty {
                Text("No emoji in this period.").foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 52), spacing: 6)], spacing: 10) {
                    ForEach(report.emojis.prefix(limit)) { emoji in
                        VStack(spacing: 2) {
                            Text(emoji.emoji).font(.system(size: 30))
                            Text(emoji.total.formatted(.number.notation(.compactName)))
                                .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                        }
                        .help("\(emoji.sent.formatted()) sent, \(emoji.received.formatted()) received")
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }
}
