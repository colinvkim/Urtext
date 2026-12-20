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
        Window("How Recount Counts", id: "counting") {
            CountingGuide(store: store)
        }
        .defaultSize(width: 520, height: 560)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
    }
}

private struct RecountCommands: Commands {
    let store: AppStore
    let onboarding: OnboardingModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openURL) private var openURL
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
                    .disabled(store.databaseURL == nil)
            }
            .disabled(store.isImporting)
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
            Button("How Recount Counts") { openWindow(id: "counting") }
            Divider()
            Button("Report an Issue…") {
                openURL(URL(string: "https://github.com/colinvkim/Recount/issues/new/choose")!)
            }
        }
    }
}
