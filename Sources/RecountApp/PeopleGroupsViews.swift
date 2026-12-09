import SwiftUI
import RecountCore

struct PeopleView: View {
    @Bindable var store: AppStore
    @State private var sortOrder = [KeyPathComparator(\PersonStatistics.total, order: .reverse)]
    private var query: String { store.peopleSearch.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var rows: [PersonStatistics] {
        store.people.filter {
            query.isEmpty || $0.person.name.localizedCaseInsensitiveContains(query)
                || $0.person.address.localizedCaseInsensitiveContains(query)
        }.sorted(using: sortOrder + [KeyPathComparator(\PersonStatistics.person.name), KeyPathComparator(\PersonStatistics.id)])
    }
    var body: some View {
        let visibleRows = rows
        VStack(alignment: .leading, spacing: 16) {
            PageHeader(title: "People",
                       subtitle: ["Direct conversations", store.periodDescription].compactMap { $0 }.joined(separator: " · "),
                       accessory: query.isEmpty ? "\(store.people.count.formatted()) people" : "\(visibleRows.count.formatted()) of \(store.people.count.formatted()) people")
            ContactsSetupPrompt(store: store)
            Table(visibleRows, selection: $store.peopleSelectionID, sortOrder: $sortOrder) {
                TableColumn("Name", value: \.person.name) { row in
                    HStack(spacing: 10) {
                        Avatar(name: row.person.name, size: 32, photoData: store.contactPhoto(for: row.id))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(row.person.name).fontWeight(.medium).lineLimit(1)
                            if row.person.name != row.person.address {
                                Text(row.person.address).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                    }
                    .padding(.vertical, 6)
                    .help(row.person.name == row.person.address ? row.person.address : "\(row.person.name) · \(row.person.address)")
                    .accessibilityElement(children: .combine)
                    .accessibilityAction(named: "Open conversation") { store.openPerson(row.id) }
                }.width(min: 110, ideal: 240)
                TableColumn("Messages", value: \.total) { row in
                    MessageCountCell(total: row.total, sent: row.sent, received: row.received)
                }.width(min: 88, ideal: 140, max: 180).alignment(.trailing)
                TableColumn("Active days", value: \.activeDays) { row in
                    Text(row.activeDays.formatted()).monospacedDigit()
                }.width(min: 70, ideal: 84, max: 100).alignment(.numeric)
                TableColumn("Last message", value: \.lastActivitySortDate) { row in
                    Text(availableDate(row.latestMessage)).foregroundStyle(.secondary)
                }.width(min: 86, ideal: 112, max: 138).alignment(.trailing)
            }
            .contextMenu(forSelectionType: String.self) { ids in
                if let id = ids.first {
                    Button("Open Conversation") { store.openPerson(id) }
                    Divider()
                    Button("Exclude Direct Messages from Statistics") { store.toggleExclusion(personID: id) }
                }
            } primaryAction: { ids in
                if let id = ids.first { store.openPerson(id) }
            }
            .onKeyPress(.return) {
                guard store.section == .people, store.selectedPersonID == nil,
                      let id = store.peopleSelectionID, visibleRows.contains(where: { $0.id == id }) else { return .ignored }
                store.openPerson(id)
                return .handled
            }
            .overlay {
                if visibleRows.isEmpty {
                    if store.isCalculating { ProgressView("Loading people…") }
                    else if !query.isEmpty { ContentUnavailableView.search(text: store.peopleSearch) }
                    else {
                        ContentUnavailableView("No direct conversations", systemImage: "person.2",
                                               description: Text("Try another date range. Excluded people can be restored in Settings."))
                    }
                }
            }
            .accessibilityLabel("People")
            .modifier(ConversationTableStyle())
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct GroupsView: View {
    @Bindable var store: AppStore
    @State private var sortOrder = [KeyPathComparator(\GroupStatistics.total, order: .reverse)]
    private var query: String { store.groupsSearch.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var rows: [GroupStatistics] {
        let search = GroupSearch(query: query, people: store.dataset?.people ?? [])
        return store.groups.filter { search.matches($0.conversation) }
            .sorted(using: sortOrder + [KeyPathComparator(\GroupStatistics.conversation.name), KeyPathComparator(\GroupStatistics.id)])
    }
    var body: some View {
        let visibleRows = rows
        VStack(alignment: .leading, spacing: 16) {
            PageHeader(title: "Groups", subtitle: store.periodDescription,
                       accessory: query.isEmpty ? "\(store.groups.count.formatted()) groups" : "\(visibleRows.count.formatted()) of \(store.groups.count.formatted()) groups")
            Table(visibleRows, selection: $store.groupSelectionID, sortOrder: $sortOrder) {
                TableColumn("Group", value: \.conversation.name) { row in
                    HStack(spacing: 10) {
                        Avatar(name: row.conversation.name, size: 32, isGroup: true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(row.conversation.name).fontWeight(.medium).lineLimit(1)
                            ViewThatFits(in: .horizontal) {
                                Text("\(row.conversation.participantIDs.count + 1) participants, including you")
                                Text("\(row.conversation.participantIDs.count + 1) participants")
                            }
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    .padding(.vertical, 6)
                    .help(row.conversation.name)
                    .accessibilityElement(children: .combine)
                    .accessibilityAction(named: "Open group") { store.openGroup(row.id) }
                }.width(min: 110, ideal: 280)
                TableColumn("Messages", value: \.total) { row in
                    MessageCountCell(total: row.total, sent: row.sent, received: row.received)
                }.width(min: 88, ideal: 140, max: 180).alignment(.trailing)
                TableColumn("Active days", value: \.activeDays) { row in
                    Text(row.activeDays.formatted()).monospacedDigit()
                }.width(min: 70, ideal: 84, max: 100).alignment(.numeric)
                TableColumn("Last message", value: \.lastActivitySortDate) { row in
                    Text(availableDate(row.latestMessage)).foregroundStyle(.secondary)
                }.width(min: 86, ideal: 112, max: 138).alignment(.trailing)
            }
            .contextMenu(forSelectionType: String.self) { ids in
                if let id = ids.first {
                    Button("Open Group") { store.openGroup(id) }
                    Divider()
                    Button("Exclude from Statistics") { store.toggleExclusion(conversationID: id) }
                }
            } primaryAction: { ids in
                if let id = ids.first { store.openGroup(id) }
            }
            .onKeyPress(.return) {
                guard store.section == .groups, store.selectedGroupID == nil,
                      let id = store.groupSelectionID, visibleRows.contains(where: { $0.id == id }) else { return .ignored }
                store.openGroup(id)
                return .handled
            }
            .overlay {
                if visibleRows.isEmpty {
                    if store.isCalculating { ProgressView("Loading groups…") }
                    else if !query.isEmpty { ContentUnavailableView.search(text: store.groupsSearch) }
                    else {
                        ContentUnavailableView("No groups", systemImage: "person.3",
                                               description: Text("Try another date range. Excluded groups can be restored in Settings."))
                    }
                }
            }
            .accessibilityLabel("Groups")
            .modifier(ConversationTableStyle())
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct ConversationTableStyle: ViewModifier {
    func body(content: Content) -> some View {
        let outline = RoundedRectangle(cornerRadius: 12)
        content
            .tableStyle(.inset(alternatesRowBackgrounds: false))
            .scrollContentBackground(.hidden)
            .background(RecountStyle.secondaryBackground)
            .clipShape(outline)
            .overlay { outline.strokeBorder(RecountStyle.border).allowsHitTesting(false) }
    }
}

private struct MessageCountCell: View {
    let total: Int
    let sent: Int
    let received: Int

    var body: some View {
        VStack(alignment: .trailing, spacing: 3) {
            Text(total.formatted()).fontWeight(.semibold)
            ViewThatFits(in: .horizontal) {
                Text("\(sent.formatted()) sent · \(received.formatted()) received")
                Text("↑ \(sent.formatted())  ↓ \(received.formatted())")
                Text("↑ \(sent.formatted(.number.notation(.compactName)))  ↓ \(received.formatted(.number.notation(.compactName)))")
                    .minimumScaleFactor(0.85)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        .monospacedDigit()
        .help("\(sent.formatted()) sent · \(received.formatted()) received")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(total.formatted()) messages, \(sent.formatted()) sent, \(received.formatted()) received")
    }
}

private extension PersonStatistics {
    var lastActivitySortDate: Date { latestMessage ?? .distantPast }
}

private extension GroupStatistics {
    var lastActivitySortDate: Date { latestMessage ?? .distantPast }
}

struct PersonDetailView: View {
    @Bindable var store: AppStore
    let person: Person
    let report: StatisticsReport
    @State private var editingLabel = false
    @State private var label = ""
    private var excluded: Bool { store.excludedPersonIDs.contains(person.id) }
    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            Avatar(name: person.name, size: 50, photoData: store.contactPhoto(for: person.id))
            PageHeader(title: person.name, subtitle: person.name == person.address ? "Direct conversation" : person.address,
                       accessory: store.periodDescription)
            Menu {
                Button("Set Local Label…") { label = store.localLabels[person.id] ?? ""; editingLabel = true }
                Button(excluded ? "Include Direct Messages in Statistics" : "Exclude Direct Messages from Statistics") { store.toggleExclusion(personID: person.id) }
            } label: { Label("Person options", systemImage: "ellipsis.circle").labelStyle(.iconOnly) }
                .menuStyle(.borderlessButton).fixedSize().help("Person options")
        }
        .alert("Local label", isPresented: $editingLabel) {
            TextField("Name", text: $label)
            Button("Cancel", role: .cancel) {}.keyboardShortcut(.cancelAction)
            Button("Save") { store.setLabel(label, for: person.id) }.keyboardShortcut(.defaultAction)
        } message: { Text("This label is only used by Recount. Leave it blank to use the contact name or address.") }
        if excluded {
            ExclusionNotice(title: "Direct messages excluded", detail: "Messages in groups are still included.") {
                store.toggleExclusion(personID: person.id)
            }
        }
        MetricStrip(report: report, calendar: store.calendar)
        ActivityPanel(report: report, calendar: store.calendar)
        ConversationWordSearchPanel(store: store, scope: .person(person.id))
        ConversationDetails(store: store, report: report, isDirect: true)
    }
}

struct GroupDetailView: View {
    let store: AppStore
    let group: Conversation
    let report: StatisticsReport
    @State private var editingLabel = false
    @State private var label = ""
    private var excluded: Bool { store.excludedConversationIDs.contains(group.id) }
    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            Avatar(name: group.name, size: 50, isGroup: true)
            PageHeader(title: group.name, subtitle: "\(group.participantIDs.count + 1) participants, including you",
                       accessory: store.periodDescription)
            Menu {
                Button("Set Local Label…") { label = store.localGroupLabels[group.id] ?? ""; editingLabel = true }
                Button(excluded ? "Include in Statistics" : "Exclude from Statistics") { store.toggleExclusion(conversationID: group.id) }
            } label: { Label("Group options", systemImage: "ellipsis.circle").labelStyle(.iconOnly) }
                .menuStyle(.borderlessButton).fixedSize().help("Group options")
        }.alert("Local group label", isPresented: $editingLabel) {
            TextField("Name", text: $label)
            Button("Cancel", role: .cancel) {}.keyboardShortcut(.cancelAction)
            Button("Save") { store.setGroupLabel(label, for: group.id) }.keyboardShortcut(.defaultAction)
        } message: { Text("This label is only used by Recount. Leave it blank to use the group name or participant names.") }
        if excluded {
            ExclusionNotice(title: "Group excluded from statistics") { store.toggleExclusion(conversationID: group.id) }
        }
        MetricStrip(report: report, calendar: store.calendar)
        ActivityPanel(report: report, calendar: store.calendar)
        ConversationWordSearchPanel(store: store, scope: .group(group.id))
        participantsPanel
        ConversationDetails(store: store, report: report, isDirect: false)
    }

    private var participantsPanel: some View {
        Panel {
            VStack(alignment: .leading, spacing: 20) {
                SectionHeading(title: "Messages by participant")
                if report.total == 0 {
                    Text("No messages in this period.").foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 150)
                } else {
                    let maximum = max(report.participants.map(\.count).max() ?? 0, 1)
                    VStack(spacing: 16) {
                        ForEach(report.participants, id: \.id) { participant in
                            HStack(spacing: 12) {
                                Text(participant.isMe ? "You" : participant.name)
                                    .font(.body.weight(participant.isMe ? .semibold : .regular))
                                    .frame(minWidth: 100, idealWidth: 135, maxWidth: 170, alignment: .leading)
                                    .lineLimit(2)
                                Gauge(value: Double(participant.count), in: 0...Double(maximum)) { EmptyView() }
                                    .gaugeStyle(.linearCapacity)
                                    .controlSize(.mini)
                                    .tint(participant.isMe ? RecountStyle.sent : RecountStyle.received)
                                    .accessibilityHidden(true)
                                Text(participant.count.formatted()).font(.body).monospacedDigit()
                                    .frame(minWidth: 45, alignment: .trailing)
                            }
                            .statisticHover(title: participant.isMe ? "You" : participant.name, lines: [
                                "\(participant.count.formatted()) messages",
                                "\(percentage(participant.count, of: report.total)) of this group’s messages"
                            ])
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(participant.isMe ? "You" : participant.name)
                            .accessibilityValue("\(participant.count.formatted()) messages, \(percentage(participant.count, of: report.total)) of this group’s messages")
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
    }
}

private struct ConversationDetails: View {
    let store: AppStore
    let report: StatisticsReport
    let isDirect: Bool

    var body: some View {
        ReportPair {
            EmojiPanel(store: store, report: report, limit: 8)
        } trailing: {
            Panel {
                VStack(alignment: .leading, spacing: 14) {
                    SectionHeading(title: "Conversation details")
                    if isDirect {
                        LabeledContent("Days you both sent messages", value: report.bothSentDays.formatted())
                        LabeledContent("Most active month", value: report.mostActiveMonth.map {
                            "\($0.date.formatted(.dateTime.month(.abbreviated).year())) · \($0.count.formatted()) messages"
                        } ?? "—")
                        LabeledContent("Share of included direct messages", value: report.directShare?.formatted(.percent.precision(.fractionLength(1))) ?? "—")
                    } else {
                        LabeledContent("Busiest day", value: report.busiestDay.map {
                            "\(availableDate($0.date)) · \($0.count.formatted()) messages"
                        } ?? "—")
                    }
                    Divider()
                    LabeledContent("Reactions", value: report.reactions.formatted())
                    LabeledContent("Edited messages", value: report.edits.formatted())
                    if !isDirect { LabeledContent("System events", value: report.systemEvents.formatted()) }
                    Divider()
                    SectionHeading(title: "Available history")
                    LabeledContent("First available message", value: availableDate(report.firstAvailable))
                    LabeledContent("Latest available message", value: availableDate(report.latestAvailable))
                }
                .monospacedDigit()
            }
        }
    }
}

struct ExclusionNotice: View {
    let title: String
    var detail: String? = nil
    var restore: () -> Void
    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Label(title, systemImage: "eye.slash")
                if let detail { Text(detail).font(.callout) }
            }.foregroundStyle(.secondary)
            Spacer()
            Button("Include again", action: restore)
        }.padding(12).background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }
}

private func availableDate(_ date: Date?) -> String { date?.formatted(date: .abbreviated, time: .omitted) ?? "—" }
