import Charts
import RecountCore
import SwiftUI

/// One person's direct messages, or one group's messages.
struct ConversationPage: View {
    let store: AppStore
    let scope: StatisticsScope
    @State private var isRenaming = false
    @State private var newName = ""
    @Environment(\.undoManager) private var undoManager

    private var person: Person? { if case .person(let id) = scope { store.person(id) } else { nil } }
    private var group: Conversation? { if case .group(let id) = scope { store.group(id) } else { nil } }
    private var name: String { person?.name ?? group?.name ?? "" }
    /// What the page calls the other side: the person's first name, or "Others" in a group.
    private var them: String {
        guard let person else { return "Others" }
        return person.displayName?.split(separator: " ").first.map(String.init) ?? "Them"
    }

    var body: some View {
        let report = store.report(for: scope)
        ReportScroll(anchor: report == nil ? nil : "conversation") {
            header
            if store.isHidden(scope) { hiddenNotice }
            if let report {
                Summary(report: report, sentTitle: "You", receivedTitle: them, stats: stats(report))
                ActivityChart(report: report, calendar: store.calendar)
                if group != nil {
                    Columns {
                        Participants(store: store, report: report)
                    } trailing: {
                        dynamics(report)
                    }
                    ReportSection(title: "When the group talks") {
                        Punchcard(cells: report.punchcard, calendar: store.calendar)
                    }
                } else {
                    dynamics(report)
                }
                ConversationReactions(store: store, summary: report.reactionSummary, them: them).id("reactions")
                Columns {
                    WordCount(store: store, scope: scope, them: them)
                } trailing: {
                    EmojiSection(report: report, limit: 18)
                }
                .id("words")
                if let history = report.history {
                    AllTimeSection { PersonHistorySection(history: history, calendar: store.calendar).id("history") }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 300)
            }
        }
        .task(id: store.revision) { await store.loadReport(for: scope) }
        .navigationTitle(name)
        .navigationSubtitle(store.periodDescription ?? "")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu("Actions", systemImage: "ellipsis") {
                    Button("Rename…") {
                        newName = store.label(for: scope) ?? ""
                        isRenaming = true
                    }
                    if case .person(let id) = scope, let separate = store.showsAddressesSeparately(id) {
                        Button(separate ? "Combine Addresses" : "Show Addresses Separately") {
                            store.setAddressesSeparate(!separate, for: id, undoManager: undoManager)
                        }
                    }
                    Divider()
                    Button(store.isHidden(scope) ? "Show in Statistics" : "Hide from Statistics") {
                        store.setHidden(!store.isHidden(scope), scope, undoManager: undoManager)
                    }
                }
                .menuIndicator(.hidden)
            }
        }
        .alert("Rename \(group == nil ? "Person" : "Group")", isPresented: $isRenaming) {
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Rename") { store.setLabel(newName, for: scope) }.keyboardShortcut(.defaultAction)
        } message: {
            Text("The new name appears only in Recount. Leave it empty to use the original name.")
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            if let person {
                Avatar(name: person.name, size: 52, photo: store.contactPhoto(for: person.id))
            } else {
                Avatar(name: name, size: 52, isGroup: true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.title.weight(.semibold)).textSelection(.enabled)
                subtitle.foregroundStyle(.secondary).textSelection(.enabled)
            }
        }
    }

    @ViewBuilder private var subtitle: some View {
        if let group {
            Text("\(group.participantIDs.count + 1) people, including you")
        } else if let person, let summary = person.addressSummary {
            ViewThatFits(in: .horizontal) {
                Text(person.shownAddresses.joined(separator: " · "))
                Text(summary).help(person.shownAddresses.joined(separator: "\n"))
            }
        } else {
            Text("Direct messages")
        }
    }

    private var hiddenNotice: some View {
        HStack {
            Label(group == nil ? "Direct messages with \(name) are hidden from statistics."
                  : "This group is hidden from statistics.", systemImage: "eye.slash")
            Spacer()
            Button("Show") { store.setHidden(false, scope, undoManager: undoManager) }
        }
        .padding(12)
        .background(.fill.quinary, in: .rect(cornerRadius: 12, style: .continuous))
    }

    private func stats(_ report: StatisticsReport) -> [StatView] {
        let activeDays = StatView(title: "Active days", value: report.activeDays.formatted(),
                                  detail: "of \(report.periodDays.formatted()) days")
        if group != nil {
            return [activeDays,
                    StatView(title: "Per active day", value: report.perActiveDay, detail: "messages on average"),
                    StatView(title: "Your share", value: share(report.sent, of: report.total), detail: "of the messages")]
        }
        return [activeDays,
                StatView(title: "Days you both texted", value: report.bothSentDays.formatted(),
                         detail: "of \(report.activeDays.formatted()) active days"),
                StatView(title: "Share of direct messages",
                         value: report.directShare.map { $0.formatted(.percent.precision(.fractionLength(0))) } ?? "None")]
    }

    private func dynamics(_ report: StatisticsReport) -> some View {
        let dynamics = report.dynamics
        return ReportSection(title: group == nil ? "How you talk" : "How the group talks") {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Who starts conversations").font(.subheadline).foregroundStyle(.secondary)
                    DirectionSplit(leading: dynamics.startedByMe, trailing: dynamics.startedByOthers,
                                   leadingTitle: "You", trailingTitle: them, showsShares: true)
                }
                Grid(alignment: .topLeading, horizontalSpacing: 24, verticalSpacing: 16) {
                    if group == nil {
                        GridRow {
                            StatView(title: "Your median reply time", value: dynamics.myReplies?.text ?? "No replies",
                                     detail: sampleNote(dynamics.myReplies))
                            StatView(title: "Their median reply time", value: dynamics.theirReplies?.text ?? "No replies",
                                     detail: sampleNote(dynamics.theirReplies))
                        }
                    }
                    GridRow {
                        StatView(title: "Longest streak", value: dynamics.longestStreak.map { plural($0.days, "day") } ?? "None",
                                 detail: dynamics.longestStreak.map {
                                     "from \(DateLabels.day($0.start, calendar: store.calendar, includeYear: false))"
                                 })
                        StatView(title: "Busiest hour", value: report.busiestHour.map { DateLabels.hour($0) } ?? "None")
                    }
                }
            }
        }
    }

    /// Says how few replies a typical time rests on, when there are only a few.
    private func sampleNote(_ replies: ReplyTime?) -> String? {
        guard let replies, replies.samples < 10 else { return nil }
        return "from \(plural(replies.samples, "reply", "replies"))"
    }

    private func share(_ part: Int, of whole: Int) -> String {
        whole == 0 ? "None" : (Double(part) / Double(whole)).formatted(.percent.precision(.fractionLength(0)))
    }
}

/// Messages per sender in a group, with my bar in the accent color.
private struct Participants: View {
    let store: AppStore
    let report: StatisticsReport

    var body: some View {
        let participants = Array(report.participants.prefix(12))
        let most = Double(max(participants.map(\.count).max() ?? 0, 1))
        ReportSection(title: "Who writes", subtitle: report.participants.count > 12 ? "Top 12 of \(report.participants.count)" : nil) {
            VStack(spacing: 12) {
                ForEach(participants) { participant in
                    VStack(spacing: 5) {
                        HStack {
                            Text(store.participantName(participant)).lineLimit(1)
                            Spacer()
                            Text(participant.count.formatted()).monospacedDigit().foregroundStyle(.secondary)
                        }
                        Meter(fraction: Double(participant.count) / most, isEmphasized: participant.isMe)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

/// Counts one word in this conversation's text, for the selected period.
private struct WordCount: View {
    let store: AppStore
    let scope: StatisticsScope
    let them: String
    @State private var query = ""
    @State private var phase = Phase.idle

    private enum Phase {
        case idle
        case counting(String)
        case counted(WordSearchResult)
        case failed(String)

        /// The word being counted. It goes back to nil when a count ends, so the same word can be counted again.
        var pendingWord: String? { if case .counting(let word) = self { word } else { nil } }
    }

    var body: some View {
        ReportSection(title: "Word count") {
            if store.isSample {
                Text("Sample data has no message text.").foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        TextField("Word", text: $query, prompt: Text("Type a word"))
                            .textFieldStyle(.roundedBorder)
                            .onSubmit(count)
                        Button("Count", action: count)
                            .disabled(query.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    resultView
                }
            }
        }
        .onChange(of: query) { phase = .idle }
        .task(id: phase.pendingWord) {
            guard let word = phase.pendingWord else { return }
            let ended: Phase
            do {
                ended = .counted(try await store.countWord(word, for: scope))
            } catch is CancellationError {
                ended = .idle
            } catch {
                ended = .failed(errorMessage(error))
            }
            if !Task.isCancelled { phase = ended }
        }
    }

    @ViewBuilder private var resultView: some View {
        switch phase {
        case .counted(let counted):
            VStack(alignment: .leading, spacing: 4) {
                Text("“\(counted.word)” appears \(plural(counted.totalOccurrences, "time")) in \(plural(counted.matchingMessages, "message")).")
                Text("You \(counted.sentOccurrences.formatted()), \(them) \(counted.receivedOccurrences.formatted())")
                    .foregroundStyle(.secondary).monospacedDigit()
                if counted.unavailableMessages > 0 {
                    Text("\(plural(counted.unavailableMessages, "message")) had no text to search.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .textSelection(.enabled)
        case .failed(let message):
            Text(message).foregroundStyle(.secondary)
        case .counting:
            ProgressView().controlSize(.small)
        case .idle:
            Text("Matches whole words, ignoring case.").font(.callout).foregroundStyle(.secondary)
        }
    }

    private func count() {
        let word = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty else { return }
        phase = .counting(word)
    }
}
