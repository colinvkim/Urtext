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
    private var them: String { person == nil ? "Others" : firstName ?? "Them" }
    private var firstName: String? { person?.displayName?.split(separator: " ").first.map(String.init) }
    private var names: DirectionNames { DirectionNames(sent: "You", received: them) }
    private var theirReplyTitle: String { "\(firstName.map { "\($0)’s" } ?? "Their") median reply time" }

    var body: some View {
        let report = store.report(for: scope)
        ReportScroll {
            header
            if store.isHidden(scope) { hiddenNotice }
            if let report, report.total == 0 {
                // Nothing is counted while hidden, so the notice above says enough.
                if !store.isHidden(scope) { noMessages(since: report.lastMessage) }
                if !report.reactionSummary.isEmpty { reactions(report) }
                history(report)
            } else if let report {
                Summary(report: report, calendar: store.calendar, names: names, stats: stats(report))
                ActivityChart(report: report, calendar: store.calendar, names: names)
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
                reactions(report)
                AttachmentsCard(store: store, summary: report.attachments, names: names)
                Columns {
                    WordCount(store: store, scope: scope, them: them)
                } trailing: {
                    EmojiSection(store: store, report: report, limit: 18)
                }
                history(report)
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

    /// Stands in for the page's numbers when the period has none. The last message may be before or after it.
    private func noMessages(since lastMessage: Date?) -> some View {
        ContentUnavailableView {
            Label(lastMessage == nil && group == nil ? "No direct messages" : "No messages in this period",
                  systemImage: "bubble.left.and.bubble.right")
        } description: {
            if let lastMessage {
                Text("The last one was on \(DateLabels.day(lastMessage, calendar: store.calendar, includeYear: true)).")
            } else if group == nil {
                Text("Messages in groups aren’t counted here.")
            }
        } actions: {
            if lastMessage != nil && store.preset != .allTime {
                Button("Show All Time") { store.choose(.allTime) }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func reactions(_ report: StatisticsReport) -> some View {
        ConversationReactions(store: store, summary: report.reactionSummary, them: them)
    }

    @ViewBuilder private func history(_ report: StatisticsReport) -> some View {
        if let history = report.history {
            AllTimeSection {
                PersonHistorySection(history: history, calendar: store.calendar, names: names, theirReplyTitle: theirReplyTitle)
            }
        }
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
                         value: report.directShare?.wholePercent ?? "None")]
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
                            StatView(title: theirReplyTitle, value: dynamics.theirReplies?.text ?? "No replies",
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
                    if group == nil {
                        GridRow {
                            StatView(title: "Messages you edited", value: dynamics.editedByMe.formatted())
                            StatView(title: "Messages \(firstName ?? "they") edited", value: dynamics.editedByOthers.formatted())
                        }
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
        whole == 0 ? "None" : (Double(part) / Double(whole)).wholePercent
    }
}

/// Messages per sender in a group, with my bar in the accent color.
private struct Participants: View {
    let store: AppStore
    let report: StatisticsReport

    var body: some View {
        let participants = Array(report.participants.prefix(12))
        ReportSection(title: "Who writes", subtitle: report.participants.count > 12 ? "Top 12 of \(report.participants.count)" : nil) {
            VStack(spacing: 12) {
                ParticipantMeters(store: store, participants: participants)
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
