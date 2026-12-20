#if DEBUG
import Foundation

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
#endif
