import Foundation

/// Overlapping sets of addresses or chat rows share the smallest ID, regardless of input order.
func linkedIDs<ID: Hashable & Comparable>(_ groups: [Set<ID>]) -> [ID: ID] {
    var parent: [ID: ID] = [:]
    func root(_ id: ID) -> ID {
        var id = id
        while let next = parent[id], next != id { id = next }
        return id
    }
    for group in groups where group.count > 1 {
        let roots = Set(group.map(root))
        guard let smallest = roots.min(), roots.count > 1 else { continue }
        for root in roots { parent[root] = smallest }
    }
    return Dictionary(uniqueKeysWithValues: parent.keys.map { ($0, root($0)) })
}

extension MessageDataset {
    /// The ID each person in a combined group shows under: the group's smallest member ID.
    ///
    /// Each group is a set of person IDs that are one human. Groups that share a member are one group,
    /// so the order of `groups` never matters. IDs missing from `people` are ignored, and a group left
    /// with fewer than two members combines nothing. Only combined people are keys.
    public func combinedPersonIDs(_ groups: [Set<String>]) -> [String: String] {
        guard !groups.isEmpty else { return [:] }
        let known = Set(people.map(\.id))
        return linkedIDs(groups.map { $0.intersection(known) })
    }

    /// Direct chats on a shared card form one thread, so sessions and replies span all its addresses.
    public func combiningPeople(_ groups: [Set<String>]) -> MessageDataset {
        PeopleGrouping(dataset: self, groups: groups).applying(to: self)
    }
}

/// The UI needs the new participants immediately. Remapping the archive can wait for the statistics worker.
package struct PeopleGrouping: Sendable {
    package let personIDs: [String: String]
    package let members: [String: [String]]
    package let people: [Person]
    package let conversations: [Conversation]
    private let movedDirect: [String: String]

    package init(dataset: MessageDataset, groups: [Set<String>]) {
        let combined = dataset.combinedPersonIDs(groups)
        personIDs = combined
        guard !combined.isEmpty else {
            members = [:]
            people = dataset.people
            conversations = dataset.conversations
            movedDirect = [:]
            return
        }
        let byPerson = Dictionary(grouping: dataset.people.filter { combined[$0.id] != nil }) { combined[$0.id]! }
            .mapValues { $0.sorted { $0.id < $1.id } }
        members = byPerson.mapValues { $0.map(\.id) }
        people = dataset.people.compactMap { person in
            guard let id = combined[person.id] else { return person }
            guard id == person.id, let group = byPerson[id] else { return nil }
            return Person(id: id, addresses: group.flatMap(\.addresses), displayName: group.lazy.compactMap(\.displayName).first)
        }

        // Retain the smallest conversation ID even if the primary address only appeared in groups.
        var kept: [String: String] = [:]
        for conversation in dataset.conversations {
            guard let person = conversation.personID.flatMap({ combined[$0] }) else { continue }
            kept[person] = min(kept[person] ?? conversation.id, conversation.id)
        }
        var moved: [String: String] = [:]
        conversations = dataset.conversations.compactMap { conversation in
            if let person = conversation.personID.flatMap({ combined[$0] }), let id = kept[person], id != conversation.id {
                moved[conversation.id] = id
                return nil
            }
            var seen = Set<String>()
            var conversation = conversation
            conversation.participantIDs = conversation.participantIDs.map { combined[$0] ?? $0 }.filter { seen.insert($0).inserted }
            return conversation
        }
        movedDirect = moved
    }

    package func applying(to dataset: MessageDataset) -> MessageDataset {
        guard !personIDs.isEmpty else { return dataset }
        var result = dataset
        result.people = people
        result.conversations = conversations
        result.messages = dataset.messages.map { message in
            var message = message
            if let sender = message.senderID, let id = personIDs[sender] { message.senderID = id }
            if let kept = movedDirect[message.conversationID] { message.conversationID = kept }
            return message
        }
        result.hasCanonicalMessages = dataset.hasCanonicalMessages
        return result
    }
}
