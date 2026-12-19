import Testing
import RecountCore
@testable import RecountApp

@Suite("Search")
struct SearchTests {
    private let alex = Person(id: "alex", addresses: ["+14155550123"], displayName: "Alex Rivera")
    private let blair = Person(id: "blair", addresses: ["blair@example.com"], displayName: "Blair")
    private let group = Conversation(id: "weekend", title: "Weekend plans", participantIDs: ["alex"], isGroup: true)

    @Test("People can be found by name or address, ignoring case and surrounding space")
    func matchesPeople() {
        #expect(Search(query: " rivera ").matches(alex))
        #expect(Search(query: "5550123").matches(alex))
        #expect(!Search(query: "blair").matches(alex))
        #expect(Search(query: "").matches(alex))
    }

    @Test("Named groups can be found by participant name and address")
    func matchesParticipants() {
        #expect(Search(query: "RIVERA", people: [alex, blair]).matches(group))
        #expect(Search(query: "5550123", people: [alex, blair]).matches(group))
        #expect(!Search(query: "blair", people: [alex, blair]).matches(group))
        #expect(!Search(query: "blair@example.com", people: [alex, blair]).matches(group))
    }

    @Test("A group says which members matched only when its own name didn't")
    func matchingMembers() {
        let both = Conversation(id: "both", title: "Rivera reunion", participantIDs: ["blair", "alex"], isGroup: true)
        let people = [alex, blair]
        #expect(Search(query: "rivera", people: people).matchingMembers(of: group).map(\.id) == ["alex"])
        #expect(Search(query: "rivera", people: people).matchingMembers(of: both).isEmpty)
        #expect(Search(query: "a", people: people).matchingMembers(of: group).map(\.id) == [])
        #expect(SearchResults.GroupResult(conversation: group, matchingMembers: [alex]).notes == ["Includes Alex Rivera"])
        #expect(SearchResults.GroupResult(conversation: group, matchingMembers: [alex, blair], isOutsidePeriod: true).notes
                == ["Includes Alex Rivera +1", "No messages in this period"])
        #expect(SearchResults.GroupResult(conversation: both).notes.isEmpty)
    }

    @Test("Group titles and empty searches work without a resolved participant")
    func titleAndEmptySearch() {
        #expect(Search(query: " weekend ", people: []).matches(group))
        #expect(Search(query: " \n ", people: []).matches(group))
        #expect(!Search(query: "missing", people: []).matches(group))
    }
}
