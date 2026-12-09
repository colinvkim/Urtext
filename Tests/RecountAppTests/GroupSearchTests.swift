import Testing
import RecountCore
@testable import RecountApp

@Suite("Group search")
struct GroupSearchTests {
    private let alex = Person(id: "alex", addresses: ["+14155550123"], displayName: "Alex Rivera")
    private let blair = Person(id: "blair", addresses: ["blair@example.com"], displayName: "Blair")
    private let group = Conversation(id: "weekend", title: "Weekend plans", participantIDs: ["alex"], isGroup: true)

    @Test("Named groups can be found by participant name and address")
    func matchesParticipants() {
        #expect(GroupSearch(query: "RIVERA", people: [alex, blair]).matches(group))
        #expect(GroupSearch(query: "5550123", people: [alex, blair]).matches(group))
        #expect(!GroupSearch(query: "blair", people: [alex, blair]).matches(group))
        #expect(!GroupSearch(query: "blair@example.com", people: [alex, blair]).matches(group))
    }

    @Test("Group titles and empty searches work without a resolved participant")
    func titleAndEmptySearch() {
        #expect(GroupSearch(query: " weekend ", people: []).matches(group))
        #expect(GroupSearch(query: " \n ", people: []).matches(group))
        #expect(!GroupSearch(query: "missing", people: []).matches(group))
    }
}
