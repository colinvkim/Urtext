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
        case (.authorized, .failed): return "Couldn’t load your contacts. Try again."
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
        let groups = store.choices.hiddenGroups.map { (id: $0, name: store.group($0)?.name ?? store.choices.groupLabels[$0] ?? "Unnamed group") }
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
        store.person(id)?.name ?? store.choices.personLabels[id] ?? String(id.trimmingPrefix("address:"))
    }
}

private struct NumbersSettings: View {
    let store: AppStore

    var body: some View {
        Form {
            Section {
                definition("Messages", "Each message you send or receive counts once, even if it contains only an attachment. Reactions, edits, and group events don’t add to the total.")
                definition("People and groups", "The People tab includes only direct messages. The Groups tab shows group chats. Hiding a person excludes your direct messages with them from statistics.")
                definition("Multiple addresses", "Recount groups phone numbers and email addresses on the same contact card. To count them individually, choose Show Addresses Separately on that person’s page.")
                definition("Active days and streaks", "A day counts as active if anyone in the chat sent a message. A streak is a run of consecutive active days, even if only one person wrote.")
                definition("Conversations", "After six hours without a message, the next message starts a new conversation.")
                definition("Reply time", "Recount shows the median time between a direct message and its reply. If someone sends several messages in a row, the clock starts with the first one. Only people with at least \(StatisticsHighlight.quickestReplierMinimumReplies) replies qualify for the fastest reply highlight.")
                definition("Comparisons", "Each period is compared with the one before it. This Year is compared with the same dates last year.")
                definition("Emoji", "Every emoji in message text counts, repeats included. Reactions don’t count.")
                definition("Reactions", "Reactions include Tapbacks, emoji, and stickers. Removed reactions don’t count. The Overview includes reactions in group chats.")
                definition("All-time history", "Each person’s history chart covers all your direct messages with them, regardless of the selected period. The yearly table excludes years with fewer than \(YearTrend.minimumReplies) replies from either person.")
                definition("Drifted apart", "You exchanged at least \(DriftedPerson.minimumEarlierMessages) direct messages with each person listed over \(DriftedPerson.earlierMonths) months. In the following \(DriftedPerson.recentDays) days, your daily average fell below \((1.0 / Double(DriftedPerson.paceDivisor)).formatted(.percent)) of that rate. This comparison always ends on the import date, regardless of the selected period.")
                definition("Dates", "Days follow this Mac’s time zone, \(store.calendar.timeZone.identifier.replacingOccurrences(of: "_", with: " ")).")
                definition("Messages on this Mac", "Recount can only read messages stored on this Mac. Messages stored only in iCloud won’t appear.")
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
                Text("Recount reads your message history on this Mac without changing it. Imported data stays in memory until you quit or clear it. Recount saves your custom names, hidden people and groups, and preferences on this Mac.")
            }
            Section {
                Button("Forget All Data…", role: .destructive) { isConfirming = true }
            } footer: {
                Text("Clearing data leaves macOS permissions and your previous answer about Contacts unchanged.")
            }
        }
        .confirmationDialog("Forget all data?", isPresented: $isConfirming) {
            Button("Forget All Data", role: .destructive, action: store.forgetData)
        } message: {
            Text("This clears imported statistics, custom names, and the list of hidden people and groups. Your original messages and contacts are unaffected. If Recount still has access, it will import your messages again the next time you open it.")
        }
    }
}
