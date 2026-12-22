import Sparkle
import SwiftUI
import UrtextApp

@main
struct Urtext: App {
    private let updaterController = SPUStandardUpdaterController(
        startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)

    var body: some Scene {
        UrtextScenes { UpdateSettings(updater: updaterController.updater) }
            .commands {
                CommandGroup(after: .appInfo) {
                    CheckForUpdatesButton(.checkForUpdatesEllipsis, updater: updaterController.updater)
                }
            }
    }
}
