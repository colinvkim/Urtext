import RecountCore
import SwiftUI

struct PeopleList: View {
    @Bindable var store: AppStore
    @State private var sortOrder = [KeyPathComparator(\PersonStatistics.total, order: .reverse)]
    @Environment(\.undoManager) private var undoManager

    private var rows: [PersonStatistics] {
        let query = store.peopleSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        return store.people.filter {
            query.isEmpty || $0.person.name.localizedCaseInsensitiveContains(query)
                || $0.person.addresses.contains { $0.localizedCaseInsensitiveContains(query) }
        }
        .sorted(using: sortOrder + [KeyPathComparator(\PersonStatistics.person.name), KeyPathComparator(\PersonStatistics.id)])
    }

    var body: some View {
        let rows = rows
        Table(rows, selection: $store.peopleSelection, sortOrder: $sortOrder) {
            TableColumn("Name", value: \.person.name) { row in
                HStack(spacing: 10) {
                    Avatar(name: row.person.name, size: 28, photo: store.contactPhoto(for: row.id))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(row.person.name).lineLimit(1)
                        if let address = row.person.addresses.first, address != row.person.name {
                            Text(address).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
                .padding(.vertical, 3)
            }
            .width(min: 180, ideal: 320)
            TableColumn("Messages", value: \.total) { row in
                MessageCount(total: row.total, sent: row.sent, received: row.received)
            }
            .width(min: 110, ideal: 150, max: 220)
            TableColumn("Last Message", value: \.lastMessage) { row in
                LastMessage(date: row.latestMessage)
            }
            .width(min: 100, ideal: 130, max: 180)
        }
        .contextMenu(forSelectionType: String.self) { ids in
            if let id = ids.first {
                Button("Open") { store.open(.person(id)) }
                Divider()
                Button("Hide from Statistics") { store.setHidden(true, .person(id), undoManager: undoManager) }
            }
        } primaryAction: { ids in
            if let id = ids.first { store.open(.person(id)) }
        }
        .onKeyPress(.return) {
            guard let id = store.peopleSelection, rows.contains(where: { $0.id == id }) else { return .ignored }
            store.open(.person(id))
            return .handled
        }
        .overlay {
            if rows.isEmpty {
                if store.isCalculating { ProgressView() }
                else if !store.peopleSearch.isEmpty { ContentUnavailableView.search(text: store.peopleSearch) }
                else { ContentUnavailableView("No People", systemImage: "person", description: Text("No direct messages in this period.")) }
            }
        }
        .navigationTitle("People")
        .navigationSubtitle(store.periodDescription ?? "")
    }
}

struct GroupsList: View {
    @Bindable var store: AppStore
    @State private var sortOrder = [KeyPathComparator(\GroupStatistics.total, order: .reverse)]
    @Environment(\.undoManager) private var undoManager

    private var rows: [GroupStatistics] {
        let search = GroupSearch(query: store.groupsSearch, people: store.dataset?.people ?? [])
        return store.groups.filter { search.matches($0.conversation) }
            .sorted(using: sortOrder + [KeyPathComparator(\GroupStatistics.conversation.name), KeyPathComparator(\GroupStatistics.id)])
    }

    var body: some View {
        let rows = rows
        Table(rows, selection: $store.groupSelection, sortOrder: $sortOrder) {
            TableColumn("Name", value: \.conversation.name) { row in
                HStack(spacing: 10) {
                    Avatar(name: row.conversation.name, size: 28, isGroup: true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(row.conversation.name).lineLimit(1)
                        Text("\(row.conversation.participantIDs.count + 1) people")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 3)
            }
            .width(min: 180, ideal: 320)
            TableColumn("Messages", value: \.total) { row in
                MessageCount(total: row.total, sent: row.sent, received: row.received)
            }
            .width(min: 110, ideal: 150, max: 220)
            TableColumn("Last Message", value: \.lastMessage) { row in
                LastMessage(date: row.latestMessage)
            }
            .width(min: 100, ideal: 130, max: 180)
        }
        .contextMenu(forSelectionType: String.self) { ids in
            if let id = ids.first {
                Button("Open") { store.open(.group(id)) }
                Divider()
                Button("Hide from Statistics") { store.setHidden(true, .group(id), undoManager: undoManager) }
            }
        } primaryAction: { ids in
            if let id = ids.first { store.open(.group(id)) }
        }
        .onKeyPress(.return) {
            guard let id = store.groupSelection, rows.contains(where: { $0.id == id }) else { return .ignored }
            store.open(.group(id))
            return .handled
        }
        .overlay {
            if rows.isEmpty {
                if store.isCalculating { ProgressView() }
                else if !store.groupsSearch.isEmpty { ContentUnavailableView.search(text: store.groupsSearch) }
                else { ContentUnavailableView("No Groups", systemImage: "person.2", description: Text("No group messages in this period.")) }
            }
        }
        .navigationTitle("Groups")
        .navigationSubtitle(store.periodDescription ?? "")
    }
}

/// The total, with a thin bar for the sent and received split.
private struct MessageCount: View {
    let total: Int
    let sent: Int
    let received: Int

    var body: some View {
        HStack(spacing: 10) {
            SplitBar(leading: sent, trailing: received, height: 4).frame(width: 56)
            Text(total.formatted()).monospacedDigit().frame(minWidth: 44, alignment: .trailing)
        }
        .help("\(sent.formatted()) sent, \(received.formatted()) received")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(total.formatted()) messages, \(sent.formatted()) sent")
    }
}

private struct LastMessage: View {
    let date: Date?

    var body: some View {
        Text(date.map { $0.formatted(date: .abbreviated, time: .omitted) } ?? "")
            .foregroundStyle(.secondary).monospacedDigit()
    }
}

private extension PersonStatistics {
    var lastMessage: Date { latestMessage ?? .distantPast }
}

private extension GroupStatistics {
    var lastMessage: Date { latestMessage ?? .distantPast }
}
