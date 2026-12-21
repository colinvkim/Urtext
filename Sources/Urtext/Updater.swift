import Sparkle
import SwiftUI

struct CheckForUpdatesButton: View {
    let updater: SPUUpdater
    @StateObject private var availability: UpdateAvailability

    init(updater: SPUUpdater) {
        self.updater = updater
        _availability = StateObject(wrappedValue: UpdateAvailability(updater: updater))
    }

    var body: some View {
        Button("Check for Updates…") { updater.checkForUpdates() }
            .disabled(!availability.canCheck)
    }
}

/// Sparkle can't start a check while another one is running.
@MainActor
private final class UpdateAvailability: ObservableObject {
    @Published var canCheck = false

    init(updater: SPUUpdater) {
        updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheck)
    }
}
