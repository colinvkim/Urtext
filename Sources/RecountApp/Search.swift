import Foundation
import RecountCore

/// Finds people by name or address, and groups by name or by a member's name or address. A blank query matches everyone.
struct Search {
    private let query: String
    private let matchingPeople: [String: Person]

    init(query: String, people: [Person] = []) {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        self.query = query
        matchingPeople = Dictionary(people.filter { Self.person($0, matches: query) }.map { ($0.id, $0) },
                                    uniquingKeysWith: { first, _ in first })
    }

    var isBlank: Bool { query.isEmpty }

    func matches(_ person: Person) -> Bool {
        query.isEmpty || Self.person(person, matches: query)
    }

    func matches(_ conversation: Conversation) -> Bool {
        matchesName(of: conversation) || conversation.participantIDs.contains { matchingPeople[$0] != nil }
    }

    /// The members who put a group in the results, or none when its own name matches.
    func matchingMembers(of conversation: Conversation) -> [Person] {
        matchesName(of: conversation) ? [] : conversation.participantIDs.compactMap { matchingPeople[$0] }
    }

    private func matchesName(of conversation: Conversation) -> Bool {
        query.isEmpty || conversation.name.localizedCaseInsensitiveContains(query)
    }

    private static func person(_ person: Person, matches query: String) -> Bool {
        person.name.localizedCaseInsensitiveContains(query)
            || person.addresses.contains { $0.localizedCaseInsensitiveContains(query) }
    }
}

/// What the sidebar search finds: the busiest in the selected period first, then everyone without messages in it.
struct SearchResults {
    struct PersonResult: Identifiable {
        var person: Person
        var isOutsidePeriod = false
        var id: String { person.id }
    }

    struct GroupResult: Identifiable {
        var conversation: Conversation
        /// The members whose names or addresses matched, when the group's own name didn't.
        var matchingMembers: [Person] = []
        var isOutsidePeriod = false
        var id: String { conversation.id }
    }

    var people: [PersonResult]
    var groups: [GroupResult]

    /// The top row, which Return opens.
    var first: StatisticsScope? {
        people.first.map { .person($0.id) } ?? groups.first.map { .group($0.id) }
    }
}
