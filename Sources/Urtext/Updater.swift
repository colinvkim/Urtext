import Sparkle
import SwiftUI
import UrtextApp

struct CheckForUpdatesButton: View {
    let title: LocalizedStringKey
    let updater: SPUUpdater
    @StateObject private var status: UpdaterStatus

    init(_ title: LocalizedStringKey, updater: SPUUpdater) {
        self.title = title
        self.updater = updater
        _status = StateObject(wrappedValue: UpdaterStatus(updater: updater))
    }

    var body: some View {
        Button(title) { updater.checkForUpdates() }
            .disabled(!status.canCheck)
    }
}

/// The version and update rows in Settings.
struct UpdateSettings: View {
    let updater: SPUUpdater
    @StateObject private var status: UpdaterStatus

    init(updater: SPUUpdater) {
        self.updater = updater
        _status = StateObject(wrappedValue: UpdaterStatus(updater: updater))
    }

    var body: some View {
        LabeledContent {
            CheckForUpdatesButton("Check for Updates", updater: updater)
        } label: {
            SettingLabel(title: "Urtext", symbol: "arrow.triangle.2.circlepath", color: .green, detail: version)
        }
        Toggle("Automatically check for updates", isOn: Binding(
            get: { status.checksAutomatically },
            set: { updater.automaticallyChecksForUpdates = $0 }))
    }

    private var version: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? ""
        let build = info?["CFBundleVersion"] as? String ?? ""
        return "Version \(version) (\(build))"
    }
}

/// Follows Sparkle's own state, which its permission prompt can also change.
@MainActor
private final class UpdaterStatus: ObservableObject {
    /// False while another check is running.
    @Published var canCheck = false
    @Published var checksAutomatically = false

    init(updater: SPUUpdater) {
        updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheck)
        updater.publisher(for: \.automaticallyChecksForUpdates).assign(to: &$checksAutomatically)
    }
}
