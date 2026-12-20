import RecountCore
import SwiftUI

struct HiddenConversations: View {
    let store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        let people = store.hiddenPeople
        let groups = store.hiddenGroups

        VStack(alignment: .leading, spacing: 0) {
            Text("Hidden from Statistics").font(.headline)
                .padding([.top, .horizontal], 20)
            if people.isEmpty && groups.isEmpty {
                ContentUnavailableView("Nothing Hidden", systemImage: "eye")
                    .frame(height: 150)
            } else {
                Form {
                    if !people.isEmpty {
                        Section("People") {
                            ForEach(people) { person in
                                row(person.name, detail: person.addressSummary, scope: .person(person.id)) {
                                    Avatar(name: person.name, size: 28, photo: store.contactPhoto(for: person.id))
                                }
                            }
                        }
                    }
                    if !groups.isEmpty {
                        Section("Groups") {
                            ForEach(groups) { group in
                                row(group.name, detail: nil, scope: .group(group.id)) {
                                    Avatar(name: group.name, size: 28, isGroup: true)
                                }
                            }
                        }
                    }
                }
                .formStyle(.grouped)
                .scrollContentBackground(.hidden)
                .frame(maxHeight: 320)
                .fixedSize(horizontal: false, vertical: true)
            }
            Button("Done") { dismiss() }
                .keyboardShortcut(.defaultAction)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding([.horizontal, .bottom], 20)
        }
        .frame(width: 440)
    }

    private func row(_ name: String, detail: String?, scope: StatisticsScope, @ViewBuilder avatar: () -> Avatar) -> some View {
        HStack(spacing: 10) {
            avatar()
            VStack(alignment: .leading) {
                Text(name).lineLimit(1).help(name)
                if let detail {
                    Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer()
            Button("Show") { store.setHidden(false, scope, undoManager: undoManager) }
                .buttonStyle(.bordered)
                .accessibilityLabel("Show \(name) in statistics")
        }
        .padding(.vertical, 4)
    }
}

extension AppStore {
    /// Saved entries can outlive the import they came from. Keep them available to unhide.
    var hiddenPeople: [Person] {
        let ids = hiddenPersonIDs
        var people = dataset?.people.filter { ids.contains($0.id) } ?? []
        for id in ids.subtracting(people.map(\.id)) {
            let addresses = id.hasPrefix("address:") ? [String(id.trimmingPrefix("address:"))] : []
            people.append(Person(id: id, addresses: addresses, displayName: choices.personLabels[id]))
        }
        return people.sorted(using: [KeyPathComparator(\.name), KeyPathComparator(\.id)])
    }

    var hiddenGroups: [Conversation] {
        let ids = choices.hiddenGroups
        var groups = dataset?.conversations.filter { $0.isGroup && ids.contains($0.id) } ?? []
        for id in ids.subtracting(groups.map(\.id)) {
            groups.append(Conversation(id: id, title: choices.groupLabels[id], participantIDs: [], isGroup: true))
        }
        return groups.sorted(using: [KeyPathComparator(\.name), KeyPathComparator(\.id)])
    }
}
