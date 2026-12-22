import SwiftUI

/// The app's windows and commands. They live in a library so tests can import them without launching the app;
/// `Sources/Urtext` starts it.
public struct UrtextScenes<UpdateSettings: View>: Scene {
    private let updateSettings: UpdateSettings
    @State private var store: AppStore
    @State private var onboarding: OnboardingModel

    /// The app target supplies the update rows in Settings, because only it links Sparkle.
    public init(@ViewBuilder updateSettings: () -> UpdateSettings) {
        self.updateSettings = updateSettings()
        let store = AppStore()
        _store = State(initialValue: store)
        _onboarding = State(initialValue: OnboardingModel(store: store))
    }

    public var body: some Scene {
        Window(Text(verbatim: "Urtext"), id: "main") {
            ContentView(store: store, onboarding: onboarding)
                .frame(minWidth: 760, minHeight: 540)
                .task { onboarding.start() }
        }
        .defaultSize(width: 1180, height: 840)
        .commands { UrtextCommands(store: store, onboarding: onboarding) }
        Settings {
            SettingsView(store: store, onboarding: onboarding, updateSettings: updateSettings)
        }
    }
}

private struct UrtextCommands: Commands {
    let store: AppStore
    let onboarding: OnboardingModel
    @Environment(\.openURL) private var openURL
    @FocusedValue(\.find) private var find

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Group {
                Button(.importMessages) { Task { await onboarding.importMessages() } }
                    .keyboardShortcut("i", modifiers: [.command, .shift])
                Button(.openDatabase) { store.isChoosingDatabase = true }
                    .keyboardShortcut("o")
                Divider()
                Button(.refresh) { store.reload() }
                    .keyboardShortcut("r")
                    .disabled(store.databaseURL == nil)
            }
            .disabled(store.isImporting)
        }
        CommandGroup(after: .textEditing) {
            Button(.find) { find?() }
                .keyboardShortcut("f")
                .disabled(find == nil)
        }
        CommandGroup(before: .sidebar) {
            ForEach(Array(AppSection.allCases.enumerated()), id: \.element) { index, section in
                Button(section.title) { store.navigation.section = section }
                    .keyboardShortcut(KeyEquivalent(Character(String(index + 1))))
            }
            .disabled(store.dataset == nil)
            Button(.back) { store.navigation.path.removeLast() }
                .keyboardShortcut("[")
                .disabled(store.navigation.path.isEmpty)
            Divider()
        }
        CommandGroup(replacing: .help) {
            Button(.reportIssue) {
                openURL(URL(string: "https://github.com/colinvkim/Urtext/issues/new/choose")!)
            }
        }
    }
}
