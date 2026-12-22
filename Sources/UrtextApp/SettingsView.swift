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
                        Button(.manage) { showingHidden = true }
                            .accessibilityLabel(.manageHidden)
                    } label: {
                        SettingLabel(title: Text(.hiddenFromStatistics), symbol: "eye.slash.fill", color: .indigo,
                                     detail: Text(hiddenSummary))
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

    private var hiddenSummary: LocalizedStringResource? {
        let people = store.hiddenPersonIDs.count
        let groups = store.choices.hiddenGroups.count
        switch (people, groups) {
        case (0, 0): return nil
        case (0, _): return .groupCount(count: groups)
        case (_, 0): return .peopleCount(count: people)
        default: return .peopleAndGroupCounts(people: people, groups: groups)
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
                ProgressView().controlSize(.small).accessibilityLabel(.matchingContacts)
            case .notDetermined:
                Button(.useContactsEllipsis) { Task { await store.resolveContacts() } }
                    .disabled(store.isImporting)
            case .authorized:
                Menu {
                    settingsLink
                } label: {
                    Text(store.contactsLookup == .failed ? .tryAgain : .refreshNames)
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
            SettingLabel(title: Text(.contacts), symbol: "person.crop.circle.fill", color: .blue, detail: Text(status))
        }
    }

    private var settingsLink: some View {
        Link(.openSystemSettingsEllipsis, destination: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Contacts")!)
    }

    private var status: LocalizedStringResource {
        guard store.databaseURL != nil else {
            return .contactsNeedsImport
        }
        return switch (store.contactAccess, store.contactsLookup) {
        case (_, .resolving): .contactsLookingUp
        case (.notDetermined, _): .contactsOffer
        case (.denied, _): .contactsDenied
        case (.restricted, _): .contactsRestricted
        case (.authorized, .failed): .contactsFailed
        case (.authorized, .matched(let names, let addresses)) where addresses > 0:
            .contactsFound(names: names, addresses: addresses)
        case (.authorized, _): .contactsSource
        }
    }
}

private struct OnboardingSetting: View {
    let onboarding: OnboardingModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        LabeledContent {
            Button(.replay) {
                onboarding.restart()
                openWindow(id: "main")
            }
            .accessibilityLabel(.replayOnboarding)
            .disabled(onboarding.step != .finished || onboarding.store.isImporting)
        } label: {
            SettingLabel(title: Text(.onboarding), symbol: "hand.wave.fill", color: .orange,
                         detail: Text(.onboardingDetail))
        }
    }
}

private struct PrivacySetting: View {
    let store: AppStore
    @State private var confirmingForget = false

    var body: some View {
        LabeledContent {
            Button(.forgetAllDataEllipsis) { confirmingForget = true }
                .disabled(!store.hasDataToForget || store.isImporting)
        } label: {
            SettingLabel(title: Text(.privacy), symbol: "lock.fill", color: .gray, detail: Text(.privacyDetail))
        }
        .confirmationDialog(.forgetAllDataTitle, isPresented: $confirmingForget, titleVisibility: .visible) {
            Button(.forgetAllData, role: .destructive, action: store.forgetData)
            Button(.cancel, role: .cancel) {}
        } message: {
            Text(.forgetAllDataMessage)
        }
    }
}

/// The icon, title, and detail on the left of a Settings row.
public struct SettingLabel: View {
    let title: Text
    let symbol: String
    let color: Color
    let detail: Text

    /// The app target has its own string catalog, so each side passes text it has already looked up.
    public init(title: Text, symbol: String, color: Color, detail: Text) {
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
                title
                detail.font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        // Grouped forms align controls to the first baseline, even for multiline labels.
        .alignmentGuide(.firstTextBaseline) { ($0[.firstTextBaseline] + $0[.lastTextBaseline]) / 2 }
        .accessibilityElement(children: .combine)
    }
}
