import Charts
import UrtextCore
import SwiftUI

struct ConversationPage: View {
    let store: AppStore
    let scope: StatisticsScope
    @State private var isRenaming = false
    @State private var newName = ""
    @Environment(\.undoManager) private var undoManager

    private var person: Person? { if case .person(let id) = scope { store.person(id) } else { nil } }
    private var group: Conversation? { if case .group(let id) = scope { store.group(id) } else { nil } }
    private var name: String { person?.name ?? group?.name ?? "" }
    private var them: String { person == nil ? String(localized: .others) : firstName ?? String(localized: .them) }
    private var firstName: String? { person?.displayName?.split(separator: " ").first.map(String.init) }
    private var names: DirectionNames { DirectionNames(sent: String(localized: .you), received: them) }
    private var theirReplyTitle: LocalizedStringResource { firstName.map { .namedReplyTime(name: $0) } ?? .theirReplyTime }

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
                    ReportSection(title: .whenGroupTalks) {
                        Punchcard(cells: report.punchcard, calendar: store.calendar)
                    }
                } else {
                    dynamics(report)
                }
                reactions(report)
                AttachmentsCard(store: store, summary: report.attachments, names: names)
                Columns {
                    WordCount(store: store, scope: scope, names: names)
                        .id(store.revision)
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
                Menu(.actions, systemImage: "ellipsis") {
                    Button(.rename) {
                        newName = store.label(for: scope) ?? ""
                        isRenaming = true
                    }
                    if case .person(let id) = scope, let separate = store.showsAddressesSeparately(id) {
                        Button(separate ? .combineAddresses : .showAddressesSeparately) {
                            store.setAddressesSeparate(!separate, for: id, undoManager: undoManager)
                        }
                    }
                    Divider()
                    Button(store.isHidden(scope) ? .showInStatistics : .hideFromStatistics) {
                        store.setHidden(!store.isHidden(scope), scope, undoManager: undoManager)
                    }
                }
                .menuIndicator(.hidden)
            }
        }
        .alert(group == nil ? .renamePerson : .renameGroup, isPresented: $isRenaming) {
            TextField(.nameField, text: $newName)
            Button(.cancel, role: .cancel) {}
            Button(.renameButton) { store.setLabel(newName, for: scope) }.keyboardShortcut(.defaultAction)
        } message: {
            Text(.renameMessage)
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
            Text(.peopleIncludingYou(count: group.participantIDs.count + 1))
        } else if let person, let summary = person.addressSummary {
            ViewThatFits(in: .horizontal) {
                Text(person.shownAddresses.joined(separator: " · "))
                Text(summary).help(person.shownAddresses.joined(separator: "\n"))
            }
        } else {
            Text(.directMessages)
        }
    }

    private var hiddenNotice: some View {
        HStack {
            Label(group == nil ? .personHidden(name: name) : .groupHidden, systemImage: "eye.slash")
            Spacer()
            Button(.showAction) { store.setHidden(false, scope, undoManager: undoManager) }
        }
        .padding(12)
        .background(.fill.quinary, in: .rect(cornerRadius: 12, style: .continuous))
    }

    private func noMessages(since lastMessage: Date?) -> some View {
        ContentUnavailableView {
            Label(lastMessage == nil && group == nil ? .noDirectMessages : .noMessagesInPeriod,
                  systemImage: "bubble.left.and.bubble.right")
        } description: {
            if let lastMessage {
                Text(.lastOneWasOn(day: DateLabels.day(lastMessage, calendar: store.calendar, includeYear: true)))
            } else if group == nil {
                Text(.groupsNotCounted)
            }
        } actions: {
            if lastMessage != nil && store.displayedPreset != .allTime {
                Button(.showAllTime) { store.choose(.allTime) }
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
        let activeDays = StatView(title: .activeDays, value: report.activeDays.formatted(),
                                  detail: .ofDays(count: report.periodDays))
        if group != nil {
            return [activeDays,
                    StatView(title: .perActiveDay, value: report.perActiveDay, detail: .messagesOnAverage),
                    StatView(title: .yourShare, value: share(report.sent, of: report.total), detail: .ofTheMessages)]
        }
        return [activeDays,
                StatView(title: .daysYouBothTexted, value: report.bothSentDays.formatted(),
                         detail: .ofActiveDays(count: report.activeDays)),
                StatView(title: .shareOfDirectMessages,
                         value: report.directShare?.wholePercent ?? String(localized: .noneValue))]
    }

    private func dynamics(_ report: StatisticsReport) -> some View {
        let dynamics = report.dynamics
        return ReportSection(title: group == nil ? .howYouTalk : .howGroupTalks) {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(.whoStartsConversations).font(.subheadline).foregroundStyle(.secondary)
                    DirectionSplit(leading: dynamics.startedByMe, trailing: dynamics.startedByOthers,
                                   leadingTitle: String(localized: .you), trailingTitle: them, showsShares: true)
                }
                Grid(alignment: .topLeading, horizontalSpacing: 24, verticalSpacing: 16) {
                    if group == nil {
                        GridRow(alignment: .statValue) {
                            StatView(title: .yourReplyTime, value: dynamics.myReplies?.text ?? String(localized: .noReplies),
                                     detail: sampleNote(dynamics.myReplies))
                            StatView(title: theirReplyTitle, value: dynamics.theirReplies?.text ?? String(localized: .noReplies),
                                     detail: sampleNote(dynamics.theirReplies))
                        }
                    }
                    GridRow(alignment: .statValue) {
                        StatView(title: .longestStreak, value: dynamics.longestStreak.map { String(localized: .dayCount(count: $0.days)) } ?? String(localized: .noneValue),
                                 detail: dynamics.longestStreak.map {
                                     .streakFrom(day: DateLabels.day($0.start, calendar: store.calendar, includeYear: false))
                                 })
                        StatView(title: .busiestHour, value: report.busiestHour.map { DateLabels.hour($0) } ?? String(localized: .noneValue))
                    }
                    if group == nil {
                        GridRow(alignment: .statValue) {
                            StatView(title: .messagesYouEdited, value: dynamics.editedByMe.formatted())
                            StatView(title: firstName.map { .messagesNameEdited(name: $0) } ?? .messagesTheyEdited, value: dynamics.editedByOthers.formatted())
                        }
                    }
                }
            }
        }
    }

    private func sampleNote(_ replies: ReplyTime?) -> LocalizedStringResource? {
        guard let replies, replies.samples < 10 else { return nil }
        return .fromReplies(count: replies.samples)
    }

    private func share(_ part: Int, of whole: Int) -> String {
        whole == 0 ? String(localized: .noneValue) : (Double(part) / Double(whole)).wholePercent
    }
}

private struct Participants: View {
    let store: AppStore
    let report: StatisticsReport

    var body: some View {
        let participants = Array(report.participants.prefix(12))
        ReportSection(title: .whoWrites, subtitle: report.participants.count > participants.count
                      ? .topOf(shown: participants.count, total: report.participants.count) : nil) {
            VStack(spacing: 12) {
                ParticipantMeters(store: store, participants: participants)
            }
        }
    }
}

private struct WordCount: View {
    let store: AppStore
    let scope: StatisticsScope
    let names: DirectionNames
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
        ReportSection(title: .wordCount) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    TextField(.wordField, text: $query, prompt: Text(.wordPrompt))
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(count)
                    Button(.countButton, action: count)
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
                Text(.wordCountResult(word: counted.word, times: counted.totalOccurrences, messages: counted.matchingMessages))
                Text(names.counts(sent: counted.sentOccurrences, received: counted.receivedOccurrences))
                    .foregroundStyle(.secondary).monospacedDigit()
                if counted.unavailableMessages > 0 {
                    Text(.wordCountUnavailable(count: counted.unavailableMessages))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .textSelection(.enabled)
        case .failed(let message):
            Text(message).foregroundStyle(.secondary)
        case .counting:
            ProgressView().controlSize(.small)
        case .idle:
            Text(.wordCountHint).font(.callout).foregroundStyle(.secondary)
        }
    }

    private func count() {
        let word = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty else { return }
        phase = .counting(word)
    }
}
