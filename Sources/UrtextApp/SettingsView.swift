import UrtextCore
import SwiftUI

struct SettingsView<UpdateSettings: View>: View {
    let store: AppStore
    let onboarding: OnboardingModel
    let updateSettings: UpdateSettings
    @Environment(\.scenePhase) private var scenePhase
    @State private var showingHidden = false

    var body: some View {
        Form {
            Section { updateSettings }

            Section {
                ContactsSetting(store: store)

                if let hiddenSummary {
                    LabeledContent {
                        Button("Manage…") { showingHidden = true }
                            .accessibilityLabel("Manage hidden people and groups")
                    } label: {
                        SettingLabel(title: "Hidden from statistics", symbol: "eye.slash.fill", color: .indigo,
                                     detail: hiddenSummary)
                    }
                }
            }

            Section {
                OnboardingSetting(onboarding: onboarding)
                PrivacySetting(store: store)
            }
        }
        .formStyle(.grouped)
        .frame(width: 490)
        .fixedSize(horizontal: false, vertical: true)
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active { store.refreshContactAccess() }
        }
        .sheet(isPresented: $showingHidden) {
            HiddenConversations(store: store)
        }
    }

    private var hiddenSummary: String? {
        let people = store.hiddenPersonIDs.count
        let groups = store.choices.hiddenGroups.count
        switch (people, groups) {
        case (0, 0): return nil
        case (0, _): return plural(groups, "group")
        case (_, 0): return plural(people, "person", "people")
        default: return "\(plural(people, "person", "people")) and \(plural(groups, "group"))"
        }
    }
}

private struct ContactsSetting: View {
    let store: AppStore

    var body: some View {
        LabeledContent {
            switch store.contactAccess {
            case _ where store.databaseURL == nil:
                EmptyView()
            case _ where store.contactsLookup == .resolving:
                ProgressView().controlSize(.small).accessibilityLabel("Matching contacts")
            case .notDetermined:
                Button("Use Contacts…") { Task { await store.resolveContacts() } }
                    .disabled(store.isImporting)
            case .authorized:
                Menu {
                    settingsLink
                } label: {
                    Text(store.contactsLookup == .failed ? "Try Again" : "Refresh Names")
                } primaryAction: {
                    Task { await store.resolveContacts(requestAccess: false) }
                }
                .disabled(store.isImporting)
            case .denied:
                settingsLink
            case .restricted:
                EmptyView()
            }
        } label: {
            SettingLabel(title: "Contacts", symbol: "person.crop.circle.fill", color: .blue, detail: status)
        }
    }

    private var settingsLink: some View {
        Link("Open System Settings…", destination: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Contacts")!)
    }

    private var status: String {
        guard store.databaseURL != nil else {
            return "Import messages to see names and photos from Contacts."
        }
        return switch (store.contactAccess, store.contactsLookup) {
        case (_, .resolving): "Looking up names and photos…"
        case (.notDetermined, _): "Show names and photos for phone numbers and email addresses."
        case (.denied, _): "Allow access in System Settings to see names and photos."
        case (.restricted, _): "This Mac restricts access to Contacts."
        case (.authorized, .failed): "Urtext couldn’t load names and photos."
        case (.authorized, .matched(let names, let addresses)) where addresses > 0:
            "Found names for \(names.formatted()) of \(plural(addresses, "address", "addresses"))."
        case (.authorized, _): "Names and photos come from Contacts."
        }
    }
}

private struct OnboardingSetting: View {
    let onboarding: OnboardingModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        LabeledContent {
            Button("Replay") {
                onboarding.restart()
                openWindow(id: "main")
            }
            .accessibilityLabel("Replay onboarding")
            .disabled(onboarding.step != .finished || onboarding.store.isImporting)
        } label: {
            SettingLabel(title: "Onboarding", symbol: "hand.wave.fill", color: .orange,
                         detail: "See the welcome screens again.")
        }
    }
}

private struct PrivacySetting: View {
    let store: AppStore
    @State private var confirmingForget = false

    var body: some View {
        LabeledContent {
            Button("Forget All Data…") { confirmingForget = true }
                .disabled(!store.hasDataToForget || store.isImporting)
        } label: {
            SettingLabel(title: "Privacy", symbol: "lock.fill", color: .gray,
                         detail: "Your messages are processed entirely on this Mac. [Learn more](https://github.com/colinvkim/Urtext/blob/main/Docs/Privacy.md)")
        }
        .confirmationDialog("Forget all Urtext data?", isPresented: $confirmingForget, titleVisibility: .visible) {
            Button("Forget All Data", role: .destructive, action: store.forgetData)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This clears your statistics, custom names, and list of hidden people and groups. It also resets how Urtext groups addresses.\n\nYour messages, contacts, and permissions won’t change. If Urtext still has access, it will import your messages the next time you open it.")
        }
    }
}

/// The icon, title, and detail on the left of a Settings row.
public struct SettingLabel: View {
    let title: LocalizedStringKey
    let symbol: String
    let color: Color
    /// Can hold a Markdown link.
    let detail: String

    public init(title: LocalizedStringKey, symbol: String, color: Color, detail: String) {
        self.title = title
        self.symbol = symbol
        self.color = color
        self.detail = detail
    }

    public var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(color.gradient, in: .rect(cornerRadius: 7))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(LocalizedStringKey(detail)).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        // Grouped forms align controls to the first baseline, even for multiline labels.
        .alignmentGuide(.firstTextBaseline) { ($0[.firstTextBaseline] + $0[.lastTextBaseline]) / 2 }
        .accessibilityElement(children: .combine)
    }
}
