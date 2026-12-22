import Foundation
import Observation
import UrtextCore

/// Names and photos are presentation data. The statistics worker only needs the address grouping.
@MainActor @Observable
final class ConversationDirectory {
    private(set) var grouping = PeopleGrouping(dataset: .empty, groups: [])
    private(set) var sharedCards: [String: String] = [:]
    private(set) var people: [String: Person] = [:]
    private(set) var groups: [String: Conversation] = [:]
    private(set) var photos: [String: Data] = [:]

    func members(of id: String) -> [String] { grouping.members[id] ?? [id] }

    func label(for id: String, choices: SavedChoices) -> String? {
        for member in members(of: id) {
            if let label = choices.personLabels[member] { return label }
        }
        return nil
    }

    func rebuild(_ dataset: MessageDataset, contacts: ContactResolution, choices: SavedChoices) {
        var cards: [String: Set<String>] = [:]
        for person in dataset.people {
            if let card = person.addresses.lazy.compactMap({ contacts.contactIdentifiers[$0] }).first {
                cards[card, default: []].insert(person.id)
            }
        }
        let shared = cards.filter { $0.value.count > 1 }
        sharedCards = Dictionary(uniqueKeysWithValues: shared.flatMap { card, ids in ids.map { ($0, card) } })
        let combined = shared.compactMap { card, ids in choices.separatedCards.contains(card) ? nil : ids }
        grouping = PeopleGrouping(dataset: dataset, groups: combined)
        applyNames(contacts: contacts, choices: choices)

        var photos: [String: Data] = [:]
        for person in grouping.people {
            photos[person.id] = person.addresses.lazy.compactMap { contacts.thumbnails[$0] }.first
        }
        self.photos = photos
    }

    func applyNames(contacts: ContactResolution, choices: SavedChoices) {
        var people: [String: Person] = [:]
        for var person in grouping.people {
            let name = person.addresses.lazy.compactMap { contacts.names[$0] }.first
            person.displayName = label(for: person.id, choices: choices) ?? name ?? person.displayName
            people[person.id] = person
        }
        self.people = people
        var groups: [String: Conversation] = [:]
        for var group in grouping.conversations where group.isGroup {
            group.displayName = choices.groupLabels[group.id] ?? group.title
            if group.displayName == nil {
                let names = group.participantIDs.compactMap { people[$0]?.name }
                if !names.isEmpty { group.displayName = names.formatted(.list(type: .and, width: .narrow)) }
            }
            groups[group.id] = group
        }
        self.groups = groups
    }
}
