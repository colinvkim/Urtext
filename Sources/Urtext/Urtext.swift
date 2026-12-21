import Sparkle
import SwiftUI
import UrtextApp

@main
struct Urtext: App {
    private let updaterController = SPUStandardUpdaterController(
        startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)

    var body: some Scene {
        UrtextScenes()
            .commands {
                CommandGroup(after: .appInfo) {
                    CheckForUpdatesButton(updater: updaterController.updater)
                }
            }
    }
}
