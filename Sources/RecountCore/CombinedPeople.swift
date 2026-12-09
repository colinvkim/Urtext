import Foundation

extension MessageDataset {
    /// The ID each person in a combined group shows under: the group's smallest member ID.
    ///
    /// Each group is a set of person IDs that are one human. Groups that share a member are one group,
    /// so the order of `groups` never matters. IDs missing from `people` are ignored, and a group left
    /// with fewer than two members combines nothing. Only combined people are keys.
    public func combinedPersonIDs(_ groups: [Set<String>]) -> [String: String] {
        let known = Set(people.map(\.id))
        // Union-find whose roots are always the smallest member, so the result is the same in any order.
        var parent: [String: String] = [:]
        func root(_ id: String) -> String {
            var id = id
            while let next = parent[id], next != id { id = next }
            return id
        }
        for group in groups {
            let roots = Set(group.filter(known.contains).map(root))
            guard let smallest = roots.min(), roots.count > 1 else { continue }
            for root in roots { parent[root] = smallest }
        }
        return Dictionary(uniqueKeysWithValues: parent.keys.map { ($0, root($0)) })
    }

    /// The same messages with each group of person IDs counted as one person, as `combinedPersonIDs(_:)` resolves them.
    ///
    /// Senders and group participants take the combined ID, and a group lists the person once. The members'
    /// direct conversations become one, kept under the smallest of their conversation IDs, so sessions and
    /// reply times run across all of them. The combined person has every member's addresses, its own first.
    /// No message is added or removed.
    public func combiningPeople(_ groups: [Set<String>]) -> MessageDataset {
        let combined = combinedPersonIDs(groups)
        guard !combined.isEmpty else { return self }
        let members = Dictionary(grouping: people.filter { combined[$0.id] != nil }) { combined[$0.id]! }
            .mapValues { $0.sorted { $0.id < $1.id } }
        var keptDirect: [String: String] = [:]
        for conversation in conversations {
            guard let person = conversation.personID.flatMap({ combined[$0] }) else { continue }
            keptDirect[person] = min(keptDirect[person] ?? conversation.id, conversation.id)
        }
        var movedDirect: [String: String] = [:]
        for conversation in conversations {
            guard let person = conversation.personID.flatMap({ combined[$0] }), keptDirect[person] != conversation.id else { continue }
            movedDirect[conversation.id] = keptDirect[person]
        }

        var result = self
        result.people = people.compactMap { person in
            guard let id = combined[person.id] else { return person }
            guard id == person.id, let group = members[id] else { return nil }
            return Person(id: id, addresses: group.flatMap(\.addresses), displayName: group.lazy.compactMap(\.displayName).first)
        }
        result.conversations = conversations.compactMap { conversation in
            guard movedDirect[conversation.id] == nil else { return nil }
            var seen = Set<String>()
            var conversation = conversation
            conversation.participantIDs = conversation.participantIDs.map { combined[$0] ?? $0 }.filter { seen.insert($0).inserted }
            return conversation
        }
        for index in result.messages.indices {
            let message = result.messages[index]
            if let sender = message.senderID, let id = combined[sender], id != sender { result.messages[index].senderID = id }
            if let kept = movedDirect[message.conversationID] { result.messages[index].conversationID = kept }
        }
        return result
    }
}
