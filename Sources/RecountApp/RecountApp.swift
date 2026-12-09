import SwiftUI

@main
struct RecountApp: App {
    @State private var store: AppStore
    @State private var onboarding: OnboardingModel

    init() {
        let store = AppStore()
        _store = State(initialValue: store)
        _onboarding = State(initialValue: OnboardingModel(store: store))
    }

    var body: some Scene {
        Window("Recount", id: "main") {
            ContentView(store: store, onboarding: onboarding)
                .frame(minWidth: 720, minHeight: 540)
                .task { onboarding.start() }
        }
        .defaultSize(width: 1120, height: 780)
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Import Messages…") { store.showImport = true }.keyboardShortcut("o")
                    .disabled(store.isImporting)
                Button("Refresh Messages") { store.reimport() }.keyboardShortcut("r")
                    .disabled(store.dataset == nil || store.isImporting)
            }
            CommandGroup(after: .textEditing) {
                Button("Find…") { store.focusSearch() }.keyboardShortcut("f")
                    .disabled(store.dataset == nil || store.section == .overview)
            }
            CommandMenu("Navigate") {
                Button("Back") { store.goBack() }.keyboardShortcut("[")
                    .disabled(!store.canGoBack)
                Divider()
                ForEach(Array(AppSection.allCases.enumerated()), id: \.element) { index, section in
                    Button(section.rawValue) { store.navigate(to: section) }
                        .keyboardShortcut(KeyEquivalent(Character(String(index + 1))))
                }
            }
            CommandGroup(replacing: .help) {
                Button("How Recount Counts Messages") { store.showPrivacy = true }
            }
        }
        Settings {
            PrivacyView(store: store)
                .frame(width: 590)
                .padding(28)
        }
    }
}
