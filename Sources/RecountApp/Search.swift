import Foundation
import RecountCore

struct Search {
    private let query: String
    private var matchingPeople: [String: Person] = [:]

    init(query: String, people: some Sequence<Person> = [Person]()) {
        self.query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !self.query.isEmpty else { return }
        for person in people where matches(person) { matchingPeople[person.id] = person }
    }

    func results(in summary: StatisticsSummary?, groups: [String: Conversation]) -> SearchResults? {
        guard !query.isEmpty else { return nil }
        guard let summary else { return SearchResults(people: [], groups: []) }
        var results = SearchResults(people: [], groups: [])
        var seenPeople = Set<String>()
        func addPerson(_ id: String, outside: Bool) {
            guard let person = matchingPeople[id], seenPeople.insert(id).inserted else { return }
            results.people.append(.init(person: person, isOutsidePeriod: outside))
        }
        var seenGroups = Set<String>()
        func addGroup(_ id: String, outside: Bool) {
            guard seenGroups.insert(id).inserted, let group = groups[id], matches(group) else { return }
            results.groups.append(.init(conversation: group, matchingMembers: matchingMembers(of: group), isOutsidePeriod: outside))
        }
        for row in summary.overview.people { addPerson(row.id, outside: false) }
        for person in summary.engine.allPeople { addPerson(person.id, outside: true) }
        for row in summary.overview.groups { addGroup(row.id, outside: false) }
        for group in summary.engine.allGroups { addGroup(group.id, outside: true) }
        return results
    }

    func matches(_ person: Person) -> Bool {
        query.isEmpty || person.name.localizedCaseInsensitiveContains(query)
            || person.addresses.contains { $0.localizedCaseInsensitiveContains(query) }
    }

    func matches(_ conversation: Conversation) -> Bool {
        matchesName(of: conversation) || conversation.participantIDs.contains { matchingPeople[$0] != nil }
    }

    func matchingMembers(of conversation: Conversation) -> [Person] {
        matchesName(of: conversation) ? [] : conversation.participantIDs.compactMap { matchingPeople[$0] }
    }

    private func matchesName(of conversation: Conversation) -> Bool {
        query.isEmpty || conversation.name.localizedCaseInsensitiveContains(query)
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

    var first: StatisticsScope? {
        people.first.map { .person($0.id) } ?? groups.first.map { .group($0.id) }
    }
}
