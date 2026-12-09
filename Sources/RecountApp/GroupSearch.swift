import Foundation
import RecountCore

struct GroupSearch {
    private let query: String
    private let matchingPersonIDs: Set<String>

    init(query: String, people: [Person]) {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        self.query = query
        matchingPersonIDs = Set(people.filter {
            $0.name.localizedCaseInsensitiveContains(query)
                || $0.address?.localizedCaseInsensitiveContains(query) == true
        }.map(\.id))
    }

    func matches(_ conversation: Conversation) -> Bool {
        query.isEmpty || conversation.name.localizedCaseInsensitiveContains(query)
            || conversation.participantIDs.contains(where: matchingPersonIDs.contains)
    }
}
