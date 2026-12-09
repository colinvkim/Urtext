import Foundation
import Testing
import RecountCore
@testable import RecountApp

@Suite("Polish state and recovery", .serialized)
@MainActor
struct AppPolishTests {
    private var fixture: MessageDataset {
        MessageDataset(messages: [
            MessageRecord(id: "direct", date: .now, conversationID: "direct", senderID: "a", isFromMe: false),
            MessageRecord(id: "group", date: .now, conversationID: "group", senderID: "a", isFromMe: false)
        ], people: [Person(id: "a", address: "alex@example.com")], conversations: [
            Conversation(id: "direct", name: "Alex", participantIDs: ["a"], isGroup: false),
            Conversation(id: "group", name: "Friends", participantIDs: ["a"], isGroup: true),
            Conversation(id: "generated", name: "alex@example.com", participantIDs: ["a"], isGroup: true, nameSource: .participants)
        ])
    }

    @Test("Cancelling an import preserves the current data and rejects a late result after a new import")
    func cancelledImportCannotReplaceNewData() async throws {
        let suite = "dev.recount.polish.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let original = fixture
        let gate = ImportGate()
        let store = AppStore(defaults: defaults, contactsAuthorized: { false }, messageLoader: { url, _ in
            if url.lastPathComponent == "original.db" { return original }
            return await gate.load(url.lastPathComponent)
        })
        await store.importMessages(from: URL(fileURLWithPath: "/tmp/original.db"))
        try await waitForStatistics(store)
        store.openGroup("group")
        let oldImport = Task { await store.importMessages(from: URL(fileURLWithPath: "/tmp/old.db")) }
        try await waitUntil(timeout: .seconds(5)) { await gate.hasStarted("old.db") }
        #expect(store.isImporting)
        store.cancelImport()
        #expect(!store.isImporting)
        #expect(store.dataset?.messages.count == 2)
        #expect(store.sourcePath == "/tmp/original.db")
        #expect(store.selectedGroupID == "group")

        let newImport = Task { await store.importMessages(from: URL(fileURLWithPath: "/tmp/new.db")) }
        try await waitUntil(timeout: .seconds(5)) { await gate.hasStarted("new.db") }
        var newer = original
        newer.messages.append(MessageRecord(id: "new", date: .now, conversationID: "group", senderID: nil, isFromMe: true))
        await gate.finish("new.db", with: newer)
        _ = await newImport.value
        // Deliberately return despite cancellation, like a non-cooperative read.
        await gate.finish("old.db", with: .empty)
        _ = await oldImport.value
        try await waitForStatistics(store)
        #expect(store.dataset?.messages.count == 3)
        #expect(store.overviewReport?.total == 3)
        #expect(store.sourcePath == "/tmp/new.db")
        #expect(store.errorMessage == nil)
    }

    @Test("Group labels survive reimport and clear back to explicit or current participant names")
    func groupLabelsPreserveOriginalTitles() async throws {
        let suite = "dev.recount.polish.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let original = fixture
        let store = AppStore(defaults: defaults, contactsAuthorized: { true }, contactLookup: { _, _ in
            ContactResolution(names: ["alex@example.com": "Alex"], unmatchedCount: 0, ambiguousCount: 0)
        }, messageLoader: { _, _ in original })
        let url = URL(fileURLWithPath: "/tmp/groups.db")
        await store.importMessages(from: url)
        store.setGroupLabel("  Weekend plans  ", for: "group")
        store.setGroupLabel("Family", for: "generated")
        await store.importMessages(from: url)
        #expect(store.selectedGroup == nil)
        #expect(store.dataset?.conversations.first { $0.id == "group" }?.name == "Weekend plans")
        #expect(store.dataset?.conversations.first { $0.id == "generated" }?.name == "Family")
        #expect(defaults.dictionary(forKey: "localGroupLabels") as? [String: String] == ["group": "Weekend plans", "generated": "Family"])
        store.setGroupLabel("", for: "group")
        store.setGroupLabel(" ", for: "generated")
        #expect(store.dataset?.conversations.first { $0.id == "group" }?.name == "Friends")
        #expect(store.dataset?.conversations.first { $0.id == "generated" }?.name == "Alex")
        store.setGroupLabel("Saved group", for: "group")
        store.loadDemo()
        try await waitForStatistics(store)
        let sample = try #require(store.dataset?.conversations.first(where: { $0.isGroup }))
        store.setGroupLabel("Sample label", for: sample.id)
        #expect(defaults.dictionary(forKey: "localGroupLabels") as? [String: String] == ["group": "Saved group"])
        await store.importMessages(from: url)
        #expect(store.localGroupLabels == ["group": "Saved group"])
        store.forgetData()
        #expect(defaults.object(forKey: "localGroupLabels") == nil)
    }

    @Test("Undo restores only the latest exclusion and preserves direct/group counting rules")
    func undoRestoresLatestChange() async throws {
        let suite = "dev.recount.polish.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let original = fixture
        let store = AppStore(defaults: defaults, contactsAuthorized: { false }, messageLoader: { _, _ in original })
        await store.importMessages(from: URL(fileURLWithPath: "/tmp/undo.db"))
        store.toggleExclusion(personID: "a")
        store.toggleExclusion(conversationID: "group")
        store.undoExclusion()
        try await waitForStatistics(store)
        #expect(store.excludedPersonIDs == ["a"])
        #expect(store.excludedConversationIDs.isEmpty)
        #expect(store.overviewReport?.total == 1)
        #expect(store.overviewReport?.groupCount == 1)
        #expect(store.exclusionChange == nil)
        store.toggleExclusion(personID: "a")
        store.undoExclusion()
        #expect(store.excludedPersonIDs == ["a"])
        #expect(defaults.stringArray(forKey: "excludedPeople") == ["a"])
        store.forgetData()
        store.undoExclusion()
        #expect(store.excludedPersonIDs.isEmpty)
    }

    @Test("Only substantive import notes are surfaced and importing resets their dismissal")
    func importNotesAreRelevant() async throws {
        let suite = "dev.recount.polish.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var original = fixture
        original.warnings = ["Only history available on this Mac is included. Messages in iCloud and deleted history may be incomplete.", "3 messages had no timestamp."]
        let imported = original
        let store = AppStore(defaults: defaults, contactsAuthorized: { false }, messageLoader: { _, _ in imported }, contactAccessStatus: { .denied })
        let url = URL(fileURLWithPath: "/tmp/notes.db")
        await store.importMessages(from: url)
        #expect(store.importNotes == ["3 messages had no timestamp."])
        #expect(store.canOfferContactsSetup)
        #expect(store.contactsActionTitle == "Open Contacts Settings")
        store.importNotesDismissed = true
        await store.importMessages(from: url)
        #expect(!store.importNotesDismissed)
        store.forgetData()
        #expect(store.importNotes.isEmpty)
        #expect(!store.canOfferContactsSetup)
    }

    @Test("Granting Contacts in Settings refreshes names when returning to the app")
    func newlyAuthorizedContactsRefresh() async throws {
        let suite = "dev.recount.polish.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = AppStore(defaults: defaults, contactsAuthorized: { true }, contactLookup: { _, requestAccess in
            #expect(!requestAccess)
            return ContactResolution(names: ["alex@example.com": "Alex"], unmatchedCount: 0, ambiguousCount: 0)
        })
        store.dataset = fixture
        store.contactsAccess = .denied
        store.refreshContactsAccess()
        try await waitUntil(timeout: .seconds(5)) { store.contactsMessage != nil }
        #expect(store.dataset?.people.first?.name == "Alex")
        #expect(!store.canOfferContactsSetup)
        #expect(store.contactsActionTitle == "Refresh names & photos")
    }

}

private actor ImportGate {
    private var continuations: [String: CheckedContinuation<MessageDataset, Never>] = [:]
    func load(_ name: String) async -> MessageDataset {
        await withCheckedContinuation { continuations[name] = $0 }
    }
    func hasStarted(_ name: String) -> Bool { continuations[name] != nil }
    func finish(_ name: String, with dataset: MessageDataset) {
        continuations.removeValue(forKey: name)?.resume(returning: dataset)
    }
}
