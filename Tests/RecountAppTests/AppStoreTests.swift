import Foundation
import Testing
import RecountCore
@testable import RecountApp

@Suite("Application state", .serialized)
@MainActor
struct AppStoreTests {
    private let database = DataSource.database(URL(fileURLWithPath: "/tmp/recount-store.db"))

    private func makeStore() -> (AppStore, UserDefaults, String) {
        let suite = "com.colinkim.Recount.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let store = AppStore(defaults: defaults, contactAccess: { .denied }, messageLoader: { _, _ in .empty })
        return (store, defaults, suite)
    }

    private var fixture: MessageDataset {
        MessageDataset(messages: [
            MessageRecord(id: "1", date: .now, conversationID: "alice", senderID: "a", isFromMe: false),
            MessageRecord(id: "2", date: .now, conversationID: "bob", senderID: nil, isFromMe: true),
            MessageRecord(id: "3", date: .now, conversationID: "group", senderID: "a", isFromMe: false)
        ], people: [Person(id: "a", addresses: ["alice@example.com"]), Person(id: "b", addresses: ["bob@example.com"])], conversations: [
            Conversation(id: "alice", title: "Alice", participantIDs: ["a"], isGroup: false),
            Conversation(id: "bob", title: "Bob", participantIDs: ["b"], isGroup: false),
            Conversation(id: "group", title: "Friends", participantIDs: ["a", "b"], isGroup: true)
        ])
    }

    @Test("Hiding invalidates cached totals while preserving group participation")
    func hidingInvalidatesEngine() async throws {
        let (store, defaults, suite) = makeStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        store.install(fixture, from: database)
        try await waitForStatistics(store)
        store.setHidden(true, .person("a"))
        try await waitForStatistics(store)
        #expect(store.overviewReport?.total == 2)
        #expect(store.overviewReport?.directCount == 1)
        await store.loadReport(for: .person("b"))
        #expect(store.report(for: .person("b"))?.directShare == 1)

        store.setHidden(false, .person("a"))
        try await waitForStatistics(store)
        await store.loadReport(for: .person("b"))
        #expect(store.report(for: .person("b"))?.directShare == 0.5)
    }

    @Test("Hiding is undoable, and redo hides again")
    func hidingIsUndoable() async throws {
        let (store, defaults, suite) = makeStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        store.install(fixture, from: database)
        try await waitForStatistics(store)
        let undoManager = UndoManager()

        store.setHidden(true, .person("a"), undoManager: undoManager)
        #expect(store.isHidden(.person("a")))
        #expect(undoManager.undoActionName == "Hide")

        undoManager.undo()
        #expect(!store.isHidden(.person("a")))
        #expect(defaults.stringArray(forKey: "excludedPeople") == [])
        #expect(undoManager.redoActionName == "Hide")
        try await waitForStatistics(store)
        #expect(store.overviewReport?.total == 3)

        undoManager.redo()
        #expect(store.isHidden(.person("a")))
        #expect(defaults.stringArray(forKey: "excludedPeople") == ["a"])
        #expect(undoManager.undoActionName == "Hide")
        try await waitForStatistics(store)
        #expect(store.overviewReport?.total == 2)
    }

    @Test("Names you set and people and groups you hide are still there after a relaunch")
    func choicesSurviveRelaunch() async throws {
        let (store, defaults, suite) = makeStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        store.install(fixture, from: database)
        store.setLabel("Ally", for: .person("a"))
        store.setLabel("Old friends", for: .group("group"))
        store.setHidden(true, .person("b"))
        store.setHidden(true, .group("group"))

        let relaunched = AppStore(defaults: defaults, contactAccess: { .denied }, messageLoader: { _, _ in .empty })
        relaunched.install(fixture, from: database)
        try await waitForStatistics(relaunched)
        #expect(relaunched.person("a")?.name == "Ally")
        #expect(relaunched.group("group")?.name == "Old friends")
        #expect(relaunched.isHidden(.person("b")))
        #expect(relaunched.isHidden(.group("group")))
        #expect(!relaunched.isHidden(.person("a")))
    }

    @Test("Sample preferences stay isolated when a real database is imported")
    func samplePreferencesAreIsolated() async throws {
        let (store, defaults, suite) = makeStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(["real-person"], forKey: "excludedPeople")
        defaults.set(["real-person": "A saved label"], forKey: "localLabels")
        await store.load(.sample)
        try await waitForStatistics(store)
        #expect(store.isSample)
        #expect(store.choices.hiddenPeople.isEmpty)
        let person = try #require(store.dataset?.people.first)
        store.setLabel("Test label", for: .person(person.id))
        store.setLabel("", for: .person(person.id))
        #expect(store.person(person.id)?.name == person.name)
        store.setHidden(true, .person(person.id))
        #expect(defaults.stringArray(forKey: "excludedPeople") == ["real-person"])
        #expect(defaults.dictionary(forKey: "localLabels") as? [String: String] == ["real-person": "A saved label"])

        await store.load(database)
        try await waitForStatistics(store)
        #expect(!store.isSample)
        #expect(store.choices.hiddenPeople == ["real-person"])
        #expect(store.choices.personLabels == ["real-person": "A saved label"])
        #expect(store.overviewReport?.total == 0)
    }

    @Test("Forgetting data invalidates pending work and releases displayed statistics")
    func forgetInvalidatesPendingWork() async throws {
        let (store, defaults, suite) = makeStore()
        defer { defaults.removePersistentDomain(forName: suite) }
        store.install(fixture, from: database)
        store.forgetData()
        try await Task.sleep(for: .milliseconds(100))
        #expect(store.dataset == nil)
        #expect(store.source == nil)
        #expect(store.overviewReport == nil)
        #expect(store.people.isEmpty)
        #expect(!store.isCalculating)

        let loading = Task { await store.load(.sample) }
        try await waitUntil { store.importState.isLoading }
        store.forgetData()
        #expect(await loading.value == false)
        #expect(store.dataset == nil)
        #expect(store.importState == .idle)
    }
}
