import SwiftUI

/// The whole app. It lives in a library so tests can import it without launching it; `Sources/Recount` starts it.
public struct RecountApp: App {
    @State private var store: AppStore
    @State private var onboarding: OnboardingModel

    public init() {
        let store = AppStore()
        _store = State(initialValue: store)
        _onboarding = State(initialValue: OnboardingModel(store: store))
    }

    public var body: some Scene {
        Window("Recount", id: "main") {
            ContentView(store: store, onboarding: onboarding)
                .frame(minWidth: 760, minHeight: 540)
                .task { onboarding.start() }
        }
        .defaultSize(width: 1180, height: 840)
        .commands { RecountCommands(store: store, onboarding: onboarding) }
        Settings {
            SettingsView(store: store, onboarding: onboarding)
        }
    }
}

private struct RecountCommands: Commands {
    let store: AppStore
    let onboarding: OnboardingModel
    @FocusedValue(\.find) private var find

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Group {
                Button("Import Messages") { Task { await onboarding.importMessages() } }
                    .keyboardShortcut("i", modifiers: [.command, .shift])
                Button("Open Database…") { store.isChoosingDatabase = true }
                    .keyboardShortcut("o")
                Divider()
                Button("Refresh") { store.reload() }
                    .keyboardShortcut("r")
                    .disabled(store.source == nil)
            }
            .disabled(store.importState.isLoading)
        }
        CommandGroup(after: .textEditing) {
            Button("Find…") { find?() }
                .keyboardShortcut("f")
                .disabled(find == nil)
        }
        CommandGroup(before: .sidebar) {
            ForEach(Array(AppSection.allCases.enumerated()), id: \.element) { index, section in
                Button(section.title) { store.navigation.section = section }
                    .keyboardShortcut(KeyEquivalent(Character(String(index + 1))))
            }
            .disabled(store.dataset == nil)
            Button("Back") { store.navigation.path.removeLast() }
                .keyboardShortcut("[")
                .disabled(store.navigation.path.isEmpty)
            Divider()
        }
        CommandGroup(replacing: .help) {
            HowRecountCounts()
        }
    }
}

/// Opens Settings on the tab that explains the numbers.
private struct HowRecountCounts: View {
    @Environment(\.openSettings) private var openSettings
    @AppStorage("settingsTab") private var tab = SettingsTab.general

    var body: some View {
        Button("How Recount Counts") {
            tab = .numbers
            openSettings()
        }
    }
}
