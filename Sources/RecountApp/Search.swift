import Foundation
import RecountCore

/// Finds people by name or address, and groups by name or by a member's name or address. A blank query matches everyone.
struct Search {
    private let query: String
    private let matchingPersonIDs: Set<String>

    init(query: String, people: [Person] = []) {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        self.query = query
        matchingPersonIDs = Set(people.filter { Self.person($0, matches: query) }.map(\.id))
    }

    var isBlank: Bool { query.isEmpty }

    func matches(_ person: Person) -> Bool {
        query.isEmpty || Self.person(person, matches: query)
    }

    func matches(_ conversation: Conversation) -> Bool {
        query.isEmpty || conversation.name.localizedCaseInsensitiveContains(query)
            || conversation.participantIDs.contains(where: matchingPersonIDs.contains)
    }

    private static func person(_ person: Person, matches query: String) -> Bool {
        person.name.localizedCaseInsensitiveContains(query)
            || person.addresses.contains { $0.localizedCaseInsensitiveContains(query) }
    }
}

/// What the sidebar search finds in the selected period, busiest first.
struct SearchResults {
    var people: [PersonStatistics]
    var groups: [GroupStatistics]

    /// The top row, which Return opens.
    var first: StatisticsScope? {
        people.first.map { .person($0.id) } ?? groups.first.map { .group($0.id) }
    }
}
