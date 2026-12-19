#if DEBUG
import RecountCore
import SwiftUI

/// Launch arguments that views read for themselves.
enum DebugArguments {
    /// `-RecountScrollTo <id>` scrolls a report to a section once it loads.
    static var scrollTarget: String? { UserDefaults.standard.string(forKey: "RecountScrollTo") }
    /// `-RecountCustomRange YES` opens the custom range popover.
    static var opensCustomRange: Bool { UserDefaults.standard.bool(forKey: "RecountCustomRange") }
}

extension OnboardingStep {
    /// `-RecountOnboardingStep <name>` on the command line forces a step for screenshots.
    static func pinned(by defaults: UserDefaults) -> OnboardingStep? {
        switch defaults.string(forKey: "RecountOnboardingStep") {
        case "welcome": .welcome
        case "messagesAccess": .messagesAccess(.chooseFolder)
        case "messagesAccessSettings": .messagesAccess(.settings)
        case "messagesAccessHelper": .messagesAccess(.waiting)
        case "missingDatabase": .missingDatabase
        case "accessGranted": .accessGranted
        case "contacts": .contacts
        case "importing": .importing
        default: nil
        }
    }
}

/// Launch arguments that set up a screen for screenshots:
/// `-RecountSection people`, `-RecountOpen person:<id>` or `group:<id>`, `-RecountHide person:<id>`, `-RecountSeparate <person id>`,
/// `-RecountSearch <text>`, `-RecountAppearance dark`, `-RecountSettings YES`, `-RecountWindowWidth 820`.
struct ScreenshotArguments: ViewModifier {
    let store: AppStore
    @State private var isApplied = false
    @Environment(\.openSettings) private var openSettings

    private static func scope(_ argument: String) -> StatisticsScope? {
        let parts = argument.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return nil }
        return parts[0] == "group" ? .group(parts[1]) : .person(parts[1])
    }

    func body(content: Content) -> some View {
        content
            .task {
                switch UserDefaults.standard.string(forKey: "RecountAppearance") {
                case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
                case "light": NSApp.appearance = NSAppearance(named: .aqua)
                default: break
                }
                if UserDefaults.standard.bool(forKey: "RecountSettings") { openSettings() }
                let width = UserDefaults.standard.double(forKey: "RecountWindowWidth")
                if width > 0, let window = NSApp.windows.first(where: { $0.identifier?.rawValue == "main" }) {
                    var frame = window.frame
                    frame.size.width = width
                    window.setFrame(frame, display: true)
                }
            }
            .onChange(of: store.overviewReport != nil) { _, ready in
                guard ready, !isApplied else { return }
                isApplied = true
                let defaults = UserDefaults.standard
                if let section = defaults.string(forKey: "RecountSection").flatMap(AppSection.init(rawValue:)) {
                    store.navigation.section = section
                }
                if let scope = defaults.string(forKey: "RecountHide").flatMap(Self.scope) { store.setHidden(true, scope) }
                if let id = defaults.string(forKey: "RecountSeparate") { store.setAddressesSeparate(true, for: id) }
                if let scope = defaults.string(forKey: "RecountOpen").flatMap(Self.scope) { store.open(scope) }
                if let search = defaults.string(forKey: "RecountSearch") { store.navigation.search = search }
            }
    }
}
#endif
