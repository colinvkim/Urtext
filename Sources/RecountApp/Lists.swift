import RecountCore
import SwiftUI

struct PeopleList: View {
    let store: AppStore

    var body: some View {
        ConversationTable(store: store, rows: store.people, selection: Bindable(store.navigation).peopleSelection,
                          emptyTitle: "No direct messages", emptySymbol: "person")
            .navigationTitle("People")
    }
}

struct GroupsList: View {
    let store: AppStore

    var body: some View {
        ConversationTable(store: store, rows: store.groups, selection: Bindable(store.navigation).groupSelection,
                          emptyTitle: "No group messages", emptySymbol: "person.2")
            .navigationTitle("Groups")
    }
}

/// What the People and Groups tables show for each row.
private protocol ConversationRow: Identifiable, Sendable where ID == String {
    var name: String { get }
    var subtitle: String? { get }
    var scope: StatisticsScope { get }
    var total: Int { get }
    var sent: Int { get }
    var received: Int { get }
    var latestMessage: Date? { get }
}

private extension ConversationRow {
    /// Sorts rows without messages last.
    var lastMessage: Date { latestMessage ?? .distantPast }
    var sentShare: Double { total == 0 ? 0 : Double(sent) / Double(total) }
    var directionCounts: String { DirectionNames().counts(sent: sent, received: received) }
    var isGroup: Bool { if case .group = scope { true } else { false } }
}

extension PersonStatistics: ConversationRow {
    fileprivate var name: String { person.name }
    fileprivate var subtitle: String? { person.addressSummary }
    fileprivate var scope: StatisticsScope { .person(id) }
}

extension GroupStatistics: ConversationRow {
    fileprivate var name: String { conversation.name }
    fileprivate var subtitle: String? { "\((conversation.participantIDs.count + 1).formatted()) people" }
    fileprivate var scope: StatisticsScope { .group(id) }
}

/// A sortable table of people or groups. Double-click a row or press Return to open it.
private struct ConversationTable<Row: ConversationRow>: View {
    let store: AppStore
    let rows: [Row]
    @Binding var selection: String?
    let emptyTitle: String
    let emptySymbol: String
    @State private var sortOrder = [KeyPathComparator(\Row.total, order: .reverse)]
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        Group {
            if !rows.isEmpty {
                table
            } else if store.isCalculating {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView(emptyTitle, systemImage: emptySymbol,
                                       description: store.preset == .allTime ? nil : Text("Try a different date range."))
            }
        }
        .navigationSubtitle(store.periodDescription ?? "")
    }

    private var table: some View {
        let rows = rows.sorted(using: sortOrder + [KeyPathComparator(\Row.name), KeyPathComparator(\Row.id)])
        let most = rows.map(\.total).max() ?? 0
        return Table(rows, selection: $selection, sortOrder: $sortOrder) {
            TableColumn("Name", value: \.name) { row in
                HStack(spacing: 10) {
                    Avatar(name: row.name, size: 28, isGroup: row.isGroup, photo: store.contactPhoto(for: row.id))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(row.name).lineLimit(1)
                        if let subtitle = row.subtitle {
                            Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
                .padding(.vertical, 3)
            }
            // The ideal widths fit the smallest window. In a larger one, this column takes the rest.
            .width(min: 160, ideal: 160)
            TableColumn("Messages", value: \.total) { row in
                MessageCount(total: row.total, most: most).help(row.directionCounts)
            }
            .width(min: 130, ideal: 134, max: 220)
            TableColumn("You Sent", value: \.sentShare) { row in
                Text(row.sentShare.wholePercent).monospacedDigit().help(row.directionCounts)
            }
            .width(min: 80, ideal: 80, max: 110)
            TableColumn("Last Message", value: \.lastMessage) { row in
                LastMessage(date: row.latestMessage)
            }
            .width(min: 100, ideal: 102, max: 180)
        }
        .contextMenu(forSelectionType: String.self) { ids in
            if let row = row(ids.first) {
                Button("Open") { store.open(row.scope) }
                Divider()
                Button("Hide from Statistics") { store.setHidden(true, row.scope, undoManager: undoManager) }
            }
        } primaryAction: { ids in
            if let row = row(ids.first) { store.open(row.scope) }
        }
        .onKeyPress(.return) {
            guard let row = row(selection) else { return .ignored }
            store.open(row.scope)
            return .handled
        }
    }

    private func row(_ id: String?) -> Row? { rows.first { $0.id == id } }
}

/// The total, with a bar that measures it against the table's largest.
private struct MessageCount: View {
    let total: Int
    let most: Int

    var body: some View {
        HStack(spacing: 10) {
            Meter(fraction: Double(total) / Double(max(most, 1))).frame(width: 76)
            Text(total.formatted()).monospacedDigit().frame(minWidth: 44, alignment: .trailing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(plural(total, "message"))
    }
}

private struct LastMessage: View {
    let date: Date?

    var body: some View {
        Text(date.map { $0.formatted(date: .abbreviated, time: .omitted) } ?? "")
            .foregroundStyle(.secondary).monospacedDigit()
    }
}
