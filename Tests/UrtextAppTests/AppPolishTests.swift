import Foundation
import Testing
import UrtextCore
@testable import UrtextApp

@Suite("Polish state and recovery", .serialized)
@MainActor
struct AppPolishTests {
    private var fixture: MessageDataset {
        MessageDataset(messages: [
            MessageRecord(id: "direct", date: .now, conversationID: "direct", senderID: "a", isFromMe: false),
            MessageRecord(id: "group", date: .now, conversationID: "group", senderID: "a", isFromMe: false)
        ], people: [Person(id: "a", addresses: ["alex@example.com"])], conversations: [
            Conversation(id: "direct", title: "Alex", participantIDs: ["a"], isGroup: false),
            Conversation(id: "group", title: "Friends", participantIDs: ["a"], isGroup: true),
            Conversation(id: "generated", participantIDs: ["a"], isGroup: true)
        ])
    }

    @Test("Cancelling an import preserves the current data and rejects a late result after a new import")
    func cancelledImportCannotReplaceNewData() async throws {
        let defaults = TestDefaults()
        let original = fixture
        let gate = ImportGate()
        let store = AppStore(defaults: defaults, contactAccess: { .denied }, messageLoader: { url in
            if url.lastPathComponent == "original.db" { return original }
            return await gate.load(url.lastPathComponent)
        })
        let originalSource = URL(fileURLWithPath: "/tmp/original.db")
        let newSource = URL(fileURLWithPath: "/tmp/new.db")
        await store.load(originalSource)
        try await waitForStatistics(store)
        store.open(.group("group"))
        let oldImport = Task { await store.load(URL(fileURLWithPath: "/tmp/old.db")) }
        try await waitUntil(timeout: .seconds(5)) { await gate.hasStarted("old.db") }
        #expect(store.isImporting)
        store.cancelLoading()
        #expect(!store.isImporting && store.importFailure == nil)
        #expect(store.dataset?.messages.count == 2)
        #expect(store.databaseURL == originalSource)
        #expect(store.navigation.path == [.group("group")])

        let newImport = Task { await store.load(newSource) }
        try await waitUntil(timeout: .seconds(5)) { await gate.hasStarted("new.db") }
        var newer = original
        newer.messages.append(MessageRecord(id: "new", date: .now, conversationID: "group", senderID: nil, isFromMe: true))
        await gate.finish("new.db", with: newer)
        #expect(await newImport.value)
        // Deliberately return despite cancellation, like a non-cooperative read.
        await gate.finish("old.db", with: .empty)
        #expect(await oldImport.value == false)
        try await waitForStatistics(store)
        #expect(store.dataset?.messages.count == 3)
        #expect(store.overviewReport?.total == 3)
        #expect(store.databaseURL == newSource)
        #expect(!store.isImporting && store.importFailure == nil)
    }

    @Test("A failed import keeps the data on screen and reports why")
    func failedImportKeepsData() async throws {
        let defaults = TestDefaults()
        let original = fixture
        let store = AppStore(defaults: defaults, contactAccess: { .denied }, messageLoader: { url in
            if url.lastPathComponent == "busy.db" { throw MessagesImportError.busy }
            return original
        })
        let source = URL(fileURLWithPath: "/tmp/original.db")
        await store.load(source)
        #expect(await store.load(URL(fileURLWithPath: "/tmp/busy.db")) == false)
        #expect(!store.isImporting)
        #expect(store.importFailure == "Messages is updating its database. Try again in a moment.")
        #expect(store.databaseURL == source)
        #expect(store.dataset?.messages.count == 2)
    }

    @Test("Only missing metadata and skipped records with invalid dates surface as import warnings")
    func importWarnings() {
        let notes: [ImportNote] = [
            .missingEventMetadata, .missingMessageIdentifiers, .missingAttachmentMetadata, .missingVoiceMessageFlag,
            .retractedMessages(byMe: 2, byOthers: 1), .orphanedRecords(3), .multipleConversations(1),
            .invalidDates(12), .unsentMessages(1), .duplicateMessages(2), .unknownSenders(3),
            .uncertainConversations(1), .unrecognizedEvents(4), .editedMessages(2), .messagesWithoutText(5)
        ]
        let warnings = notes.compactMap(ImportWarning.init)
        #expect(warnings.map(\.title) == [
            "Incomplete reaction counts", "Possible duplicate messages", "Incomplete attachment counts",
            "Voice messages may appear as files", "12 records skipped"
        ])
        #expect(warnings.last?.detail == "These records had no valid date.")
        #expect(ImportWarning(.invalidDates(1))?.title == "1 record skipped")
        #expect(ImportWarning(.invalidDates(1))?.detail == "This record had no valid date.")
        #expect(ImportWarning(.invalidDates(0)) == nil)
    }

    @Test("Group labels survive reimport and clear back to explicit or current participant names")
    func groupLabelsPreserveOriginalTitles() async throws {
        let defaults = TestDefaults()
        let original = fixture
        let store = AppStore(defaults: defaults, contactAccess: { .authorized }, contactLookup: { _, _ in
            ContactResolution(names: ["alex@example.com": "Alex"])
        }, messageLoader: { _ in original })
        let source = URL(fileURLWithPath: "/tmp/groups.db")
        await store.load(source)
        try await waitUntil { store.person("a")?.name == "Alex" }
        store.setLabel("  Weekend plans  ", for: .group("group"))
        store.setLabel("Family", for: .group("generated"))
        await store.load(source)
        #expect(store.group("group")?.name == "Weekend plans")
        #expect(store.group("generated")?.name == "Family")
        #expect(defaults.dictionary(forKey: "localGroupLabels") as? [String: String] == ["group": "Weekend plans", "generated": "Family"])
        store.setLabel("", for: .group("group"))
        store.setLabel(" ", for: .group("generated"))
        #expect(store.group("group")?.name == "Friends")
        #expect(store.group("generated")?.name == "Alex")

        store.setLabel("Saved group", for: .group("group"))
        await store.load(URL(fileURLWithPath: "/tmp/another.db"))
        #expect(defaults.dictionary(forKey: "localGroupLabels") as? [String: String] == ["group": "Saved group"])
        await store.load(source)
        #expect(store.choices.groupLabels == ["group": "Saved group"])
        store.setLabel("Lex", for: .person("a"))
        #expect(store.group("generated")?.name == "Lex")
        store.forgetData()
        #expect(!store.hasDataToForget)
        #expect(defaults.object(forKey: "localLabels") == nil)
        #expect(defaults.object(forKey: "localGroupLabels") == nil)
    }

    @Test("Forgetting data discards a database import that finishes after cancellation")
    func forgetDuringDatabaseImport() async throws {
        let defaults = TestDefaults()
        let gate = ImportGate()
        let store = AppStore(defaults: defaults, contactAccess: { .denied }, messageLoader: { url in
            await gate.load(url.lastPathComponent)
        })
        let url = URL(fileURLWithPath: "/tmp/pending.db")
        let loading = Task { await store.load(url) }
        try await waitUntil { await gate.hasStarted(url.lastPathComponent) }
        store.forgetData()
        await gate.finish(url.lastPathComponent, with: fixture)
        #expect(await loading.value == false)
        #expect(store.dataset == nil)
        #expect(!store.isImporting && store.importFailure == nil)
    }

    @Test("Saved choices can be forgotten before a database is open")
    func forgetBeforeImport() {
        let defaults = TestDefaults()
        var choices = SavedChoices()
        choices.hiddenPeople = ["a"]
        choices.hiddenGroups = ["group"]
        choices.separatedCards = ["card"]
        choices.personLabels = ["a": "Ally"]
        choices.groupLabels = ["group": "Friends"]
        choices.save(to: defaults)
        let store = AppStore(defaults: defaults, contactAccess: { .denied })
        #expect(store.hasDataToForget)
        store.forgetData()
        #expect(!store.hasDataToForget)
        #expect(SavedChoices(from: defaults) == SavedChoices())
    }

    @Test("Granting Contacts in Settings refreshes names when returning to the app")
    func newlyAuthorizedContactsRefresh() async throws {
        let defaults = TestDefaults()
        let access = ContactAccessSwitch()
        let store = AppStore(defaults: defaults, contactAccess: { access.value }, contactLookup: { _, requestAccess in
            #expect(!requestAccess)
            return ContactResolution(names: ["alex@example.com": "Alex"])
        })
        store.install(fixture, from: URL(fileURLWithPath: "/tmp/contacts.db"))
        #expect(store.contactAccess == .denied)
        access.value = .authorized
        store.refreshContactAccess()
        #expect(store.contactAccess == .authorized)
        try await waitUntil(timeout: .seconds(5)) { store.contactsLookup == .matched(names: 1, addresses: 1) }
        #expect(store.person("a")?.name == "Alex")
    }
}
