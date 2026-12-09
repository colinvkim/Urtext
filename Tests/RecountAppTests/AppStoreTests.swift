import Foundation
import Testing
import RecountCore
@testable import RecountApp

@Suite("Application state", .serialized)
@MainActor
struct AppStoreTests {
    private func makeStore() -> (AppStore, UserDefaults, String) {
        let suite = "dev.recount.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        return (AppStore(defaults: defaults, contactsAuthorized: { false }, messageLoader: { _, _ in .empty }), defaults, suite)
    }

    private var fixture: MessageDataset {
        MessageDataset(messages: [
            MessageRecord(id: "1", date: .now, conversationID: "alice", senderID: "a", isFromMe: false),
            MessageRecord(id: "2", date: .now, conversationID: "bob", senderID: nil, isFromMe: true),
            MessageRecord(id: "3", date: .now, conversationID: "group", senderID: "a", isFromMe: false)
        ], people: [Person(id: "a", address: "alice@example.com"), Person(id: "b", address: "bob@example.com")], conversations: [
            Conversation(id: "alice", title: "Alice", participantIDs: ["a"], isGroup: false),
            Conversation(id: "bob", title: "Bob", participantIDs: ["b"], isGroup: false),
            Conversation(id: "group", title: "Friends", participantIDs: ["a", "b"], isGroup: true)
        ])
    }

    @Test("Exclusions invalidate cached totals while preserving group participation")
    func exclusionsInvalidateEngine() async throws {
        let (store, defaults, suite) = makeStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        store.dataset = fixture
        store.refreshStatistics()
        try await waitForStatistics(store)
        store.toggleExclusion(personID: "a")
        try await waitForStatistics(store)
        #expect(store.report?.total == 2)
        #expect(store.report?.groupCount == 1)
        store.openPerson("b")
        try await waitForStatistics(store)
        #expect(store.report?.directShare == 1)
        store.toggleExclusion(personID: "a")
        try await waitForStatistics(store)
        #expect(store.report?.directShare == 0.5)
    }

    @Test("Sample preferences remain isolated when a real database is imported")
    func demoPreferencesAreIsolated() async throws {
        let (store, defaults, suite) = makeStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(["real-person"], forKey: "excludedPeople")
        defaults.set(["real-person": "A saved label"], forKey: "localLabels")
        store.loadDemo()
        try await waitForStatistics(store)
        #expect(store.excludedPersonIDs.isEmpty)
        let person = try #require(store.dataset?.people.first)
        store.setLabel("Test label", for: person.id)
        store.setLabel("", for: person.id)
        #expect(store.dataset?.people.first?.name == person.name)
        store.toggleExclusion(personID: person.id)
        #expect(defaults.stringArray(forKey: "excludedPeople") == ["real-person"])

        await store.importMessages(from: URL(fileURLWithPath: "/tmp/recount-empty.db"))
        try await waitForStatistics(store)
        #expect(!store.isDemo)
        #expect(store.excludedPersonIDs == ["real-person"])
        #expect(store.localLabels == ["real-person": "A saved label"])
        #expect(store.report?.total == 0)
    }

    @Test("Forgetting data invalidates pending work and releases displayed statistics")
    func forgetInvalidatesPendingCalculation() async throws {
        let (store, defaults, suite) = makeStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        store.dataset = fixture
        store.refreshStatistics()
        store.forgetData()
        try await Task.sleep(for: .milliseconds(100))
        #expect(store.dataset == nil)
        #expect(store.report == nil)
        #expect(store.people.isEmpty)
        #expect(!store.isCalculating)
        store.loadDemo()
        store.forgetData()
        try await Task.sleep(for: .milliseconds(100))
        #expect(store.dataset == nil)
        #expect(!store.isImporting)
    }
}
