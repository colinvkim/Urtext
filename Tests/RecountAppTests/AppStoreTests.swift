import Foundation
import Testing
import RecountCore
@testable import RecountApp

@Suite("Application state", .serialized)
@MainActor
struct AppStoreTests {
    private let database = URL(fileURLWithPath: "/tmp/recount-store.db")

    private func makeStore() -> (AppStore, UserDefaults) {
        let defaults = TestDefaults()
        let store = AppStore(defaults: defaults, contactAccess: { .denied }, messageLoader: { _ in .empty })
        return (store, defaults)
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
        let (store, _) = makeStore()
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
        let (store, defaults) = makeStore()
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
        let (store, defaults) = makeStore()
        store.install(fixture, from: database)
        store.setLabel("Ally", for: .person("a"))
        store.setLabel("Old friends", for: .group("group"))
        store.setHidden(true, .person("b"))
        store.setHidden(true, .group("group"))

        let relaunched = AppStore(defaults: defaults, contactAccess: { .denied }, messageLoader: { _ in .empty })
        relaunched.install(fixture, from: database)
        try await waitForStatistics(relaunched)
        #expect(relaunched.person("a")?.name == "Ally")
        #expect(relaunched.group("group")?.name == "Old friends")
        #expect(relaunched.isHidden(.person("b")))
        #expect(relaunched.isHidden(.group("group")))
        #expect(!relaunched.isHidden(.person("a")))
    }

    @Test("Forgetting data invalidates pending work and releases displayed statistics")
    func forgetInvalidatesPendingWork() async throws {
        let (store, _) = makeStore()
        store.install(fixture, from: database)
        store.navigation.emojiSource = .sent
        store.forgetData()
        try await Task.sleep(for: .milliseconds(100))
        #expect(store.dataset == nil)
        #expect(store.databaseURL == nil)
        #expect(store.overviewReport == nil)
        #expect(store.people.isEmpty)
        #expect(!store.isCalculating)
        #expect(store.navigation.emojiSource == .all)
    }

    @Test("All Time starts with the first message that counts, not a hidden person's")
    func allTimeSkipsHiddenPeople() async throws {
        let (store, _) = makeStore()
        var data = fixture
        data.messages[0].date = Calendar.current.date(byAdding: .year, value: -9, to: .now)!
        store.install(data, from: database)
        store.choose(.allTime)
        try await waitForStatistics(store)
        #expect(store.range?.start == store.calendar.startOfDay(for: data.messages[0].date))

        store.setHidden(true, .person("a"))
        try await waitForStatistics(store)
        #expect(store.range?.start == store.calendar.startOfDay(for: data.messages[1].date))
        #expect(store.overviewReport?.periodDays == 1)
    }

    @Test("All Time spans visible messages and standing reactions, skipping system events and removed reactions")
    func allTimeSkipsEvents() async throws {
        let (store, _) = makeStore()
        var data = fixture
        let today = store.calendar.startOfDay(for: .now)
        func day(_ offset: Int) -> Date { store.calendar.date(byAdding: .day, value: offset, to: today)! }
        data.messages[0].date = day(-2)
        data.messages[1].date = day(-2)
        data.messages[2].date = day(-2)
        data.messages += [
            MessageRecord(id: "event", date: day(-1000), conversationID: "alice", senderID: nil, isFromMe: true, kind: .system),
            MessageRecord(id: "add", date: day(-500), conversationID: "alice", senderID: nil, isFromMe: true,
                          kind: .reaction, reaction: Reaction(tapback: .liked, targetID: "older")),
            MessageRecord(id: "remove", date: today, conversationID: "alice", senderID: nil, isFromMe: true,
                          kind: .reaction, reaction: Reaction(tapback: .liked, isRemoval: true, targetID: "older")),
            MessageRecord(id: "standing", date: day(-1), conversationID: "alice", senderID: "a", isFromMe: false,
                          kind: .reaction, reaction: Reaction(tapback: .loved, targetID: "1"))
        ]
        store.choose(.allTime)
        store.install(data, from: database)
        try await waitForStatistics(store)
        #expect(store.range?.start == day(-2))
        #expect(store.range?.end == today)
        #expect(store.overviewReport?.periodDays == 2)
        #expect(store.overviewReport?.reactionSummary.theirs.first?.count == 1)
    }

    @Test("A stale row or rename dialog cannot recreate choices after forgetting")
    func staleEditsAfterForget() {
        let (store, defaults) = makeStore()
        store.install(fixture, from: database)
        store.forgetData()
        for scope in [StatisticsScope.person("a"), .group("group")] {
            store.setHidden(true, scope)
            store.setLabel("Old name", for: scope)
        }
        #expect(!store.hasDataToForget)
        #expect(SavedChoices(from: defaults) == SavedChoices())
    }

    @Test("Forgetting data also forgets what Undo would bring back")
    func forgetClearsUndo() {
        let (store, defaults) = makeStore()
        let undoManager = UndoManager()
        store.install(fixture, from: database)
        store.setHidden(true, .person("a"))
        store.setHidden(false, .person("a"), undoManager: undoManager)
        #expect(undoManager.canUndo)
        store.forgetData()
        store.install(fixture, from: database)
        undoManager.undo()
        #expect(!undoManager.canUndo)
        #expect(!store.isHidden(.person("a")))
        #expect(defaults.stringArray(forKey: "excludedPeople") == nil)
    }
}
