import RecountCore
import SwiftUI

enum SettingsTab: String {
    case general, hidden, numbers, privacy
}

struct SettingsView: View {
    @Bindable var store: AppStore
    let onboarding: OnboardingModel
    @AppStorage("settingsTab") private var tab = SettingsTab.general

    var body: some View {
        TabView(selection: $tab) {
            Tab("General", systemImage: "gearshape", value: .general) {
                GeneralSettings(store: store, onboarding: onboarding)
            }
            Tab("Hidden", systemImage: "eye.slash", value: .hidden) {
                HiddenSettings(store: store)
            }
            Tab("About the Numbers", systemImage: "number", value: .numbers) {
                NumbersSettings(store: store)
            }
            Tab("Privacy", systemImage: "hand.raised", value: .privacy) {
                PrivacySettings(store: store)
            }
        }
        .formStyle(.grouped)
        .frame(width: 540)
        .onAppear { store.refreshContactAccess() }
    }
}

private struct GeneralSettings: View {
    @Bindable var store: AppStore
    let onboarding: OnboardingModel

    var body: some View {
        Form {
            Section("Messages") {
                LabeledContent("Source", value: store.source?.name ?? "None")
                if let dataset = store.dataset, !store.isSample {
                    LabeledContent("Imported") {
                        Text(dataset.importedAt, format: .relative(presentation: .named))
                    }
                }
                HStack {
                    if store.isSample {
                        Button("Use My Messages") { Task { await onboarding.importMessages() } }
                    } else {
                        Button("Refresh", action: store.reload).disabled(store.source == nil)
                    }
                    Button("Open Database…") { store.isChoosingDatabase = true }
                }
                .disabled(store.importState.isLoading)
            }
            Section {
                Toggle("Count emoji", isOn: $store.countsEmoji)
                    .disabled(store.importState.isLoading)
            } footer: {
                Text("Recount reads message text on this Mac to count emoji, then keeps only the counts.")
            }
            Section {
                LabeledContent("Names and photos") { contactsControl }
            } header: {
                Text("Contacts")
            } footer: {
                Text(contactsFooter)
            }
        }
    }

    @ViewBuilder private var contactsControl: some View {
        switch store.contactAccess {
        case _ where store.isSample:
            Text("Not used with sample data").foregroundStyle(.secondary)
        case .authorized:
            HStack {
                if store.contactsLookup == .resolving { ProgressView().controlSize(.small) }
                Button("Refresh Names") { Task { await store.resolveContacts(requestAccess: false) } }
                    .disabled(store.contactsLookup == .resolving || store.dataset == nil)
            }
        case .notDetermined:
            Button("Use Contacts") { Task { await store.resolveContacts() } }
                .disabled(store.dataset == nil)
        case .denied, .restricted:
            Link("Open System Settings", destination: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Contacts")!)
        }
    }

    private var contactsFooter: String {
        if store.isSample { return "Sample data has its own names." }
        switch (store.contactAccess, store.contactsLookup) {
        case (.authorized, .matched(let names, let addresses)):
            return "Matched \(names.formatted()) of \(plural(addresses, "address", "addresses"))."
        case (.authorized, .failed): return "Contacts didn’t answer. Try again."
        case (.denied, _): return "Turn on Recount under Contacts in Privacy & Security."
        case (.restricted, _): return "This Mac doesn’t allow access to Contacts."
        default: return "Recount matches phone numbers and email addresses to your contacts. Names stay on this Mac."
        }
    }
}

private struct HiddenSettings: View {
    let store: AppStore
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        let people = store.hiddenPersonIDs.map { (id: $0, name: personName($0)) }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let groups = store.hiddenGroups.map { (id: $0, name: store.group($0)?.name ?? store.groupLabels[$0] ?? "Unnamed group") }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        Form {
            if people.isEmpty && groups.isEmpty {
                ContentUnavailableView("Nothing Hidden", systemImage: "eye",
                                       description: Text("People and groups you hide from statistics appear here."))
            }
            if !people.isEmpty {
                Section("People") {
                    ForEach(people, id: \.id) { row($0.name, .person($0.id)) }
                }
            }
            if !groups.isEmpty {
                Section("Groups") {
                    ForEach(groups, id: \.id) { row($0.name, .group($0.id)) }
                }
            }
        }
    }

    private func row(_ name: String, _ scope: StatisticsScope) -> some View {
        LabeledContent(name) {
            Button("Show") { store.setHidden(false, scope, undoManager: undoManager) }
        }
    }

    /// A saved person may not be in the current data, so fall back to the label or the address in the ID.
    private func personName(_ id: String) -> String {
        store.person(id)?.name ?? store.personLabels[id] ?? String(id.trimmingPrefix("address:"))
    }
}

private struct NumbersSettings: View {
    let store: AppStore

    var body: some View {
        Form {
            Section {
                definition("Messages", "Each message you sent or received counts once, attachments included. Reactions, edits, and group events don’t count.")
                definition("People and groups", "People covers direct messages. Group messages count only under Groups. Hiding a person hides your direct messages with them.")
                definition("Several addresses", "Phone numbers and email addresses on one contact card count as one person. Show Addresses Separately on their page counts each on its own.")
                definition("Active days", "Days with at least one message.")
                definition("Conversations", "A conversation starts after six hours of quiet. Whoever writes first started it.")
                definition("Reply time", "The typical wait before one side answers the other, in direct messages only.")
                definition("Comparisons", "Each period is compared with the one before it. This Year is compared with the same dates last year.")
                definition("Emoji", "Every emoji in message text counts, repeats included. Reactions don’t count.")
                definition("Reactions", "Tapbacks, emoji reactions, and stickers count while they stand, so a removed reaction never counts. In the Overview, reactions in groups count too.")
                definition("All-time history", "Each person’s page ends with your whole history together, whatever period is selected. A year appears when each of you replied at least \(YearTrend.minimumReplies) times.")
                definition("Drifted apart", "People with at least \(DriftedPerson.minimumEarlierMessages) direct messages in the 12 months before the last \(DriftedPerson.recentDays) days, whose last \(DriftedPerson.recentDays) days fell below a tenth of that pace. Measured at the import, whatever period is selected.")
                definition("Dates", "Days follow this Mac’s time zone, \(store.calendar.timeZone.identifier.replacingOccurrences(of: "_", with: " ")).")
                definition("History", "Recount sees the history stored on this Mac. Messages kept only in iCloud are missing.")
            }
            if let notes = store.dataset?.notes, !notes.isEmpty, !store.isSample {
                Section("Notes on this import") {
                    ForEach(notes, id: \.self) { Text($0.text) }
                }
            }
        }
    }

    private func definition(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).fontWeight(.medium)
            Text(text).foregroundStyle(.secondary)
        }
    }
}

private struct PrivacySettings: View {
    let store: AppStore
    @State private var isConfirming = false

    var body: some View {
        Form {
            Section {
                Text("Recount reads your Messages database on this Mac and never changes it. Nothing leaves your Mac. Imported messages stay in memory until you quit. Names you give, hidden people and groups, and settings are saved on this Mac.")
            }
            Section {
                Button("Forget All Data…", role: .destructive) { isConfirming = true }
            } footer: {
                Text("Clears imported messages, names you gave, and hidden people and groups. Your Messages and Contacts stay as they are.")
            }
        }
        .confirmationDialog("Forget all data?", isPresented: $isConfirming) {
            Button("Forget All Data", role: .destructive, action: store.forgetData)
        } message: {
            Text("Your Messages and Contacts stay as they are.")
        }
    }
}
