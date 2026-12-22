import UrtextCore
import SwiftUI

struct OverviewPage: View {
    let store: AppStore

    var body: some View {
        ReportScroll {
            if let report = store.overviewReport {
                if report.total == 0 {
                    noMessages
                    if !report.reactionSummary.isEmpty { reactions(report) }
                } else {
                    PageSection(title: .summary) {
                        Summary(report: report, calendar: store.calendar, stats: [
                            StatView(title: .activeDays, value: report.activeDays.formatted(),
                                     detail: .ofDays(count: report.periodDays)),
                            StatView(title: .perActiveDay, value: report.perActiveDay, detail: .messagesOnAverage),
                            StatView(title: .conversationsYouStarted, value: report.dynamics.startShare,
                                     detail: report.dynamics.sessions > 0
                                        ? .partOfTotal(part: report.dynamics.startedByMe, total: report.dynamics.sessions) : nil)
                        ])
                        ActivityChart(report: report, calendar: store.calendar)
                        Highlights(store: store, report: report)
                    }
                    PageSection(title: .people) {
                        Columns {
                            TopPeople(store: store)
                        } trailing: {
                            if let movers = report.movers, !movers.rising.isEmpty || !movers.falling.isEmpty {
                                MoversSection(store: store, movers: movers, comparison: report.comparison)
                            }
                        }
                        MonthlyLeaders(store: store, months: report.topContactsByMonth)
                    }
                    PageSection(title: .habits) {
                        ReportSection(title: .whenYouMessage) {
                            Punchcard(cells: report.punchcard, calendar: store.calendar)
                        }
                        reactions(report)
                        AttachmentsCard(store: store, summary: report.attachments, subtitle: .includingGroups)
                        EmojiSection(store: store, report: report)
                    }
                }
                if !report.drifted.isEmpty {
                    AllTimeSection { DriftedSection(store: store, people: report.drifted) }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 300)
            }
        }
        .defaultScrollAnchor(showsOnlyNoMessages ? .center : .top, for: .alignment)
        .navigationTitle(.overview)
        .navigationSubtitle(store.periodDescription ?? "")
    }

    private var showsOnlyNoMessages: Bool {
        guard let report = store.overviewReport else { return false }
        return report.total == 0 && report.reactionSummary.isEmpty && report.drifted.isEmpty
    }

    private var noMessages: some View {
        ContentUnavailableView {
            Label(store.displayedPreset == .allTime ? .noMessagesTitle : .noMessagesInPeriod,
                  systemImage: "bubble.left.and.bubble.right")
        } actions: {
            if store.displayedPreset != .allTime {
                Button(.showAllTime) { store.choose(.allTime) }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func reactions(_ report: StatisticsReport) -> some View {
        ReactionsCard(store: store, summary: report.reactionSummary)
    }
}

struct ReportScroll<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) { content }
                .padding(.horizontal, 28)
                .padding(.vertical, 24)
                .frame(maxWidth: 1100)
                .frame(maxWidth: .infinity)
        }
    }
}

struct Columns<Leading: View, Trailing: View>: View {
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 16) {
                leading.frame(minWidth: 340, maxWidth: .infinity)
                trailing.frame(minWidth: 340, maxWidth: .infinity)
            }
            .fixedSize(horizontal: false, vertical: true)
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
            ReportSection(title: .highlights) {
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
            Button { store.open(subject) } label: { label }.buttonStyle(.row)
        } else {
            label.accessibilityElement(children: .combine)
        }
    }

    private func name(_ id: String) -> String {
        store.person(id)?.name ?? store.group(id)?.name ?? String(localized: .someone)
    }
}

private struct TopPeople: View {
    let store: AppStore

    var body: some View {
        ReportSection(title: .topPeople) {
            Button(.showAllPeople) { store.navigation.section = .people }.buttonStyle(.link)
        } content: {
            if store.people.isEmpty {
                Text(.noDirectMessagesInPeriod).foregroundStyle(.secondary)
            } else {
                VStack(spacing: 4) {
                    ForEach(store.topPeople) { row($0) }
                }
            }
        }
    }

    private func row(_ person: PersonStatistics) -> some View {
        PersonButton(store: store, personID: person.id, verticalPadding: 5) { name in
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline) {
                    Text(name).lineLimit(1)
                    Spacer()
                    Text(person.total.formatted()).monospacedDigit().foregroundStyle(.secondary)
                }
                SplitBar(leading: person.sent, trailing: person.received, height: 5, scale: store.topPeople.first?.total)
            }
        }
        .help(.directionCounts(sent: person.sent, received: person.received))
        .accessibilityLabel(person.person.name)
        .accessibilityValue(.messageCount(count: person.total))
    }
}

private struct MoversSection: View {
    let store: AppStore
    let movers: Movers
    let comparison: PeriodComparison

    private var subtitle: LocalizedStringResource? {
        guard case .available(_, let range) = comparison else { return nil }
        return .comparedWith(dates: DateLabels.range(range, calendar: store.calendar))
    }

    var body: some View {
        ReportSection(title: .changes, subtitle: subtitle) {
            VStack(alignment: .leading, spacing: 14) {
                if !movers.rising.isEmpty { group(.talkingMore, movers.rising) }
                if !movers.falling.isEmpty { group(.talkingLess, movers.falling) }
            }
        }
    }

    private func group(_ title: LocalizedStringResource, _ movers: [Mover]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
            ForEach(movers) { mover in
                PersonButton(store: store, personID: mover.personID, avatarSize: 28, verticalPadding: 3) { name in
                    Text(name).lineLimit(1)
                    Spacer()
                    Text(mover.change, format: .number.sign(strategy: .always()))
                        .monospacedDigit()
                        .foregroundStyle(mover.change > 0 ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                }
                .help(.thenAndNow(previous: mover.previous, current: mover.current))
            }
        }
    }
}

private struct DriftedSection: View {
    let store: AppStore
    let people: [DriftedPerson]

    var body: some View {
        let asOf = store.dataset.map { DateLabels.day($0.importedAt, calendar: store.calendar, includeYear: true) }
        ReportSection(title: .driftedApart, subtitle: asOf.map { .asOf(day: $0) },
                      titleHelp: .driftedHelp(days: DriftedPerson.recentDays)) {
            VStack(spacing: 4) {
                ForEach(people) { row($0) }
            }
        }
    }

    private func row(_ drifted: DriftedPerson) -> some View {
        PersonButton(store: store, personID: drifted.personID, verticalPadding: 4) { name in
            VStack(alignment: .leading, spacing: 1) {
                Text(name).lineLimit(1)
                Text(.lastMessageWhen(when: DateLabels.relative(drifted.lastMessage, calendar: store.calendar)))
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Text(.previouslyPerMonth(count: Int(drifted.earlierMonthlyAverage.rounded(.toNearestOrEven))))
                .monospacedDigit().foregroundStyle(.secondary)
        }
        .help(.driftedTooltip(earlier: drifted.earlierCount, days: DriftedPerson.recentDays, recent: drifted.recentCount))
        .accessibilityLabel(store.personName(drifted.personID))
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
        let shownYear = YearPicker.shown(year, in: years)
        let shown = months.filter { store.calendar.component(.year, from: $0.date) == shownYear }
        ReportSection(title: .topPersonByMonth, subtitle: .mostDirectMessagesByMonth) {
            if years.count > 1 { YearPicker(years: years, year: $year) }
        } content: {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12, alignment: .leading)], spacing: 6) {
                ForEach(shown) { cell($0) }
            }
        }
    }

    @ViewBuilder private func cell(_ month: MonthlyTopContact) -> some View {
        let title = DateLabels.month(month.date, calendar: store.calendar)
        if let leader = month.leaders.first {
            let names = month.leaders.map(\.person.name).formatted(.list(type: .and))
            PersonButton(store: store, personID: leader.id, avatarSize: 26, spacing: 8, verticalPadding: 4) { name in
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: "\(title) · \(leader.total.formatted())").font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    Text(verbatim: month.leaders.count > 1 ? "\(name) +\((month.leaders.count - 1).formatted())" : name)
                        .font(.callout).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .help(.monthLeadersTooltip(names: names, messages: leader.total))
            .accessibilityLabel(.monthLeaders(month: title, names: names))
            .accessibilityValue(.messageCount(count: leader.total))
        } else {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.caption).foregroundStyle(.secondary)
                Text(.noMessagesTitle).font(.callout).foregroundStyle(.tertiary)
            }
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct EmojiSection: View {
    let store: AppStore
    let report: StatisticsReport
    var limit = 24

    var body: some View {
        let source = store.navigation.emojiSource
        let emojis = report.emojis(for: source)
        ReportSection(title: .emoji) {
            if !report.emojis.isEmpty {
                Picker(.emojiFilter, selection: Bindable(store.navigation).emojiSource) {
                    Text(.emojiAll).tag(EmojiSource.all)
                    Text(.sent).tag(EmojiSource.sent)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
        } content: {
            if report.total > 0 && report.emojiAnalyzedMessages == 0 {
                Text(.noMessageText).foregroundStyle(.secondary)
            } else if report.emojis.isEmpty {
                Text(.noEmoji).foregroundStyle(.secondary)
            } else if emojis.isEmpty {
                Text(.noEmojiSent).foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 52), spacing: 6)], spacing: 10) {
                    ForEach(emojis.prefix(limit)) { emoji in
                        VStack(spacing: 2) {
                            Text(emoji.emoji).font(.system(size: 30))
                            Text(emoji.count(for: source).formatted(.number.notation(.compactName)))
                                .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                        }
                        .help(.directionCounts(sent: emoji.sent, received: emoji.received))
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }
}
