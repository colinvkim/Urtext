import Foundation

/// The names and hidden people and groups you choose, which Recount saves for the next launch.
/// Every ID is an imported one, so a choice survives its person being combined with others.
struct SavedChoices: Equatable {
    var hiddenPeople: Set<String> = []
    var hiddenGroups: Set<String> = []
    var personLabels: [String: String] = [:]
    var groupLabels: [String: String] = [:]
    /// Contact cards whose addresses show as separate people.
    var separatedCards: Set<String> = []

    /// Some names predate the current wording. Changing one would lose what people saved.
    private enum Keys {
        static let hiddenPeople = "excludedPeople"
        static let hiddenGroups = "excludedConversations"
        static let personLabels = "localLabels"
        static let groupLabels = "localGroupLabels"
        static let separatedCards = "separatedContacts"
        static let all = [hiddenPeople, hiddenGroups, personLabels, groupLabels, separatedCards]
    }

    init() {}

    init(from defaults: UserDefaults) {
        hiddenPeople = Set(defaults.stringArray(forKey: Keys.hiddenPeople) ?? [])
        hiddenGroups = Set(defaults.stringArray(forKey: Keys.hiddenGroups) ?? [])
        personLabels = defaults.dictionary(forKey: Keys.personLabels) as? [String: String] ?? [:]
        groupLabels = defaults.dictionary(forKey: Keys.groupLabels) as? [String: String] ?? [:]
        separatedCards = Set(defaults.stringArray(forKey: Keys.separatedCards) ?? [])
    }

    func save(to defaults: UserDefaults) {
        defaults.set(hiddenPeople.sorted(), forKey: Keys.hiddenPeople)
        defaults.set(hiddenGroups.sorted(), forKey: Keys.hiddenGroups)
        defaults.set(personLabels, forKey: Keys.personLabels)
        defaults.set(groupLabels, forKey: Keys.groupLabels)
        defaults.set(separatedCards.sorted(), forKey: Keys.separatedCards)
    }

    static func remove(from defaults: UserDefaults) {
        for key in Keys.all { defaults.removeObject(forKey: key) }
    }
}
